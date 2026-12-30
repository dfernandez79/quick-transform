import AppKit
import Foundation
import QuickTransformCore

struct CaseResult: Codable {
    enum Status: String, Codable { case pass = "PASS", fail = "FAIL", setupFailed = "SETUP_FAILED", skipped = "SKIPPED" }

    var target: String
    var test: String
    var status: Status
    var detail: String
    var captureMethod: String?
    var outputMethod: String?
    var outcome: String?
}

/// The commands the harness installs in config.json. The fake provider
/// uppercases the rendered prompt, so `{{selection}}` → SELECTION.
enum HarnessConfig {
    static let single = KeyCombo(keyCode: 42, modifiers: .hyper, key: "\\")
    static let group = KeyCombo(keyCode: 39, modifiers: .hyper, key: "'")

    static func command(_ name: String, _ combo: KeyCombo, order: Int) -> Command {
        Command(name: name, shortcut: combo, order: order,
                action: .prompt(PromptAction(provider: .appleOnDevice, prompt: "{{selection}}")),
                output: .replace, timeout: .seconds(20))
    }

    static func config(read: ReadMethod, write: WriteMethod, pasteRestoreDelayMs: Int? = nil) -> Config {
        var settings = AppSettings()
        if let pasteRestoreDelayMs { settings.pasteRestoreDelayMs = pasteRestoreDelayMs }
        settings.defaultReadMethod = read
        settings.defaultWriteMethod = write
        return Config(commands: [
            command("Upper", single, order: 0),
            command("G1", group, order: 0),
            command("G2", group, order: 1),
            command("G3", group, order: 2),
        ], settings: settings)
    }

    static func install(read: ReadMethod, write: WriteMethod, pasteRestoreDelayMs: Int? = nil, extra: [Command] = []) throws {
        var config = config(read: read, write: write, pasteRestoreDelayMs: pasteRestoreDelayMs)
        config.commands += extra
        try ConfigFile.default.save(config)
        // The app's watcher debounces for 150 ms and reloads.
        Driver.pause(ms: 1000)
    }
}

/// Watches runs.jsonl for the record of the run a hotkey started.
struct RunWatcher {
    let store = RunLogStore.default
    let before: Set<UUID>

    init() { before = Set(RunLogStore.default.load().map(\.id)) }

    func newRecord(timeout: Double) -> RunRecord? {
        var found: RunRecord?
        Driver.wait(timeout) {
            found = store.load().first { !before.contains($0.id) && $0.finishedAt != nil }
            return found != nil
        }
        return found
    }
}

enum Cases {
    static let typed = "alpha beta gamma"
    static let sentinel = "qt-harness-clipboard-sentinel"

    static func fireSingle() { Driver.press(.backslash, Driver.hyper) }
    static func fireGroup() { Driver.press(.quote, Driver.hyper) }

    struct Baseline { var text: String; var word: String }
    enum Setup { case success(Baseline), failure(String) }

    /// Types the sample, selects its last word, and checks the precondition.
    /// Compares against what the field really holds (autocorrect may differ).
    static func setUpText() -> Setup {
        Driver.cmd(.a)
        Driver.press(.delete)
        Driver.type(typed)
        Driver.pause(ms: 300)
        guard let all = Driver.readAll()?.trimmingCharacters(in: .newlines), !all.isEmpty else {
            return .failure("could not read the typed text back (front: \(Driver.frontmostBundleID ?? "nil"), focused role: \(Driver.focusedRole() ?? "nil")\(Driver.focusedRole() == "AXTextArea" ? "" : "; window: " + Diag.describeFocusedWindow()))")
        }
        Driver.cmd(.right)                     // ⌘→: end of line, collapse selection
        Driver.press(.left, [.maskAlternate, .maskShift]) // ⌥⇧←: select the last word
        guard let word = Driver.copySelection(), !word.isEmpty, all.hasSuffix(word) else {
            return .failure("could not select the last word (got \"\(all)\")")
        }
        return .success(Baseline(text: all, word: word))
    }

    static func expectedAfterReplace(_ b: Baseline) -> String {
        String(b.text.dropLast(b.word.count)) + b.word.uppercased()
    }

    static func annotate(_ r: inout CaseResult, _ rec: RunRecord?) {
        r.captureMethod = rec?.captureMethod?.rawValue
        r.outputMethod = rec?.outputMethod?.rawValue
        r.outcome = rec?.outcome?.rawValue
    }

