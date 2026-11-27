import AppKit
import Observation
import QuickTransformCore
import SwiftUI

@MainActor
@Observable
final class ChooserModel {
    var names: [String] = []
    var highlighted = 0
}

/// The numbered command list (design §3.2). Keys and clicks come from the
/// KeyInterceptor; the panel only draws and maps points to rows.
@MainActor
final class ChooserPanel {
    let model = ChooserModel()
    private let panel = NonActivatingPanel()
    private let host: FirstMouseHostingView<ChooserView>

    static let rowHeight: CGFloat = 26
    static let padding: CGFloat = 6

    init() {
        host = FirstMouseHostingView(rootView: ChooserView(model: model))
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        panel.level = .popUpMenu
    }

    var isVisible: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }

    func show(names: [String], highlighted: Int, near caret: CGRect?) {
        model.names = names
        model.highlighted = highlighted
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let anchor = caret ?? NSRect(origin: NSEvent.mouseLocation, size: .zero)
        let screen = ScreenPlacement.screen(containing: CGPoint(x: anchor.midX, y: anchor.midY))
        // Below the caret, left-aligned with it.
        let origin = CGPoint(x: anchor.minX, y: anchor.minY - size.height - 6)
        panel.setFrame(ScreenPlacement.clamp(NSRect(origin: origin, size: size), to: screen), display: true)
        panel.orderFrontRegardless()
        NSAccessibility.post(element: host, notification: .announcementRequested, userInfo: [
            .announcement: "Choose a command: " + names.enumerated().map { "\($0.offset + 1), \($0.element)" }.joined(separator: "; "),
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    func highlight(_ index: Int) { model.highlighted = index }

    func hide() { panel.orderOut(nil) }

    /// The row under a screen point, if the point is inside the panel.
    func row(at point: CGPoint) -> Int?? {
        guard panel.isVisible, panel.frame.contains(point) else { return nil }
        // SwiftUI lays out top-down; panel coordinates are bottom-up.
        let fromTop = panel.frame.maxY - point.y - Self.padding - 6
        let row = Int(fromTop / Self.rowHeight)
        return (0..<model.names.count).contains(row) ? .some(row) : .some(nil)
    }
}

struct ChooserView: View {
    @Bindable var model: ChooserModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(model.names.enumerated()), id: \.offset) { index, name in
                HStack(spacing: 10) {
                    Text(index < 9 ? "\(index + 1)" : " ")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(index == model.highlighted ? .white : .secondary)
                        .frame(width: 14)
                    Text(name)
                        .font(.system(size: 13))
                        .foregroundStyle(index == model.highlighted ? .white : .primary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(height: ChooserPanel.rowHeight)
                .frame(minWidth: 220)
                .background(index == model.highlighted ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 5))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(index + 1), \(name)")
                .accessibilityAddTraits(index == model.highlighted ? .isSelected : [])
            }
        }
        .padding(ChooserPanel.padding)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5))
        .padding(6)
        .fixedSize()
    }
}
