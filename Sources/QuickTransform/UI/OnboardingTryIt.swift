import AppKit
import QuickTransformCore
import SwiftUI

/// The wizard's practice text. The real shortcut runs on it, like in any other app.
struct OnboardingTryIt: View {
    static let sample = "Their going to send the notes tommorow, and we was hoping you could review them."

    @Environment(AppModel.self) private var model
    @State private var text = Self.sample
    /// Raised to put the sample back and select it.
    @State private var resets = 0
    @State private var openedAt = Date()

    var body: some View {
        VStack(spacing: 10) {
            PracticeTextView(text: $text, resets: resets)
                .frame(height: 96)
                .background(.background.secondary, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.separator))
            HStack(spacing: 8) {
                Text(status)
                    .foregroundStyle(.secondary)
                if text != Self.sample {
                    Button("Reset Text") { text = Self.sample; resets += 1 }
                        .buttonStyle(.link)
                }
            }
            .font(.callout)
        }
    }

    private var status: String {
        guard model.accessibilityGranted else { return "Requires Accessibility access. Go back to grant it." }
        if model.local.shortcutsPaused { return "Shortcuts are paused. Hold ⌥, open the menu bar icon, and turn off Debug → Pause Shortcuts." }
        switch lastOutcome {
        case .replaced: return "Replaced. It works the same way in \(model.access == .someApps ? "the apps you allowed" : "other apps")."
        case .copied, .copiedFallback: return "Copied to clipboard."
        case nil: return "Use Show Commands in the menu bar to see all commands."
        }
    }

    /// How the latest run on this window ended, if there was one since the page opened.
    private var lastOutcome: OutputOutcome? {
        model.runLog.records.last {
            $0.targetPID == ProcessInfo.processInfo.processIdentifier && $0.startedAt >= openedAt
        }?.outcome
    }
}

private struct PracticeTextView: NSViewRepresentable {
    @Binding var text: String
    let resets: Int

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true

        let view = PracticeNSTextView(frame: .zero)
        view.isRichText = false
        view.drawsBackground = false
        view.allowsUndo = true
        view.font = .systemFont(ofSize: 14)
        view.textColor = .labelColor
        view.textContainerInset = NSSize(width: 7, height: 10)
        view.isVerticallyResizable = true
        view.autoresizingMask = .width
        view.textContainer?.widthTracksTextView = true
        // The sample's mistakes are there to be fixed by a command.
        view.isContinuousSpellCheckingEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.string = text
        view.delegate = context.coordinator
        view.setAccessibilityLabel("Practice text")
        context.coordinator.resets = resets
        scrollView.documentView = view
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let view = scrollView.documentView as? PracticeNSTextView else { return }
        if view.string != text { view.string = text }
        if context.coordinator.resets != resets {
            context.coordinator.resets = resets
            view.focusAndSelectAll()
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        var resets = 0

        init(text: Binding<String>) { self.text = text }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            text.wrappedValue = view.string
        }
    }
}

/// Selected as soon as it appears. Runs read and write it with ⌘C and ⌘V, which
/// normally go through the Edit menu; a menu bar app can't count on having one.
private final class PracticeNSTextView: NSTextView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in self?.focusAndSelectAll() }
    }

    func focusAndSelectAll() {
        window?.makeFirstResponder(self)
        setSelectedRange(NSRange(location: 0, length: (string as NSString).length))
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self,
              event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers {
        case "a": selectAll(nil)
        case "c": copy(nil)
        case "v": pasteAsPlainText(nil)
        case "x": cut(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}