    /// Replace, one-step undo and clipboard restore, under one read/write method.
    static func replace(_ t: Target, fixtures: Fixtures, read: ReadMethod, write: WriteMethod, label: String) -> CaseResult {
        var r = CaseResult(target: t.name, test: label, status: .fail, detail: "")
        do { try HarnessConfig.install(read: read, write: write) } catch {
            r.status = .setupFailed; r.detail = "config: \(error)"; return r
        }
        if let why = t.prepare(fixtures) { r.status = .setupFailed; r.detail = why; return r }
        let base: Baseline
        switch setUpText() {
        case .failure(let why): r.status = .setupFailed; r.detail = why; return r
        case .success(let b): base = b
        }
        Driver.setClipboard(sentinel)
        let watcher = RunWatcher()
        fireSingle()
        guard let rec = watcher.newRecord(timeout: 15) else {
            r.detail = "no run record within 15 s (is Quick Transform running, with Accessibility?)"
            return r
        }
        annotate(&r, rec)
        if let err = rec.errorMessage { r.detail = "run failed: \(err)" + (rec.errorDetail.map { " (\($0))" } ?? ""); return r }
        Driver.pause(ms: 700) // pasteRestoreDelayMs is 300
        let clipboardOK = Driver.clipboard == sentinel
        let after = Driver.readAll()?.trimmingCharacters(in: .newlines)
        let replaced = after == expectedAfterReplace(base)
        Driver.cmd(.z)
        Driver.pause(ms: 300)
        let undone = Driver.readAll()?.trimmingCharacters(in: .newlines)
        let undoOK = undone == base.text
        var notes: [String] = []
        notes.append(replaced ? "replaced" : "not replaced (got \"\(after ?? "nil")\")")
        notes.append(undoOK ? "one ⌘Z restores" : "⌘Z gave \"\(undone ?? "nil")\"")
        notes.append(clipboardOK ? "clipboard restored" : "clipboard not restored")
        r.detail = notes.joined(separator: "; ")
        r.status = (replaced && undoOK && clipboardOK) ? .pass : .fail
        return r
    }

    /// With only a caret (nothing selected), a run must stop at "No text
    /// selected" and change nothing. Guards the AX-empty rule: without it,
    /// editors that copy the whole line on ⌘C would get that line pasted in.
    static func noSelection(_ t: Target, fixtures: Fixtures) -> CaseResult {
        var r = CaseResult(target: t.name, test: "nothing selected", status: .fail, detail: "")
        do { try HarnessConfig.install(read: .auto, write: .paste) } catch {
            r.status = .setupFailed; r.detail = "config: \(error)"; return r
        }
        if let why = t.prepare(fixtures) { r.status = .setupFailed; r.detail = why; return r }
        let base: Baseline
        switch setUpText() {
        case .failure(let why): r.status = .setupFailed; r.detail = why; return r
        case .success(let b): base = b
        }
        Driver.cmd(.right) // collapse the selection to a caret at the end
        Driver.pause(ms: 200)
        Driver.setClipboard(sentinel)
        let watcher = RunWatcher()
        fireSingle()
        guard let rec = watcher.newRecord(timeout: 15) else { r.detail = "no run record within 15 s"; return r }
        annotate(&r, rec)
        Driver.pause(ms: 700)
        let clipboardOK = Driver.clipboard == sentinel
        let after = Driver.readAll()?.trimmingCharacters(in: .newlines)
        let stopped = rec.errorMessage == "No text selected"
        let unchanged = after == base.text
        r.detail = [
            stopped ? "stopped: No text selected" : "UNEXPECTED: \(rec.errorMessage ?? "ran and delivered \(rec.outcome?.rawValue ?? "?")")",
            rec.errorDetail.map { "(\($0))" } ?? "",
            unchanged ? "text unchanged" : "TEXT CHANGED to \"\(after ?? "nil")\"",
            clipboardOK ? "clipboard restored" : "clipboard not restored",
        ].filter { !$0.isEmpty }.joined(separator: "; ")
        r.status = (stopped && unchanged && clipboardOK) ? .pass : .fail
        return r
    }

