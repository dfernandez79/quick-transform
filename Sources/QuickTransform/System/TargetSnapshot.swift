import AppKit
import ApplicationServices
import QuickTransformCore

/// The frontmost app and its focused text element at the moment the shortcut
/// fired (design §5.1 step 1). Replacement is only allowed into the same target.
@MainActor
struct TargetSnapshot {
    let pid: pid_t
    let bundleID: String?
    let appName: String?
    let appElement: AXUIElement?
    let element: AXUIElement?
    var selectedRange: CFRange?
    let role: String?
    let subrole: String?
    let windowTitle: String?

    static let textRoles: Set<String> = [
        kAXTextAreaRole as String, kAXTextFieldRole as String, kAXComboBoxRole as String, "AXSearchField",
    ]

    static func capture() -> TargetSnapshot? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = app.processIdentifier
        let appElement = AXUIElementCreateApplication(pid)
        var focused = focusedElement(appElement)
        if focused == nil {
            // Chromium and Electron build their AX tree only when asked.
            AX.set(appElement, "AXManualAccessibility", kCFBooleanTrue)
            focused = focusedElement(appElement)
        }
        let window = AX.element(appElement, kAXFocusedWindowAttribute)
        return TargetSnapshot(
            pid: pid,
            bundleID: app.bundleIdentifier,
            appName: app.localizedName,
            appElement: appElement,
            element: focused,
            selectedRange: focused.flatMap { AX.range($0) },
            role: focused.flatMap { AX.string($0, kAXRoleAttribute) },
            subrole: focused.flatMap { AX.string($0, kAXSubroleAttribute) },
            windowTitle: window.flatMap { AX.string($0, kAXTitleAttribute) })
    }

    private static func focusedElement(_ appElement: AXUIElement) -> AXUIElement? {
        if let el = AX.element(appElement, kAXFocusedUIElementAttribute) { return el }
        let system = AXUIElementCreateSystemWide()
        guard let el = AX.element(system, kAXFocusedUIElementAttribute) else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(el, &pid)
        return pid == (NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1) ? el : nil
    }

    /// Our own windows need no access.
    var refusesAccess: Bool {
        guard let appElement, pid != ProcessInfo.processInfo.processIdentifier else { return false }
        return Permissions.isRefused(by: appElement)
    }

    var isSecure: Bool {
        role == "AXSecureTextField" || subrole == (kAXSecureTextFieldSubrole as String)
    }

    /// Design §5.3 editability gate: settable selected text and a text role
    /// (or an editable web element). Unknown counts as not editable.
    var isEditable: Bool {
        guard let element, AX.isSettable(element, kAXSelectedTextAttribute) else { return false }
        if let role, Self.textRoles.contains(role) { return true }
        // WebKit and Chromium expose contenteditable through an editable ancestor.
        if AX.attribute(element, "AXEditableAncestor") != nil { return true }
        return false
    }

    /// AX read of the selected text (design §5.1 step 2).
    func axSelectedText() -> String? {
        guard let element else { return nil }
        return AX.string(element, kAXSelectedTextAttribute)
    }

    /// True when AX positively reports an empty selection.
    var axReportsEmptySelection: Bool {
        selectedRange.map { $0.length == 0 } ?? false
    }

    /// True when AX says the focused field has no text at all. VS Code can say
    /// this about a file full of text, and it doesn't correct itself.
    var axReportsEmptyField: Bool {
        element.flatMap { AX.string($0, kAXValueAttribute) }?.isEmpty ?? false
    }

    func refreshedRange() -> CFRange? {
        element.flatMap { AX.range($0) }
    }

    /// Caret or selection rectangle, falling back to the element frame, then nil (design §5.4).
    func caretRect() -> CGRect? {
        guard let element else { return nil }
        if let range = selectedRange, let r = AX.bounds(element, for: range) { return r }
        return AX.frame(element)
    }

    /// Whether the result may be written back: same app, same element, same range.
    func isStillCurrent() -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        guard let element else { return true } // nothing to compare; pid matched
        guard let appElement, let nowFocused = AX.element(appElement, kAXFocusedUIElementAttribute) else { return false }
        guard CFEqual(element, nowFocused) else { return false }
        if let before = selectedRange, let now = AX.range(nowFocused) {
            return before.location == now.location && before.length == now.length
        }
        return true
    }

    /// Text around the selection for `{{before}}` / `{{after}}`.
    func surroundingText(_ count: Int) -> (before: String?, after: String?) {
        guard let element, let range = selectedRange, count > 0 else { return (nil, nil) }
        let total = AX.int(element, kAXNumberOfCharactersAttribute) ?? Int.max
        let beforeStart = max(0, range.location - count)
        let before = AX.string(element, for: CFRange(location: beforeStart, length: range.location - beforeStart))
        let afterStart = range.location + range.length
        let afterLen = max(0, min(count, total - afterStart))
        let after = afterLen > 0 ? AX.string(element, for: CFRange(location: afterStart, length: afterLen)) : nil
        return (before, after)
    }

    /// The page's address: the nearest `AXWebArea` ancestor with a web `AXURL`, or
    /// the window's document if that is a web address. Never a file path.
    func webURL() -> String? {
        var current = element
        for _ in 0..<40 {
            guard let el = current else { break }
            if AX.string(el, kAXRoleAttribute) == "AXWebArea" {
                let value = AX.attribute(el, kAXURLAttribute)
                if let address = WebAddress.only((value as? URL)?.absoluteString ?? value as? String) { return address }
            }
            current = AX.element(el, kAXParentAttribute)
        }
        let window = appElement.flatMap { AX.element($0, kAXFocusedWindowAttribute) }
        return WebAddress.only(window.flatMap { AX.string($0, kAXDocumentAttribute) })
    }
}
