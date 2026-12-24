import AppKit
import Observation
import QuickTransformCore
import SwiftUI

enum PillState: Equatable {
    case hidden
    case running(name: String, startedAt: Date)
    case success(String)
    case notice(String)
    case error(String, recordID: UUID?)
}

@MainActor
@Observable
final class PillModel {
    var state: PillState = .hidden
    var busyPulse = 0
    var hovering = false
    var hasLastResult = false
    var thumbnail: NSImage?

    var onCancel: () -> Void = {}
    var onRetry: () -> Void = {}
    var onDismiss: () -> Void = {}
    var onLog: (UUID?) -> Void = { _ in }
    var onCopyLast: () -> Void = {}
    var onResize: () -> Void = {}
}

/// The floating feedback capsule (design §3.3).
@MainActor
final class PillController {
    let model = PillModel()
    private let panel = NonActivatingPanel()
    private let host: FirstMouseHostingView<PillView>
    private var fadeTask: Task<Void, Never>?
    var position: () -> PillPosition = { .topCenter }
    var caretRect: () -> CGRect? = { nil }

    init() {
        host = FirstMouseHostingView(rootView: PillView(model: model))
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        // The seconds, "Copy result" and "Busy" change the size while it is shown.
        model.onResize = { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.layout()
        }
        host.onHover = { [weak self] in self?.model.hovering = $0 }
    }

    func showRunning(_ name: String) {
        model.thumbnail = nil
        set(.running(name: name, startedAt: Date()))
    }

    func showSuccess(_ message: String, thumbnail: NSImage? = nil) {
        model.thumbnail = thumbnail
        set(.success(message))
        scheduleFade(after: thumbnail == nil ? .milliseconds(1200) : .seconds(2.5))
    }

    func showNotice(_ message: String) {
        set(.notice(message))
        scheduleFade(after: .seconds(4), staysUnderPointer: true)
    }

    func showError(_ message: String, recordID: UUID?) {
        model.thumbnail = nil
        set(.error(message, recordID: recordID))
    }

    func pulseBusy() {
        model.busyPulse += 1
        NSAccessibility.post(element: host, notification: .announcementRequested,
                             userInfo: [.announcement: "Busy. Cancel the current run first.", .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func hide() {
        fadeTask?.cancel()
        model.state = .hidden
        model.hovering = false // a hidden panel gets no mouseExited
        panel.orderOut(nil)
    }

    private func set(_ state: PillState) {
        fadeTask?.cancel()
        model.state = state
        layout()
        panel.orderFrontRegardless()
    }

    /// Asks where the pointer is instead of relying on enter and exit events:
    /// a missed exit would leave the pill on screen for good.
    private func scheduleFade(after delay: Duration, staysUnderPointer: Bool = false) {
        fadeTask?.cancel()
        fadeTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            while staysUnderPointer, !Task.isCancelled, let self, self.panel.frame.contains(NSEvent.mouseLocation) {
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard let self, !Task.isCancelled else { return }
            self.hide()
        }
    }

    func layout() {
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let caret = caretRect()
        let screen = ScreenPlacement.screen(containing: caret.map { CGPoint(x: $0.midX, y: $0.midY) })
        let v = screen.visibleFrame
        var origin: CGPoint
        switch position() {
        case .topCenter:
            origin = CGPoint(x: v.midX - size.width / 2, y: v.maxY - size.height - 12)
        case .bottomCenter:
            origin = CGPoint(x: v.midX - size.width / 2, y: v.minY + 24)
        case .nearCaret:
            if let caret {
                origin = CGPoint(x: caret.minX, y: caret.minY - size.height - 8)
            } else {
                origin = CGPoint(x: v.midX - size.width / 2, y: v.maxY - size.height - 12)
            }
        }
        panel.setFrame(ScreenPlacement.clamp(NSRect(origin: origin, size: size), to: screen), display: true)
    }
}

struct PillView: View {
    @Bindable var model: PillModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        content
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            // Glass alone turns light gray over a white page, too light for the
            // white text of dark mode. A tint on the glass isn't enough.
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.4), in: shape)
            .glassEffect(.regular, in: shape)
            .overlay(shape.strokeBorder(borderColor, lineWidth: pulse ? 2 : 1))
            .scaleEffect(pulse && !reduceMotion ? 1.06 : 1)
            .padding(6)
            .fixedSize()
            .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in model.onResize() }
            .onChange(of: model.busyPulse) {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { pulse = true }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))
                    withAnimation(reduceMotion ? nil : .easeIn(duration: 0.2)) { pulse = false }
                }
            }
            .accessibilityElement(children: .contain)
    }

    /// A capsule for one line, a rounded box for more.
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16) }

    private var borderColor: Color {
        if pulse { return .orange }
        if case .error = model.state { return .red.opacity(0.6) }
        return .clear // the glass draws its own edge
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .hidden:
            EmptyView()
        case .running(let name, let startedAt):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                MessageText("\(name)…", lines: 1)
                TimelineView(.periodic(from: startedAt, by: 1)) { ctx in
                    Text("\(Int(ctx.date.timeIntervalSince(startedAt)))s")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                if model.busyPulse > 0, pulse {
                    Text("Busy").foregroundStyle(.orange)
                }
                Button(action: model.onCancel) { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Cancel")
                    .accessibilityLabel("Cancel \(name)")
            }
            .accessibilityLabel("Running \(name)")
        case .success(let message):
            HStack(spacing: 8) {
                if let thumb = model.thumbnail {
                    Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fit).frame(height: 40).clipShape(RoundedRectangle(cornerRadius: 4))
                }
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                MessageText(message)
            }
            .accessibilityElement(children: .combine)
        case .notice(let message):
            HStack(spacing: 8) {
                Image(systemName: "info.circle.fill").foregroundStyle(.blue)
                MessageText(message)
                if model.hovering, model.hasLastResult {
                    Button("Copy result", action: model.onCopyLast).buttonStyle(PillButtonStyle())
                }
            }
            .accessibilityElement(children: .combine)
        case .error(let message, let recordID):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                MessageText(message)
                Group {
                    Button("Log") { model.onLog(recordID) }
                    Button("Retry", action: model.onRetry)
                    Button("Dismiss", action: model.onDismiss)
                }
                .buttonStyle(PillButtonStyle())
                .fixedSize()
            }
            .accessibilityLabel("Error: \(message)")
        }
    }
}

/// Wraps instead of making the pill wider. The tooltip has the whole message.
private struct MessageText: View {
    let message: String
    let lines: Int

    init(_ message: String, lines: Int = 4) {
        self.message = message
        self.lines = lines
    }

    var body: some View {
        MaxWidthLayout(maxWidth: 360) {
            Text(message).lineLimit(lines).multilineTextAlignment(.leading).help(message)
        }
    }
}

/// `.frame(maxWidth:)` inside `.fixedSize()` measures the text as one line but
/// draws it wrapped, which cut off the pill. This measures it wrapped.
private struct MaxWidthLayout: Layout {
    let maxWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = min(proposal.width ?? maxWidth, maxWidth)
        return subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Link blue disappears on glass over some backgrounds. The text color doesn't.
private struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 9)
            .padding(.vertical, 2)
            .background(.primary.opacity(configuration.isPressed ? 0.28 : 0.14), in: Capsule())
            .contentShape(Capsule())
    }
}
