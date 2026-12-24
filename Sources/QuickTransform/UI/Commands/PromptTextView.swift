import AppKit
import SwiftUI

/// The prompt's text view. It wraps NSTextView because SwiftUI's TextEditor
/// can't insert at the cursor reliably: its selection binding can be out of
/// date, and changing the text through the binding breaks undo.
struct PromptTextView: NSViewRepresentable {
    @Binding var text: String
    let inserter: PromptInserter

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        guard let view = scrollView.documentView as? NSTextView else { return scrollView }
        view.isRichText = false
        view.drawsBackground = false
        view.allowsUndo = true
        view.textContainerInset = NSSize(width: 6, height: 10)
        // The prompt is sent as typed, and {{placeholders}} must stay intact.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        view.defaultParagraphStyle = paragraph
        view.typingAttributes = [
            .font: NSFont.preferredFont(forTextStyle: .body),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
        view.setAccessibilityLabel("Prompt")
        view.delegate = context.coordinator
        context.coordinator.show(text, in: view)
        // Until the user clicks somewhere, placeholders go at the end.
        view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        inserter.textView = view
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let view = scrollView.documentView as? NSTextView else { return }
        inserter.textView = view
        // Only when config.json changed elsewhere; typing is already in the view.
        if view.string != text { context.coordinator.show(text, in: view) }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        /// Its own, so ⌘Z here doesn't undo moves in the command list.
        private let undoManager = UndoManager()

        private weak var view: NSTextView?

        init(text: Binding<String>) {
            self.text = text
            super.init()
            // Undo and redo change the view without calling textDidChange.
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(self, selector: #selector(save), name: name, object: undoManager)
            }
        }

        @objc private func save() {
            guard let view, text.wrappedValue != view.string else { return }
            text.wrappedValue = view.string
        }

        func show(_ string: String, in view: NSTextView) {
            self.view = view
            let cursor = min(view.selectedRange().location, (string as NSString).length)
            view.textStorage?.setAttributedString(NSAttributedString(string: string, attributes: view.typingAttributes))
            view.setSelectedRange(NSRange(location: cursor, length: 0))
            undoManager.removeAllActions() // they refer to the old text
        }

        func textDidChange(_ notification: Notification) { save() }

        func undoManager(for view: NSTextView) -> UndoManager? { undoManager }
    }
}

/// Lets "Insert Placeholder…" type into the text view.
@MainActor
final class PromptInserter {
    weak var textView: NSTextView?

    /// Inserts at the cursor, replacing any selected text, as typing would.
    /// The view keeps its cursor while the menu is open or another view has focus.
    func insert(_ string: String) {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
        textView.breakUndoCoalescing()
        textView.insertText(string, replacementRange: textView.selectedRange())
        textView.breakUndoCoalescing()
        textView.scrollRangeToVisible(textView.selectedRange())
    }
}
