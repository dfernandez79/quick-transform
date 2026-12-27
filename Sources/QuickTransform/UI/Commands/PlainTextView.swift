import AppKit
import QuickTransformCore
import SwiftUI

/// The text view for prompts and code. It wraps NSTextView because SwiftUI's TextEditor
/// can't insert at the cursor reliably: its selection binding can be out of
/// date, and changing the text through the binding breaks undo.
struct PlainTextView: NSViewRepresentable {
    enum Kind { case prompt, code }

    @Binding var text: String
    let kind: Kind
    var isEditable = true
    var inserter: PromptInserter?

    func makeCoordinator() -> Coordinator { Coordinator(text: $text, kind: kind) }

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
        if kind == .code {
            view.isAutomaticSpellingCorrectionEnabled = false
            view.isContinuousSpellCheckingEnabled = false
            view.isGrammarCheckingEnabled = false
            view.isAutomaticLinkDetectionEnabled = false
            view.isAutomaticDataDetectionEnabled = false
            view.smartInsertDeleteEnabled = false
            view.inlinePredictionType = .no
        }
        view.isEditable = isEditable
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        view.defaultParagraphStyle = paragraph
        view.typingAttributes = [
            .font: kind == .code ? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular) : .preferredFont(forTextStyle: .body),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph,
        ]
        view.setAccessibilityLabel(kind == .code ? "Script" : "Prompt")
        view.delegate = context.coordinator
        context.coordinator.show(text, in: view)
        // Until the user clicks somewhere, placeholders go at the end.
        view.setSelectedRange(NSRange(location: kind == .code ? 0 : (text as NSString).length, length: 0))
        inserter?.textView = view
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let view = scrollView.documentView as? NSTextView else { return }
        inserter?.textView = view
        // Only when config.json changed elsewhere; typing is already in the view.
        if view.string != text { context.coordinator.show(text, in: view) }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        private let kind: Kind
        /// Its own, so ⌘Z here doesn't undo moves in the command list.
        private let undoManager = UndoManager()

        private weak var view: NSTextView?

        init(text: Binding<String>, kind: Kind) {
            self.text = text
            self.kind = kind
            super.init()
            // Undo and redo change the view without calling textDidChange.
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(self, selector: #selector(save), name: name, object: undoManager)
            }
        }

        @objc private func save() {
            guard let view else { return }
            colorCode(in: view)
            if text.wrappedValue != view.string { text.wrappedValue = view.string }
        }

        func show(_ string: String, in view: NSTextView) {
            self.view = view
            let cursor = min(view.selectedRange().location, (string as NSString).length)
            view.textStorage?.setAttributedString(NSAttributedString(string: string, attributes: view.typingAttributes))
            view.setSelectedRange(NSRange(location: cursor, length: 0))
            undoManager.removeAllActions() // they refer to the old text
            colorCode(in: view)
        }

        /// Only the colors change, which undo ignores.
        private func colorCode(in view: NSTextView) {
            guard let storage = view.textStorage, storage.length < 200_000 else { return }
            storage.beginEditing()
            storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: NSRange(location: 0, length: storage.length))
            switch kind {
            case .code:
                for token in ScriptSyntax.tokens(storage.string) {
                    storage.addAttribute(.foregroundColor, value: token.kind.color, range: token.range)
                }
            case .prompt:
                // Orange, as the warning above the prompt that names the unknown ones.
                for token in TemplateRenderer.tokens(in: storage.string) {
                    storage.addAttribute(.foregroundColor, value: token.isKnown ? NSColor.controlAccentColor : .systemOrange, range: token.range)
                }
            }
            storage.endEditing()
        }

        /// Tab indents code, and a new line starts where the last one did.
        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard kind == .code, view.isEditable else { return false }
            switch selector {
            case #selector(NSResponder.insertTab(_:)):
                view.insertText("  ", replacementRange: view.selectedRange())
                return true
            case #selector(NSResponder.insertNewline(_:)):
                let string = view.string as NSString
                let cursor = view.selectedRange().location
                let line = string.lineRange(for: NSRange(location: cursor, length: 0))
                let before = string.substring(with: NSRange(location: line.location, length: cursor - line.location))
                view.insertText("\n" + before.prefix { $0 == " " || $0 == "\t" }, replacementRange: view.selectedRange())
                return true
            default:
                return false
            }
        }

        func textDidChange(_ notification: Notification) { save() }

        func undoManager(for view: NSTextView) -> UndoManager? { undoManager }
    }
}

/// Lets "Insert Placeholder" type into the text view.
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

private extension ScriptSyntax.Kind {
    var color: NSColor {
        switch self {
        case .keyword: .systemPurple
        case .string, .regex: .systemRed
        case .number: .systemBlue
        case .comment: .secondaryLabelColor
        }
    }
}