    /// Read-only targets must fall back to the clipboard and paste nothing.
    static func readOnly(_ t: Target, fixtures: Fixtures) -> CaseResult {
        var r = CaseResult(target: t.name, test: "clipboard fallback", status: .fail, detail: "")
        do { try HarnessConfig.install(read: .auto, write: .paste) } catch {
            r.status = .setupFailed; r.detail = "config: \(error)"; return r
        }
        if let why = t.prepare(fixtures) { r.status = .setupFailed; r.detail = why; return r }
        guard let selected = t.selectContent(), !selected.isEmpty else {
            r.status = .setupFailed; r.detail = "could not select any text"; return r
        }
        let screenBefore = Driver.focused().flatMap { Driver.string($0, kAXValueAttribute) }
        Driver.setClipboard(sentinel)
        let watcher = RunWatcher()
        fireSingle()
        guard let rec = watcher.newRecord(timeout: 15) else { r.detail = "no run record within 15 s"; return r }
        annotate(&r, rec)
        if let err = rec.errorMessage { r.detail = "run failed: \(err)" + (rec.errorDetail.map { " (\($0))" } ?? ""); return r }
        Driver.pause(ms: 1500)
        let clip = Driver.clipboard ?? ""
        let screenAfter = Driver.focused().flatMap { Driver.string($0, kAXValueAttribute) }
        let fellBack = rec.outcome == .copiedFallback && rec.outputMethod == .clipboard
        let copied = clip.trimmingCharacters(in: .whitespacesAndNewlines) == selected.uppercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let untouched = screenBefore == nil || screenBefore == screenAfter
        r.detail = [
            fellBack ? "fell back to clipboard" : "outcome \(rec.outcome?.rawValue ?? "nil")",
            copied ? "result on clipboard" : "clipboard has \"\(clip.prefix(60))\"",
            screenBefore == nil ? "content not readable over AX" : (untouched ? "content unchanged" : "CONTENT CHANGED"),
        ].joined(separator: "; ")
        r.status = (fellBack && copied && untouched) ? .pass : .fail
        return r
    }

    // MARK: Cancel while pasting (TextEdit)

    /// Presses the pill's ✕ after the paste, while the app waits to restore the
    /// clipboard. That used to leave the app busy, so the next shortcut did nothing.
    static func cancelWhilePasting(fixtures: Fixtures, textEdit: Target) -> CaseResult {
        var r = CaseResult(target: "TextEdit", test: "✕ while pasting, then a new run", status: .setupFailed, detail: "")
        // A long delay leaves time to find the button and press it.
        do { try HarnessConfig.install(read: .auto, write: .paste, pasteRestoreDelayMs: 3000) } catch { r.detail = "config: \(error)"; return r }
        if let why = textEdit.prepare(fixtures) { r.detail = why; return r }
        let first: Baseline
        switch setUpText() {
        case .failure(let why): r.detail = why; return r
        case .success(let b): first = b
        }
        let w = RunWatcher()
        fireSingle()
        // Over AX, because ⌘C would change the clipboard the app is about to restore.
        let pasted = Driver.wait(10) {
            Driver.focused().flatMap { Driver.string($0, kAXValueAttribute) }?.trimmingCharacters(in: .newlines) == expectedAfterReplace(first)
        }
        guard pasted else { r.detail = "the first run didn't replace the text"; return r }
        guard let button = Driver.pillButtons().first(where: { $0.label == "Cancel Upper" })?.point else {
            r.status = .fail
            r.detail = "no \"Cancel Upper\" button in the pill, only \(Driver.pillButtons().map(\.label))"
            return r
        }
        guard w.newRecord(timeout: 0) == nil else { r.detail = "the run ended before ✕ was clicked"; return r }
        Driver.click(button)
        let rec1 = w.newRecord(timeout: 8)
        Driver.pause(ms: 3500) // past the restore delay, whatever ✕ did

        let second: Baseline
        switch setUpText() {
        case .failure(let why): r.detail = why; return r
        case .success(let b): second = b
        }
        let w2 = RunWatcher()
        fireSingle()
        let rec2 = w2.newRecord(timeout: 10)
        Driver.pause(ms: 300)
        let after = Driver.readAll()?.trimmingCharacters(in: .newlines)
        annotate(&r, rec2)
        let ok1 = rec1?.outcome == .replaced && rec1?.cancelled == false
        let ok2 = rec2?.outcome == .replaced && after == expectedAfterReplace(second)
        r.detail = [
            ok1 ? "first run finished as replaced" : "first run: outcome \(rec1?.outcome?.rawValue ?? "nil"), cancelled \(rec1?.cancelled ?? false)",
            ok2 ? "next shortcut works" : "NEXT SHORTCUT: \(rec2 == nil ? "no run" : "outcome \(rec2?.outcome?.rawValue ?? "nil")"), text \"\(after ?? "nil")\"",
        ].joined(separator: "; ")
        r.status = ok1 && ok2 ? .pass : .fail
        return r
    }

