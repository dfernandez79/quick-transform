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

    static func install(read: ReadMethod, write: WriteMethod, pasteRestoreDelayMs: Int? = nil) throws {
        try ConfigFile.default.save(config(read: read, write: write, pasteRestoreDelayMs: pasteRestoreDelayMs))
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

    /// The Debug menu shows only with ⌥, and opens the welcome window.
    static func debugMenu() -> CaseResult {
        var r = CaseResult(target: "Menu bar", test: "Debug menu only with ⌥", status: .fail, detail: "")
        let quit = Driver.menuHas("Quit Quick Transform") // it did open
        let without = Driver.menuHas("Debug") || Driver.menuHas("Pause Shortcuts")
        let with = Driver.menuHas("Debug", holdingOption: true) && Driver.menuHas("Pause Shortcuts", holdingOption: true)
        let after = Driver.menuHas("Debug")
        let welcome = Driver.chooseMenuItem("Show Welcome Window…", holdingOption: true) && Driver.appWindow("Welcome to Quick Transform") != nil
        if welcome { Driver.cmd(.w); Driver.pause(ms: 500) }
        r.status = quit && !without && with && !after && welcome ? .pass : .fail
        r.detail = "menu opened: \(quit); Debug without ⌥: \(without), with ⌥: \(with), without it again: \(after); welcome window: \(welcome)"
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
        guard Driver.chooseMenuItem("Edit Commands…"), let edit = Driver.appWindow("Edit Commands") else { r.detail = "no Edit Commands window"; return r }
        let one = inDock(true)
        Driver.screenshot("dock")
        guard Driver.chooseMenuItem("Settings…"), let settings = Driver.appWindow("General") else { r.detail = "no Settings window"; return r }
        func close(_ window: AXUIElement) {
            if let button = Driver.attr(window, kAXCloseButtonAttribute) { Driver.perform((button as! AXUIElement)) }
            Driver.pause(ms: 700)
        }
        close(settings)
        let stillOne = inDock(true)
        close(edit)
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
        func run(_ name: String, read: ReadMethod = .auto, _ body: (Baseline) -> (Bool, String)) {
            var r = CaseResult(target: "TextEdit", test: "chooser: \(name)", status: .fail, detail: "")
            do { try HarnessConfig.install(read: read, write: .paste) } catch { r.status = .setupFailed; r.detail = "\(error)"; results.append(r); return }
            if let why = textEdit.prepare(fixtures) { r.status = .setupFailed; r.detail = why; results.append(r); return }
            switch setUpText() {
            case .failure(let why): r.status = .setupFailed; r.detail = why
            case .success(let b):
                let (ok, detail) = body(b)
                r.status = ok ? .pass : .fail
                r.detail = detail
            }
            results.append(r)
        }

        run("fast path (shortcut, then 2 within 30 ms)") { b in
            let w = RunWatcher()
            fireGroup()
            Driver.press(.digit2)
            let rec = w.newRecord(timeout: 15)
            Driver.pause(ms: 500)
            let after = Driver.readAll()?.trimmingCharacters(in: .newlines)
            let tapGone = Diag.taps().hasPrefix("no Quick Transform taps")
            let ok = rec?.commandName == "G2" && after == expectedAfterReplace(b) && tapGone
            return (ok, "ran \(rec?.commandName ?? "nothing"); text \"\(after ?? "nil")\"; \(tapGone ? "tap removed" : "TAP STILL INSTALLED")")
        }

        // With ⌘C capture (~400 ms incl. modifier wait), the digit arrives while
        // capture is still running: it must be buffered, not typed into TextEdit.
        run("digit during ⌘C capture is buffered", read: .copy) { b in
            let w = RunWatcher()
            fireGroup()
            Driver.press(.digit2)
            let rec = w.newRecord(timeout: 15)
            Driver.pause(ms: 500)
            let after = Driver.readAll()?.trimmingCharacters(in: .newlines)
            let tapGone = Diag.taps().hasPrefix("no Quick Transform taps")
            let ok = rec?.commandName == "G2" && rec?.captureMethod == .copy && after == expectedAfterReplace(b) && tapGone
            return (ok, "ran \(rec?.commandName ?? "nothing") (capture \(rec?.captureMethod?.rawValue ?? "-")); text \"\(after ?? "nil")\"; \(tapGone ? "tap removed" : "TAP STILL INSTALLED")")
        }

        run("digit with modifiers still held (⌃⌥⇧⌘3)") { b in
            let w = RunWatcher()
            fireGroup()
            Driver.press(.digit3, Driver.hyper)
            let rec = w.newRecord(timeout: 15)
            Driver.pause(ms: 500)
            let after = Driver.readAll()?.trimmingCharacters(in: .newlines)
            let tapGone = Diag.taps().hasPrefix("no Quick Transform taps")
            return (rec?.commandName == "G3" && after == expectedAfterReplace(b) && tapGone,
                    "ran \(rec?.commandName ?? "nothing"); text \"\(after ?? "nil")\"; \(tapGone ? "tap removed" : "TAP STILL INSTALLED")")
        }

        run("arrows and Return") { b in
            let w = RunWatcher()
            fireGroup()
            Driver.pause(ms: 500)
            Driver.press(.down)
            Driver.press(.returnKey)
            let rec = w.newRecord(timeout: 15)
            Driver.pause(ms: 500)
            let after = Driver.readAll()?.trimmingCharacters(in: .newlines)
            let tapGone = Diag.taps().hasPrefix("no Quick Transform taps")
            return (rec?.commandName == "G2" && after == expectedAfterReplace(b) && tapGone,
                    "ran \(rec?.commandName ?? "nothing"); text \"\(after ?? "nil")\"; \(tapGone ? "tap removed" : "TAP STILL INSTALLED")")
        }

        run("Esc cancels, selection intact, tap removed") { b in
            let w = RunWatcher()
            fireGroup()
            Driver.pause(ms: 500)
            Driver.press(.escape)
            let rec = w.newRecord(timeout: 2)
            let taps = Diag.taps()
            let tapGone = taps.hasPrefix("no Quick Transform taps")
            let stillSelected = Driver.copySelection()
            // With the tap gone, typing reaches TextEdit again and replaces the selection.
            Driver.type("x")
            let after = Driver.readAll()?.trimmingCharacters(in: .newlines)
            let expected = String(b.text.dropLast(b.word.count)) + "x"
            let ok = rec == nil && stillSelected == b.word && after == expected && tapGone
            return (ok, [
                rec == nil ? "no run" : "UNEXPECTED run \(rec!.commandName)",
                tapGone ? "event tap removed" : "TAP STILL INSTALLED: \(taps)",
                stillSelected == b.word ? "selection intact" : "selection is \"\(stillSelected ?? "nil")\"",
                after == expected ? "typing works after close" : "after typing: \"\(after ?? "nil")\"",
            ].joined(separator: "; "))
        }
        return results
    }
}
