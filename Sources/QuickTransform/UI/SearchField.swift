import AppKit
import SwiftUI

/// The standard search field, with its clear button. SwiftUI only has it as
/// `searchable`, which needs a window's toolbar or sidebar.
struct SearchField: NSViewRepresentable {
    let prompt: String
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField()
        field.delegate = context.coordinator
        // The clear button and Esc send the action. Typing goes to the delegate.
        field.target = context.coordinator
        field.action = #selector(Coordinator.changed)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        context.coordinator.text = $text
        field.placeholderString = prompt
        if field.stringValue != text { field.stringValue = text }
    }

    @MainActor
    final class Coordinator: NSObject, NSSearchFieldDelegate {
        var text: Binding<String>?

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSSearchField { changed(field) }
        }

        @objc func changed(_ field: NSSearchField) {
            if text?.wrappedValue != field.stringValue { text?.wrappedValue = field.stringValue }
        }
    }
}
