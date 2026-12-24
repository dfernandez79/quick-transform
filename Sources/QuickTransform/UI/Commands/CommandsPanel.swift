import AppKit
import QuickTransformCore
import SwiftUI
import UniformTypeIdentifiers

/// The floating command list (design §3.5). It never activates the app, so the
/// target app keeps its selection, and never takes the keyboard, so a run's ⌘C
/// and ⌘V always reach that app.
@MainActor
final class CommandsPanelController {
    static let maxContentHeight: CGFloat = 450

    private let panel: UtilityPanel
    private var hasBeenShown = false

    init(model: AppModel) {
        panel = UtilityPanel()
        let view = CommandsPanelView(onHeight: { [weak self] in self?.fit(contentHeight: $0) })
            .environment(model)
        let host = PanelHostingView(rootView: view)
        host.sizingOptions = [] // fit(contentHeight:) sizes the window
        panel.contentView = host
        panel.setContentSize(NSSize(width: CommandsPanelView.width, height: 250))
    }

    func show() {
        if !hasBeenShown {
            hasBeenShown = true
            if !panel.setFrameUsingName("CommandsPanel") { placeTopRight() }
            panel.setFrameAutosaveName("CommandsPanel")
        }
        keepOnScreen()
        panel.orderFrontRegardless()
    }

    /// Resizes to the commands, keeping the top edge where the user put it.
    private func fit(contentHeight: CGFloat) {
        let height = min(contentHeight, Self.maxContentHeight)
        let size = panel.frameRect(forContentRect: NSRect(x: 0, y: 0, width: CommandsPanelView.width, height: height)).size
        guard size != panel.frame.size else { return }
        let old = panel.frame
        panel.setFrame(NSRect(x: old.minX, y: old.maxY - size.height, width: size.width, height: size.height), display: true)
        if panel.isVisible { keepOnScreen() }
    }

    private func placeTopRight() {
        let v = ScreenPlacement.screen(containing: nil).visibleFrame
        panel.setFrameTopLeftPoint(NSPoint(x: v.maxX - panel.frame.width - 24, y: v.maxY - 24))
    }

    private func keepOnScreen() {
        let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        panel.setFrame(ScreenPlacement.clamp(panel.frame, to: ScreenPlacement.screen(containing: center)), display: true)
    }
}

private final class UtilityPanel: NSPanel {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 280, height: 250),
                   styleMask: [.titled, .closable, .utilityWindow, .nonactivatingPanel], backing: .buffered, defer: true)
        title = "Commands"
        isFloatingPanel = true
        // The list is only useful while another app is active.
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        // It sizes itself, and panels aren't minimized, so only Close is useful.
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class PanelHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct CommandsPanelView: View {
    static let width: CGFloat = 280
    private static let rowHeight: CGFloat = 28
    private static let dividerHeight: CGFloat = 26
    private static let listPadding: CGFloat = 6

    @Environment(AppModel.self) private var model
    let onHeight: (CGFloat) -> Void

    private func height(_ sections: [CommandGroups.Section]) -> CGFloat {
        let rows = max(1, sections.reduce(0) { $0 + $1.commands.count })
        return Self.listPadding * 2
            + CGFloat(sections.count) * Self.dividerHeight + CGFloat(rows) * Self.rowHeight
    }

    var body: some View {
        let sections = CommandGroups.sections(model.store.commands.filter(\.enabled))
        ScrollView {
            VStack(spacing: 0) {
                ForEach(sections) { section in
                    ShortcutDivider(combo: section.combo)
                        .padding(.horizontal, 10)
                        .frame(height: Self.dividerHeight)
                    ForEach(section.commands) { command in
                        CommandPanelRow(name: command.displayName, digit: section.digit(for: command.id),
                                        run: { model.coordinator.run(command) },
                                        drop: { model.coordinator.run(command, droppedText: $0) })
                            .frame(height: Self.rowHeight)
                    }
                }
                if sections.isEmpty {
                    Text("No commands")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: Self.rowHeight, alignment: .leading)
                        .padding(.horizontal, 10)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, Self.listPadding)
        }
        .frame(width: Self.width)
        .onChange(of: height(sections), initial: true) { _, new in onHeight(new) }
    }
}

private struct CommandPanelRow: View {
    let name: String
    let digit: Int?
    let run: () -> Void
    let drop: @MainActor (String) -> Void
    @State private var targeted = false
    @State private var hovering = false

    var body: some View {
        Button(action: run) {
            HStack(spacing: 6) {
                Text(name).font(.system(size: 13)).lineLimit(1)
                Spacer(minLength: 0)
                if targeted { Text("Drop to run").font(.system(size: 12)).fixedSize() }
                DigitLabel(digit: digit).foregroundStyle(targeted ? .white : .secondary)
            }
            .foregroundStyle(targeted ? .white : .primary)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(targeted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.primary.opacity(hovering ? 0.08 : 0)),
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .onDrop(of: [.plainText], delegate: TextDropDelegate(targeted: $targeted, drop: drop))
        .accessibilityLabel(digit.map { "\(name), \($0)" } ?? name)
    }
}

/// Accepts dragged text as a copy, so the source app never removes it.
private struct TextDropDelegate: DropDelegate {
    @Binding var targeted: Bool
    let drop: @MainActor (String) -> Void

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [.plainText]) }
    func dropEntered(info: DropInfo) { targeted = true }
    func dropExited(info: DropInfo) { targeted = false }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }

    func performDrop(info: DropInfo) -> Bool {
        targeted = false
        guard let provider = info.itemProviders(for: [.plainText]).first else { return false }
        let drop = drop
        _ = provider.loadObject(ofClass: String.self) { text, _ in
            guard let text else { return }
            Task { @MainActor in drop(text) }
        }
        return true
    }
}