    /// What VoiceOver reads for the buttons of an error.
    static func errorButtonLabels(fixtures: Fixtures, textEdit: Target) -> CaseResult {
        var r = CaseResult(target: "TextEdit", test: "labels of the error buttons", status: .setupFailed, detail: "")
        do { try HarnessConfig.install(read: .auto, write: .paste) } catch { r.detail = "config: \(error)"; return r }
        if let why = textEdit.prepare(fixtures) { r.detail = why; return r }
        if case .failure(let why) = setUpText() { r.detail = why; return r }
        Driver.press(.right) // nothing selected, which is an error
        let w = RunWatcher()
        fireSingle()
        guard w.newRecord(timeout: 10)?.errorMessage != nil else { r.detail = "the run didn't fail"; return r }
        Driver.pause(ms: 1000) // the pill grows
        let buttons = Driver.pillButtons()
        r.detail = "\(buttons.map(\.label))"
        r.status = buttons.map(\.label) == ["Log", "Retry", "Dismiss"] ? .pass : .fail
        if let last = buttons.last { Driver.click(last.point) } // Dismiss
        return r
    }

    /// The welcome window's practice text: the app reads and changes its own window.
    static func practiceText(read: ReadMethod) -> CaseResult {
        var r = CaseResult(target: "Welcome window", test: "practice text, \(read == .copy ? "⌘C read" : "default read")", status: .setupFailed, detail: "")
        do { try HarnessConfig.install(read: read, write: .paste) } catch { r.detail = "config: \(error)"; return r }
        guard Driver.chooseMenuItem("Show Welcome Window…", holdingOption: true),
              let window = Driver.appWindow("Welcome to Quick Transform") else { r.detail = "no welcome window"; return r }
        defer { Driver.close(window) }
        // Welcome, Accessibility, key, practice: "Not Now" where nothing is set.
        for _ in 0..<3 {
            guard let next = ["Get Started", "Continue", "Not Now"].lazy.compactMap({ Driver.find(kAXButtonRole, $0, in: window, timeout: 0.5) }).first
            else { r.detail = "no button to go on"; return r }
            Driver.perform(next)
            Driver.pause(ms: 900)
        }
        guard let field = Driver.find(kAXTextAreaRole, "Practice text", in: window), let point = Driver.center(field) else { r.detail = "no practice text"; return r }
        Driver.click(point) // brings the window to the front
        Driver.cmd(.a)
        let before = Driver.string(field, kAXValueAttribute) ?? ""
        let w = RunWatcher()
        fireSingle()
        guard let rec = w.newRecord(timeout: 15) else { r.status = .fail; r.detail = "no run record within 15 s"; return r }
        annotate(&r, rec)
        Driver.pause(ms: 700)
        let after = Driver.string(field, kAXValueAttribute) ?? ""
        r.status = !before.isEmpty && after == before.uppercased() && rec.outcome == .replaced ? .pass : .fail
        r.detail = rec.errorMessage ?? "\"\(before.prefix(20))…\" became \"\(after.prefix(20))…\""
        return r
    }

