import AppKit
import ApplicationServices
import CoreGraphics

/// Diagnostics for failed cases.
enum Diag {
    /// Active event taps that belong to Quick Transform: "pid enabled/disabled".
    static func taps() -> String {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0 else { return "none" }
        var list = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
        guard CGGetEventTapList(count, &list, &count) == .success else { return "error" }
        let qt = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.diegoux.quicktransform").map(\.processIdentifier))
        let mine = list.prefix(Int(count)).filter { qt.contains($0.tappingProcess) }
        return mine.isEmpty ? "no Quick Transform taps (\(count) total)"
            : mine.map { "QT tap pid \($0.tappingProcess) \($0.enabled ? "enabled" : "disabled") mask=\(String($0.eventsOfInterest, radix: 16))" }.joined(separator: ", ")
    }

    /// The chooser's frame (top-left origin) while it is on screen.
    static func chooserFrame() -> CGRect? {
        let qt = Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.diegoux.quicktransform").map(\.processIdentifier))
        let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list where (w[kCGWindowLayer as String] as? Int) == NSWindow.Level.popUpMenu.rawValue {
            guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, qt.contains(pid),
                  let bounds = w[kCGWindowBounds as String] as? NSDictionary else { continue }
            return CGRect(dictionaryRepresentation: bounds)
        }
        return nil
    }

    static func windows(_ bundleID: String) -> String {
        guard let app = Driver.appElement(bundleID),
              let wins = Driver.attr(app, kAXWindowsAttribute) as? [AXUIElement] else { return "?" }
        return wins.map { "\(Driver.string($0, kAXRoleAttribute) ?? "?")/\(Driver.string($0, kAXSubroleAttribute) ?? "-")" }.joined(separator: ", ")
    }

    static func describeFocusedWindow() -> String {
        guard let app = NSWorkspace.shared.frontmostApplication else { return "no app" }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        guard let w = Driver.attr(el, kAXFocusedWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() else { return "no window" }
        return describe(w as! AXUIElement)
    }

    /// Text and button titles inside the focused element (e.g. a blocking sheet).
    static func describeFocused() -> String {
        guard let el = Driver.focused() else { return "nothing focused" }
        return describe(el)
    }

    static func describe(_ el: AXUIElement) -> String {
        var parts: [String] = []
        var queue = [el]
        var n = 0
        while !queue.isEmpty, n < 300 {
            let e = queue.removeFirst(); n += 1
            let role = Driver.string(e, kAXRoleAttribute) ?? ""
            let text = Driver.string(e, kAXTitleAttribute) ?? Driver.string(e, kAXValueAttribute) ?? Driver.string(e, kAXDescriptionAttribute) ?? ""
            if !text.isEmpty, ["AXButton", "AXStaticText", "AXHeading"].contains(role) { parts.append("\(role): \(text.prefix(80))") }
            queue.append(contentsOf: Driver.children(e))
        }
        return parts.joined(separator: " | ")
    }
}
