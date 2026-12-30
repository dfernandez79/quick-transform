import AppKit
import ApplicationServices
import CoreGraphics

/// Low-level input and Accessibility helpers for the harness.
///
/// Events come from the HID-state source, like a person typing. Chords never
/// leave a modifier logically held: modifiers ride on the key event's flags,
/// and no modifier key-down is ever posted. Opening the menu with ⌥ is the one
/// exception (`openMenu`).
enum Driver {
    // The harness is single-threaded.
    nonisolated(unsafe) static let source = CGEventSource(stateID: .hidSystemState)

    static let hyper: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]

    enum Key: CGKeyCode {
        case a = 0, c = 8, v = 9, w = 13, z = 6, n = 45
        case backslash = 42, quote = 39
        case digit1 = 18, digit2 = 19, digit3 = 20, digit4 = 21
        case delete = 51, returnKey = 36, escape = 53
        case left = 123, right = 124, down = 125, up = 126
    }

    static func press(_ key: Key, _ flags: CGEventFlags = []) {
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: key.rawValue, keyDown: down) else { continue }
            // As on a real keyboard. Without them, a hotkey on an arrow doesn't fire.
            let arrow = [.left, .right, .down, .up].contains(key)
            e.flags = arrow ? flags.union([.maskNumericPad, .maskSecondaryFn]) : flags
            e.post(tap: .cghidEventTap)
            pause(ms: 8)
        }
        pause(ms: 30)
    }

    /// Holds an arrow. The modifiers are released before it, as people do.
    static func holdArrow(_ key: Key, _ flags: CGEventFlags = [], seconds: Double) {
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: key.rawValue, keyDown: down) else { continue }
            e.flags = (down ? flags : []).union([.maskNumericPad, .maskSecondaryFn])
            e.post(tap: .cghidEventTap)
            if down { pause(ms: Int(seconds * 1000)) }
        }
        pause(ms: 30)
    }

    static func cmd(_ key: Key) { press(key, .maskCommand) }

    /// Types text as Unicode key events, bypassing the keyboard layout.
    static func type(_ text: String) {
        let units = Array(text.utf16)
        var i = 0
        while i < units.count {
            let chunk = Array(units[i..<min(i + 16, units.count)])
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                // Explicit: otherwise the flags of the last posted chord carry
                // over, and key code 0 with ⌘ is ⌘A.
                e.flags = []
                e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                e.post(tap: .cghidEventTap)
                pause(ms: 8)
            }
            i += 16
        }
        pause(ms: 80)
    }

    /// Clicks at a point in global (top-left origin) coordinates.
    static func click(_ p: CGPoint, count: Int = 1) {
        for n in 1...count {
            for type in [CGEventType.leftMouseDown, .leftMouseUp] {
                guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: .left) else { continue }
                e.setIntegerValueField(.mouseEventClickState, value: Int64(n))
                e.post(tap: .cghidEventTap)
                pause(ms: 15)
            }
        }
        pause(ms: 150)
    }

    static func pause(ms: Int) { Thread.sleep(forTimeInterval: Double(ms) / 1000) }

    /// Polls `condition` every 50 ms until it holds or `timeout` passes.
    @discardableResult
    static func wait(_ timeout: Double, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            pause(ms: 50)
        }
        return condition()
    }

    // MARK: Clipboard

    static var pasteboard: NSPasteboard { .general }

    static func setClipboard(_ s: String) {
        pasteboard.clearContents()
        pasteboard.setString(s, forType: .string)
    }

    static var clipboard: String? { pasteboard.string(forType: .string) }

    /// ⌘C and return what landed on the clipboard (nil if nothing changed).
    static func copySelection() -> String? {
        let before = pasteboard.changeCount
        cmd(.c)
        guard wait(1.5, { pasteboard.changeCount != before }) else { return nil }
        return clipboard
    }

    /// The whole text of the focused field: ⌘A then ⌘C.
    static func readAll() -> String? {
        cmd(.a)
        return copySelection()
    }

    // MARK: Apps

    static func open(_ url: URL, app: String) -> Bool {
        runOpen(["-a", app, url.path], app: app)
    }

    static func openApp(_ app: String) -> Bool {
        runOpen(["-a", app], app: app)
    }

    /// Runs `open` as a one-shot launchd job in the GUI domain, then makes
    /// sure the app is in front. An `open` spawned by the harness itself
    /// launches apps in the background: a background agent can't activate
    /// other apps (cooperative activation). One launched by launchd can, the
    /// same way `tart exec` can.
    private static func runOpen(_ arguments: [String], app: String) -> Bool {
        let label = "com.diegoux.quicktransform.harness.open.\(UUID().uuidString.prefix(8))"
        let plist = FileManager.default.temporaryDirectory.appendingPathComponent("\(label).plist")
        let job: [String: Any] = [
            "Label": label,
            "ProgramArguments": ["/usr/bin/open"] + arguments,
            "RunAtLoad": true,
            "LimitLoadToSessionType": "Aqua",
        ]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0),
              (try? data.write(to: plist)) != nil else { return false }
        defer {
            _ = launchctl(["bootout", "gui/\(getuid())/\(label)"])
            try? FileManager.default.removeItem(at: plist)
        }
        guard launchctl(["bootstrap", "gui/\(getuid())", plist.path]) == 0 else { return false }
        var running: NSRunningApplication?
        // First launches of Chrome and VS Code in a fresh VM are slow.
        wait(45) {
            running = NSWorkspace.shared.runningApplications.first {
                $0.localizedName == app || $0.bundleURL?.deletingPathExtension().lastPathComponent == app
            }
            return running.map { NSWorkspace.shared.frontmostApplication?.processIdentifier == $0.processIdentifier } ?? false
        }
        if let running { bringToFront(running) }
        return running != nil
    }

    @discardableResult
    private static func launchctl(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    static func bringToFront(_ app: NSRunningApplication) {
        let el = AXUIElementCreateApplication(app.processIdentifier)
        wait(5) {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return true }
            AXUIElementSetAttributeValue(el, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            app.activate()
            return false
        }
    }

    static var frontmostBundleID: String? { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }

    static func activate(_ bundleID: String) -> Bool {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return false }
        bringToFront(app)
        return frontmostBundleID == bundleID
    }

    static func quit(_ bundleID: String) {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
            app.terminate()
        }
        _ = wait(5) { NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) { app.forceTerminate() }
    }

    // MARK: Accessibility

    static func appElement(_ bundleID: String) -> AXUIElement? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return nil }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        // Chromium and Electron build their AX tree only when asked. Chrome
        // responds to AXEnhancedUserInterface (what VoiceOver sets); Electron
        // to AXManualAccessibility.
        AXUIElementSetAttributeValue(el, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if bundleID == "com.google.Chrome" {
            AXUIElementSetAttributeValue(el, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        return el
    }

    static func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
    }

    static func string(_ el: AXUIElement, _ name: String) -> String? { attr(el, name) as? String }

    static func children(_ el: AXUIElement) -> [AXUIElement] {
        (attr(el, kAXChildrenAttribute) as? [AXUIElement]) ?? []
    }

    /// The frontmost app's focused element. The system-wide query returns nil
    /// in some setups (seen in a Tart guest), so ask the app first.
    static func focused() -> AXUIElement? {
        if let app = NSWorkspace.shared.frontmostApplication {
            let el = AXUIElementCreateApplication(app.processIdentifier)
            if let v = attr(el, kAXFocusedUIElementAttribute), CFGetTypeID(v) == AXUIElementGetTypeID() {
                return (v as! AXUIElement)
            }
        }
        let sys = AXUIElementCreateSystemWide()
        guard let v = attr(sys, kAXFocusedUIElementAttribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    static func focusedWindow() -> AXUIElement? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let el = AXUIElementCreateApplication(app.processIdentifier)
        guard let w = attr(el, kAXFocusedWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        return (w as! AXUIElement)
    }

    /// Whether an app is in front with an element of this role focused. Asks the app,
    /// because NSWorkspace can be late for one that isn't in the Dock.
    static func appHasFocus(_ bundleID: String, on role: String) -> Bool {
        guard let app = appElement(bundleID), attr(app, kAXFrontmostAttribute) as? Bool == true,
              let focused = attr(app, kAXFocusedUIElementAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        return string(focused as! AXUIElement, kAXRoleAttribute) == role
    }

    static func focusedRole() -> String? { focused().flatMap { string($0, kAXRoleAttribute) } }

    /// Breadth-first search, bounded so a huge web page can't hang the run.
    static func find(in root: AXUIElement, maxNodes: Int = 4000, _ match: (AXUIElement) -> Bool) -> AXUIElement? {
        var queue = [root]
        var visited = 0
        while !queue.isEmpty, visited < maxNodes {
            let el = queue.removeFirst()
            visited += 1
            if match(el) { return el }
            queue.append(contentsOf: children(el))
        }
        return nil
    }

    static func element(domID: String, in app: AXUIElement) -> AXUIElement? {
        find(in: app) { string($0, "AXDOMIdentifier") == domID }
    }

    static func element(at p: CGPoint) -> AXUIElement? {
        var el: AXUIElement?
        return AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &el) == .success ? el : nil
    }

    /// Quick Transform's feedback pill, in top-left coordinates: its window at the
    /// status bar level that is below the menu bar, where the icon is.
    static func pillFrame() -> CGRect? {
        guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.diegoux.quicktransform").first?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return nil }
        return list.lazy.compactMap { info -> CGRect? in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
                  info[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.statusWindow)),
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), frame.minY > 5 else { return nil }
            return frame
        }.first
    }

    /// The buttons of the pill, from left to right. The pill isn't in the app's AX
    /// tree, but hit tests find what is in it.
    static func pillButtons() -> [(label: String, point: CGPoint)] {
        guard let pill = pillFrame() else { return [] }
        var found: [(label: String, first: CGFloat, last: CGFloat, element: AXUIElement)] = []
        for x in stride(from: pill.minX + 8, to: pill.maxX - 8, by: 4) {
            guard let el = element(at: CGPoint(x: x, y: pill.midY)), string(el, kAXRoleAttribute) == kAXButtonRole else { continue }
            if let i = found.indices.last, CFEqual(found[i].element, el) { found[i].last = x; continue }
            let label = [kAXDescriptionAttribute, kAXTitleAttribute].lazy.compactMap { string(el, $0) }.first { !$0.isEmpty }
            found.append((label ?? "", x, x, el))
        }
        return found.map { ($0.label, CGPoint(x: ($0.first + $0.last) / 2, y: pill.midY)) }
    }

    /// Asks for a screenshot, `<name>.png` in the results. The harness can't take one
    /// itself without another permission, so a loop outside it answers the request.
    /// Without that loop nothing happens.
    static func screenshot(_ name: String) {
        guard FileManager.default.fileExists(atPath: outDir.path + "/shots.on") else { return }
        pause(ms: 600) // animations
        let request = outDir.appendingPathComponent("\(name).want")
        try? Data().write(to: request)
        wait(8) { !FileManager.default.fileExists(atPath: request.path) }
    }

    /// Quick Transform's window with this title, once it is open.
    static func appWindow(_ title: String, timeout: Double = 5) -> AXUIElement? {
        var found: AXUIElement?
        wait(timeout) {
            guard let app = appElement("com.diegoux.quicktransform") else { return false }
            found = (attr(app, kAXWindowsAttribute) as? [AXUIElement])?.first { string($0, kAXTitleAttribute) == title }
            return found != nil
        }
        return found
    }

    /// Closes a window with its close button, whatever app is in front.
    static func close(_ window: AXUIElement) {
        if let button = attr(window, kAXCloseButtonAttribute) { perform((button as! AXUIElement)) }
        pause(ms: 700)
    }

    /// An element by role and by its title or description, once it is there.
    static func find(_ role: String, _ label: String, in root: AXUIElement, timeout: Double = 5) -> AXUIElement? {
        var found: AXUIElement?
        wait(timeout) {
            found = find(in: root) { el in
                string(el, kAXRoleAttribute) == role
                    && [kAXTitleAttribute, kAXDescriptionAttribute].contains { string(el, $0) == label }
            }
            return found != nil
        }
        return found
    }

    @discardableResult
    static func perform(_ el: AXUIElement?) -> Bool {
        el.map { AXUIElementPerformAction($0, kAXPressAction as CFString) == .success } ?? false
    }

    /// Opens Quick Transform's menu bar menu. With ⌥ held it also has the troubleshooting items.
    private static func openMenu(holdingOption: Bool) -> AXUIElement? {
        guard let app = appElement("com.diegoux.quicktransform"), let bar = attr(app, "AXExtrasMenuBar"),
              let item = children(bar as! AXUIElement).first else { return nil }
        // Returns an error although it works: the menu keeps the app busy.
        AXUIElementSetMessagingTimeout(item, 0.5)
        if holdingOption { option(down: true) }
        perform(item)
        if holdingOption { option(down: false) }
        return item
    }

    private static func option(down: Bool) {
        let e = CGEvent(keyboardEventSource: source, virtualKey: 58, keyDown: down)
        e?.flags = down ? .maskAlternate : []
        e?.post(tap: .cghidEventTap)
        pause(ms: 100)
    }

    /// Opens the menu, says if it has the item, and closes it.
    static func menuHas(_ title: String, holdingOption: Bool = false) -> Bool {
        guard let item = openMenu(holdingOption: holdingOption) else { return false }
        defer {
            press(.escape)
            pause(ms: 300)
        }
        return find(kAXMenuItemRole, title, in: item) != nil
    }

    /// The menu's items from top to bottom, with "" for a divider.
    static func menuTitles(holdingOption: Bool = false) -> [String] {
        guard let item = openMenu(holdingOption: holdingOption) else { return [] }
        defer {
            press(.escape)
            pause(ms: 300)
        }
        guard find(kAXMenuItemRole, "Quit Quick Transform", in: item) != nil, let menu = children(item).first else { return [] }
        return children(menu).map { string($0, kAXTitleAttribute) ?? "" }
    }

    static func chooseMenuItem(_ title: String, holdingOption: Bool = false) -> Bool {
        guard let item = openMenu(holdingOption: holdingOption),
              let entry = find(kAXMenuItemRole, title, in: item) else { return false }
        AXUIElementSetMessagingTimeout(entry, 0.5)
        perform(entry)
        return true
    }

    /// Center of an element in global top-left coordinates (what CGEvent uses).
    static func center(_ el: AXUIElement) -> CGPoint? {
        guard let pv = attr(el, kAXPositionAttribute), let sv = attr(el, kAXSizeAttribute) else { return nil }
        var p = CGPoint.zero
        var s = CGSize.zero
        guard AXValueGetValue(pv as! AXValue, .cgPoint, &p), AXValueGetValue(sv as! AXValue, .cgSize, &s) else { return nil }
        return CGPoint(x: p.x + min(s.width / 2, 60), y: p.y + min(s.height / 2, 20))
    }
}