    /// An app the user hasn't allowed (macOS 27.3). Needs a VM where Quick Transform
    /// has access to some apps and not to `t`.
    static func notAllowed(_ t: Target, name: String, fixtures: Fixtures) -> CaseResult {
        var r = CaseResult(target: t.name, test: "app that isn't allowed", status: .setupFailed, detail: "")
        do { try HarnessConfig.install(read: .auto, write: .paste) } catch { r.detail = "config: \(error)"; return r }
        if let why = t.prepare(fixtures) { r.detail = why; return r }
        guard let selected = t.selectContent(), !selected.isEmpty else { r.detail = "could not select any text"; return r }
        Driver.setClipboard(sentinel)
        var notes: [String] = [], ok = true
        func check(_ good: Bool, _ note: String) { ok = ok && good; notes.append((good ? "" : "WRONG: ") + note) }

        for (label, fire) in [("command", fireSingle), ("chooser", fireGroup)] {
            let w = RunWatcher()
            fire()
            guard let rec = w.newRecord(timeout: 15) else { r.status = .fail; r.detail = "\(label): no run record within 15 s"; return r }
            if rec.outcome != nil { r.detail = "Quick Transform is allowed in \(name). Use a VM where it isn't."; return r }
            check(rec.errorMessage == "Quick Transform can’t access \(name) yet", "\(label): \(rec.errorMessage ?? "no error")")
            check(Diag.chooserFrame() == nil, "no chooser")
            Driver.pause(ms: 1000) // the pill grows
        }
        check(Driver.clipboard == sentinel, "clipboard untouched")
        let buttons = Driver.pillButtons()
        check(buttons.map(\.label) == ["Allow…", "Dismiss"], "buttons \(buttons.map(\.label))")
        if let allow = buttons.first {
            Driver.click(allow.point)
            let settings = "com.apple.systempreferences", clicked = Date()
            func seconds() -> String { String(format: "%.1f s", Date().timeIntervalSince(clicked)) }
            let runs = Driver.wait(20) { !NSRunningApplication.runningApplications(withBundleIdentifier: settings).isEmpty }
            let started = seconds()
            let front = runs && Driver.wait(10) {
                // Without the run loop, NSWorkspace keeps saying which app was in front before.
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                return Driver.frontmostBundleID == settings
            }
            check(front, "Allow… opens System Settings: running \(runs) (\(started)), in front \(front) (\(seconds())), front app \(Driver.frontmostBundleID ?? "none")")
        }
        if let dismiss = Driver.pillButtons().last {
            Driver.click(dismiss.point)
            Driver.pause(ms: 500)
        }
        check(Driver.pillButtons().isEmpty, "Dismiss closes it")
        Driver.quit("com.apple.systempreferences")
        r.detail = notes.joined(separator: "; ")
        r.status = ok ? .pass : .fail
        return r
    }

    /// Run Log, Pause Shortcuts and Debug show only with ⌥, next to each other. Debug opens the welcome window.
    static func debugMenu() -> CaseResult {
        var r = CaseResult(target: "Menu bar", test: "Run Log, Pause Shortcuts and Debug only with ⌥", status: .fail, detail: "")
        let quit = Driver.menuHas("Quit Quick Transform") // it did open
        let items = ["Run Log…", "Pause Shortcuts", "Debug"]
        let without = items.contains { Driver.menuHas($0) }
        let titles = Driver.menuTitles(holdingOption: true)
        let with = Array(titles.suffix(6)) == [""] + items + ["", "Quit Quick Transform"]
        let after = items.contains { Driver.menuHas($0) }
        let window = Driver.chooseMenuItem("Show Welcome Window…", holdingOption: true) ? Driver.appWindow("Welcome to Quick Transform") : nil
        let welcome = window != nil
        // Not ⌘W: macOS may leave another app in front, and it would get the keys.
        let front = Driver.frontmostBundleID ?? "none"
        if let window { Driver.close(window) }
        r.status = quit && !without && with && !after && welcome ? .pass : .fail
        r.detail = "menu opened: \(quit); shown without ⌥: \(without), in order with ⌥: \(with), without it again: \(after); welcome window: \(welcome), app in front: \(front)"
        return r
    }

    static func menuOrder() -> CaseResult {
        let expected = ["Show Commands", "Edit Commands", "", "Copy Last Result", "",
                        "Settings…", "About Quick Transform", "", "Quit Quick Transform"]
        let titles = Driver.menuTitles()
        return CaseResult(target: "Menu bar", test: "items in order", status: titles == expected ? .pass : .fail,
                          detail: titles.map { $0.isEmpty ? "—" : $0 }.joined(separator: " | "))
    }

    /// It has the version, and opens the form for a new issue in the browser.
    static func about() -> CaseResult {
        var r = CaseResult(target: "Menu bar", test: "About window", status: .fail, detail: "")
        guard Driver.chooseMenuItem("About Quick Transform"), let window = Driver.appWindow("About Quick Transform") else { r.detail = "no window"; return r }
        defer { Driver.close(window) }
        let version = Driver.find(in: window) { Driver.string($0, kAXValueAttribute)?.hasPrefix("Version ") == true }
            .flatMap { Driver.string($0, kAXValueAttribute) }
        Driver.screenshot("about")
        let browser = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://github.com")!).flatMap { Bundle(url: $0)?.bundleIdentifier }
        let pressed = Driver.perform(Driver.find(kAXButtonRole, "Report an Issue…", in: window))
        let opened = browser != nil && Driver.wait(20) {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05)) // or NSWorkspace doesn't notice
            return Driver.frontmostBundleID == browser
        }
        if let browser { Driver.quit(browser) }
        r.status = version != nil && pressed && opened ? .pass : .fail
        r.detail = "\(version ?? "no version"); button pressed: \(pressed); \(browser ?? "no browser") in front: \(opened)"
        return r
    }

    /// The app is in the Dock and ⌘-Tab until its last window closes.
    static func dockIcon() -> CaseResult {
        var r = CaseResult(target: "Dock", test: "icon only with a window open", status: .fail, detail: "")
        func inDock(_ expected: Bool) -> Bool {
            Driver.wait(3) {
                NSRunningApplication.runningApplications(withBundleIdentifier: "com.diegoux.quicktransform").first?.activationPolicy == (expected ? .regular : .accessory)
            }
        }
        let before = inDock(false)
        guard Driver.chooseMenuItem("Edit Commands"), let edit = Driver.appWindow("Edit Commands") else { r.detail = "no Edit Commands window"; return r }
        let one = inDock(true)
        Driver.screenshot("dock")
        guard Driver.chooseMenuItem("Settings…"), let settings = Driver.appWindow("General") else { r.detail = "no Settings window"; return r }
        Driver.close(settings)
        let stillOne = inDock(true)
        Driver.close(edit)
        let after = inDock(false)
        r.status = before && one && stillOne && after ? .pass : .fail
        r.detail = "hidden before: \(before); with a window: \(one); with one of two closed: \(stillOne); hidden after: \(after)"
        return r
    }

    /// What a model says when it fails can quote the text, so it stays out of both logs.
    static func modelErrorIsPrivate(fixtures: Fixtures, textEdit: Target) -> CaseResult {
        var r = CaseResult(target: "TextEdit", test: "a model's error message isn't logged", status: .setupFailed, detail: "")
        do { try HarnessConfig.install(read: .auto, write: .paste) } catch { r.detail = "config: \(error)"; return r }
        guard Driver.chooseMenuItem("Force Provider Error", holdingOption: true) else { r.detail = "no menu item"; return r }
        defer { _ = Driver.chooseMenuItem("Force Provider Error", holdingOption: true) }
        Driver.pause(ms: 500)
        if let why = textEdit.prepare(fixtures) { r.detail = why; return r }
        if case .failure(let why) = setUpText() { r.detail = why; return r }
        let w = RunWatcher()
        fireSingle()
        guard let record = w.newRecord(timeout: 10) else { r.detail = "no run"; return r }
        annotate(&r, record)
        Driver.pause(ms: 2000) // the system log takes a moment
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        p.arguments = ["show", "--last", "1m", "--style", "compact", "--predicate", "subsystem == 'com.diegoux.quicktransform'"]
        p.standardOutput = pipe
        do { try p.run() } catch { r.detail = "log: \(error)"; return r }
        let system = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        let disk = record.errorMessage == "The model failed." && record.errorDetail == nil
        let unified = system.contains("The model failed.") && !system.contains("Forced error")
        r.status = disk && unified ? .pass : .fail
        r.detail = "log file \(disk ? "clean" : "HAS IT"); system log \(unified ? "clean" : "HAS IT, OR NO ENTRY")"
        if let last = Driver.pillButtons().last { Driver.click(last.point) } // Dismiss
        return r
    }

    // MARK: Chooser (TextEdit)

    static func chooser(fixtures: Fixtures, textEdit: Target) -> [CaseResult] {
        var results: [CaseResult] = []
        func run(_ name: String, read: ReadMethod = .auto, extra: [Command] = [], _ body: (Baseline) -> (Bool, String)) {
            var r = CaseResult(target: "TextEdit", test: "chooser: \(name)", status: .fail, detail: "")
            do { try HarnessConfig.install(read: read, write: .paste, extra: extra) } catch { r.status = .setupFailed; r.detail = "\(error)"; results.append(r); return }
            if let why = textEdit.prepare(fixtures) { r.status = .setupFailed; r.detail = why; results.append(r); return }
            switch setUpText() {
            case .failure(let why): r.status = .setupFailed; r.detail = why
            case .success(let b):
                let (ok, detail) = body(b)
                let leak = keysStillReserved()
                r.status = ok && leak == nil ? .pass : .fail
                r.detail = detail + "; " + (leak ?? "keys released")
            }
            results.append(r)
        }
        func text() -> String? { Driver.readAll()?.trimmingCharacters(in: .newlines) }
        /// Waits for the run of `name` and checks what it left in the document.
        func ran(_ name: String, _ w: RunWatcher, _ expected: String, capture: CaptureMethod? = nil) -> (Bool, String) {
            let rec = w.newRecord(timeout: 15)
            Driver.pause(ms: 500)
            let after = text()
            return (rec?.commandName == name && after == expected && (capture == nil || rec?.captureMethod == capture),
                    "ran \(rec?.commandName ?? "nothing") (capture \(rec?.captureMethod?.rawValue ?? "-")); text \"\(after ?? "nil")\"")
        }
        func appears() -> Bool { Driver.wait(2) { Diag.chooserFrame() != nil } }
        func closes() -> Bool { Driver.wait(2) { Diag.chooserFrame() == nil } }

        // Repeated, because it is a race. The first round is also the first use of the
        // chooser since the app started, which is the slowest.
        run("fast path (shortcut, then 2 within 30 ms), 8 times") { b in
            for round in 1...8 {
                if round > 1, case .failure(let why) = setUpText() { return (false, "round \(round): \(why)") }
                let w = RunWatcher()
                fireGroup()
                Driver.press(.digit2)
                let (ok, detail) = ran("G2", w, expectedAfterReplace(b))
                if !ok { return (false, "round \(round): \(detail)") }
            }
            return (true, "ran G2 every time")
        }

        // With ⌘C capture (~400 ms incl. modifier wait), the digit arrives while
        // capture is still running: it must be buffered, not typed into TextEdit.
        run("digit during ⌘C capture is buffered", read: .copy) { b in
            let w = RunWatcher()
            fireGroup()
            Driver.press(.digit2)
            return ran("G2", w, expectedAfterReplace(b), capture: .copy)
        }

        run("digit with modifiers still held (⌃⌥⇧⌘3)") { b in
            let w = RunWatcher()
            fireGroup()
            Driver.press(.digit3, Driver.hyper)
            return ran("G3", w, expectedAfterReplace(b))
        }

        run("digit with some modifiers still held (⌃⇧3)") { b in
            let w = RunWatcher()
            fireGroup()
            Driver.press(.digit3, [.maskControl, .maskShift])
            return ran("G3", w, expectedAfterReplace(b))
        }

        run("arrows and Return") { b in
            let w = RunWatcher()
            fireGroup()
            let shown = appears()
            Driver.press(.down)
            Driver.press(.down)
            Driver.press(.up)
            Driver.press(.returnKey)
            let (ok, detail) = ran("G2", w, expectedAfterReplace(b))
            return (ok && shown, detail)
        }

        // 40 rows, so the highlight can't wrap around and hide a repeat that never stops.
        let long = KeyCombo(keyCode: 21, modifiers: .hyper, key: "4")
        let rows = (1...40).map { HarnessConfig.command("R\($0)", long, order: $0) }
        for (label, flags) in [("↓", CGEventFlags()), ("✦↓, modifiers released first", Driver.hyper)] {
            run("holding \(label) repeats until released", extra: rows) { b in
                let delay = NSEvent.keyRepeatDelay, interval = NSEvent.keyRepeatInterval
                let w = RunWatcher()
                Driver.press(.digit4, Driver.hyper)
                let shown = appears()
                Driver.holdArrow(.down, flags, seconds: delay + interval * 10)
                Driver.pause(ms: Int(interval * 15_000)) // a stuck repeat would go on here
                Driver.press(.returnKey)
                let rec = w.newRecord(timeout: 15)
                Driver.pause(ms: 500)
                let row = rec.flatMap { Int($0.commandName.dropFirst()) } ?? 0
                // Row 1, one step for the press, then about 10 repeats.
                return (shown && (8...15).contains(row) && text() == expectedAfterReplace(b),
                        "stopped at row \(row) of 40, expected about 12 (delay \(delay) s, interval \(interval) s)")
            }
        }

        run("Esc cancels, selection intact") { b in
            let w = RunWatcher()
            fireGroup()
            let shown = appears()
            Driver.press(.escape)
            let closed = closes()
            let rec = w.newRecord(timeout: 2)
            let selected = Driver.copySelection()
            return (shown && closed && rec == nil && selected == b.word,
                    "shown: \(shown); closed: \(closed); run: \(rec?.commandName ?? "none"); selection \"\(selected ?? "nil")\"")
        }

        // The key replaces the selection, so the result must not be pasted.
        run("another key goes to the app, then 2 copies") { b in
            let w = RunWatcher()
            fireGroup()
            let shown = appears()
            Driver.type("x")
            let stays = Diag.chooserFrame() != nil
            Driver.press(.digit2)
            let rec = w.newRecord(timeout: 15)
            Driver.pause(ms: 500)
            let clipboard = Driver.clipboard
            let after = text()
            return (shown && stays && rec?.outcome == .copiedFallback && clipboard == b.word.uppercased()
                        && after == String(b.text.dropLast(b.word.count)) + "x",
                    "chooser stays: \(stays); outcome \(rec?.outcome?.rawValue ?? "-"); clipboard \"\(clipboard ?? "nil")\"; text \"\(after ?? "nil")\"")
        }

        run("a click outside closes it") { b in
            let w = RunWatcher()
            fireGroup()
            let shown = appears()
            guard let f = Diag.chooserFrame() else { return (false, "chooser not shown") }
            Driver.click(CGPoint(x: f.midX, y: f.maxY + 60))
            let closed = closes()
            let rec = w.newRecord(timeout: 2)
            let after = text()
            return (shown && closed && rec == nil && after == b.text,
                    "closed: \(closed); run: \(rec?.commandName ?? "none"); text \"\(after ?? "nil")\"")
        }

        run("a click on a row runs it") { b in
            let w = RunWatcher()
            fireGroup()
            _ = appears()
            guard let f = Diag.chooserFrame() else { return (false, "chooser not shown") }
            Driver.click(CGPoint(x: f.midX, y: f.minY + 12 + 26 * 1.5)) // second row
            return ran("G2", w, expectedAfterReplace(b))
        }

        let clash = KeyCombo(keyCode: 19, modifiers: .hyper, key: "2")
        run("a shortcut on ✦2 waits until it closes", extra: [HarnessConfig.command("Clash", clash, order: 0)]) { b in
            let w = RunWatcher()
            fireGroup()
            Driver.press(.digit2, Driver.hyper)
            let (first, detail) = ran("G2", w, expectedAfterReplace(b))
            _ = Driver.copySelection() // text() left everything selected
            let w2 = RunWatcher()
            Driver.press(.digit2, Driver.hyper)
            let (second, detail2) = ran("Clash", w2, b.text.uppercased())
            return (first && second, detail + "; then " + detail2)
        }

        // Not the chooser, but the only other key the app posts: ⌘A.
        let all = KeyCombo(keyCode: 20, modifiers: .hyper, key: "3")
        var selectAll = HarnessConfig.command("All", all, order: 0)
        selectAll.emptySelection = .selectAll
        run("(none) ⌘A when nothing is selected", extra: [selectAll]) { b in
            Driver.cmd(.right)
            let w = RunWatcher()
            Driver.press(.digit3, Driver.hyper)
            return ran("All", w, b.text.uppercased(), capture: .selectAllCopy)
        }
        return results
    }

    /// Types the chooser's keys into the document. Returns what is wrong if one
    /// is still taken, or if the app has an event tap.
    static func keysStillReserved() -> String? {
        let taps = Diag.taps()
        guard taps.hasPrefix("no Quick Transform taps") || taps == "none" else { return "UNEXPECTED EVENT TAP: \(taps)" }
        Driver.cmd(.a)
        Driver.press(.delete)
        for key in [Driver.Key.digit1, .returnKey, .digit2, .up, .digit3] { Driver.press(key) }
        Driver.pause(ms: 200)
        let typed = Driver.readAll()?.trimmingCharacters(in: .newlines)
        return typed == "13\n2" ? nil : "KEYS STILL TAKEN: 1 ⏎ 2 ↑ 3 gave \"\(typed ?? "nil")\""
    }
}
