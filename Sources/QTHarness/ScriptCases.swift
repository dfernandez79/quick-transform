import AppKit
import ApplicationServices
import Foundation
import QuickTransformCore

/// Commands written in JavaScript (design §7.3), run on text in TextEdit.
struct ScriptCases {
    let fixtures: Fixtures
    let textEdit: Target

    enum Approval { case approved, missing, changedAfterwards }

    static func setApprovals(_ approvals: ScriptApprovals) {
        let defaults = UserDefaults(suiteName: "app.quicktransform")
        defaults?.set(try? JSONEncoder().encode(approvals), forKey: ScriptApprovals.defaultsKey)
        defaults?.synchronize()
    }

    static func command(_ script: String, permissions: Set<Permission> = [], hosts: [String] = [],
                        name: String = "Script", shortcut: KeyCombo? = HarnessConfig.single, timeout: Double = 20) -> Command {
        Command(name: name, shortcut: shortcut,
                action: .script(ScriptAction(script: script, permissions: permissions, hosts: hosts)),
                output: .replace, timeout: .milliseconds(Int(timeout * 1000)))
    }

    /// Installs the commands. The first one is on the shortcut.
    static func install(_ commands: [Command], approval: Approval = .approved) throws {
        var approvals = ScriptApprovals()
        if approval != .missing {
            for command in commands {
                guard var action = command.action.script else { continue }
                if approval == .changedAfterwards { action.script += "\n// before" }
                approvals.approve(action, for: command.id)
            }
        }
        setApprovals(approvals)
        try ConfigFile.default.save(Config(commands: commands))
        Driver.pause(ms: 1000) // as in HarnessConfig.install
    }

    struct Outcome {
        var base: Cases.Baseline
        var record: RunRecord?
        /// The whole text afterwards.
        var text: String?
        var clipboard: String?
        var changeCount: Int

        var unchanged: Bool { text == base.text }
        func replaced(with word: String) -> Bool { text == String(base.text.dropLast(base.word.count)) + word }
    }

    /// Types text, selects its last word, runs the first command, and checks what happened.
    func test(_ name: String, _ commands: [Command], approval: Approval = .approved, wait: Double = 15,
              during: () -> Void = {}, _ check: (Outcome) -> (Bool, String)) -> CaseResult {
        var r = CaseResult(target: "TextEdit", test: "script: \(name)", status: .setupFailed, detail: "")
        do { try Self.install(commands, approval: approval) } catch { r.detail = "config: \(error)"; return r }
        if let why = textEdit.prepare(fixtures) { r.detail = why; return r }
        let base: Cases.Baseline
        switch Cases.setUpText() {
        case .failure(let why): r.detail = why; return r
        case .success(let b): base = b
        }
        Driver.setClipboard(Cases.sentinel)
        let watcher = RunWatcher()
        Cases.fireSingle()
        during()
        let record = watcher.newRecord(timeout: wait)
        Cases.annotate(&r, record)
        Driver.pause(ms: 700)
        let clipboard = Driver.clipboard, count = Driver.pasteboard.changeCount
        let (ok, detail) = check(Outcome(base: base, record: record,
                                         text: Driver.readAll()?.trimmingCharacters(in: .newlines),
                                         clipboard: clipboard, changeCount: count))
        r.status = ok ? .pass : .fail
        r.detail = detail + (record?.errorMessage.map { " [error: \($0)]" } ?? (record == nil ? " [no run record]" : ""))
        return r
    }

    func all() -> [CaseResult] { engine() + ui() }
    func ui() -> [CaseResult] { [review(), writtenInTheEditor()] }

    // MARK: Editor and approval

    /// Runs the first command, and says if the word is now in uppercase, with `suffix`.
    private func runAgain(adding suffix: String = "") -> (record: RunRecord?, replaced: Bool)? {
        if textEdit.prepare(fixtures) != nil { return nil }
        guard case .success(let base) = Cases.setUpText() else { return nil }
        let watcher = RunWatcher()
        Cases.fireSingle()
        let record = watcher.newRecord(timeout: 10)
        Driver.pause(ms: 700)
        let text = Driver.readAll()?.trimmingCharacters(in: .newlines)
        return (record, text == Cases.expectedAfterReplace(base) + suffix)
    }

    /// From the pill of a script that isn't approved, to the review, to a run.
    func review() -> CaseResult {
        var r = CaseResult(target: "TextEdit", test: "script: review from the pill, then allow", status: .setupFailed, detail: "")
        do { try Self.install([Self.command(Self.upper, permissions: [.shell])], approval: .missing) } catch { r.detail = "config: \(error)"; return r }
        func openReview() -> AXUIElement? {
            guard runAgain()?.record?.errorMessage?.contains("approval") == true else { r.detail = "the script wasn't stopped"; return nil }
            Driver.pause(ms: 800) // the pill grows
            let buttons = Driver.pillButtons()
            guard buttons.map(\.label) == ["Review", "Dismiss"] else { r.detail = "pill buttons: \(buttons.map(\.label))"; return nil }
            Driver.click(buttons[0].point)
            guard let window = Driver.appWindow("Review Script") else { r.detail = "no review window"; return nil }
            return window
        }
        r.status = .fail
        guard let first = openReview() else { return r }
        guard Driver.perform(Driver.find(kAXButtonRole, "Don't Allow", in: first)) else { r.detail = "no Don't Allow button"; return r }
        guard let second = openReview() else { r.detail = "after Don't Allow: " + r.detail; return r }
        guard Driver.perform(Driver.find(kAXButtonRole, "Allow on This Mac", in: second)) else { r.detail = "no Allow button"; return r }
        Driver.pause(ms: 500)
        let last = runAgain()
        Cases.annotate(&r, last?.record)
        r.status = last?.replaced == true ? .pass : .fail
        r.detail = "Don't Allow keeps it stopped; after Allow it \(last?.replaced == true ? "runs" : "DOESN'T RUN: \(last?.record?.errorMessage ?? "no record")")"
        return r
    }

    /// A prompt becomes a script in Edit Commands, and runs with no approval.
    func writtenInTheEditor() -> CaseResult {
        var r = CaseResult(target: "TextEdit", test: "script: written in Edit Commands", status: .setupFailed, detail: "")
        Self.setApprovals(ScriptApprovals())
        let command = HarnessConfig.command("Edited", HarnessConfig.single, order: 0)
        do { try ConfigFile.default.save(Config(commands: [command])) } catch { r.detail = "config: \(error)"; return r }
        Driver.pause(ms: 1000)
        r.status = .fail
        guard Driver.chooseMenuItem("Edit Commands…"), let window = Driver.appWindow("Edit Commands") else { r.detail = "Edit Commands didn't open"; return r }
        guard let menu = Driver.find(kAXPopUpButtonRole, "Transform with", in: window) else { r.detail = "no Transform with menu"; return r }
        AXUIElementSetMessagingTimeout(menu, 0.5)
        Driver.perform(menu)
        guard let item = Driver.find(kAXMenuItemRole, "JavaScript", in: menu) else { r.detail = "no JavaScript item"; return r }
        Driver.perform(item)
        guard let editor = Driver.find(kAXTextAreaRole, "Script", in: window), let point = Driver.center(editor) else { r.detail = "no script editor"; return r }
        // macOS brings an app to the front after a person's click in its menu, but not
        // after an AX press. Opening it again does.
        _ = Driver.openApp("Quick Transform")
        Driver.pause(ms: 500)
        // A click in a window that isn't active yet may only activate it.
        guard Driver.wait(5, { Driver.click(point); return Driver.appHasFocus("app.quicktransform", on: kAXTextAreaRole) }) else {
            r.detail = "the editor has no focus (front: \(Driver.frontmostBundleID ?? "nil"))"
            return r
        }
        Driver.cmd(.a)
        // Not what the template does, so the template can't pass for it.
        let typed = "export default ({ selection }) => selection.toUpperCase() + '!'"
        Driver.type(typed)
        Driver.pause(ms: 1000) // it saves after 300 ms
        Driver.screenshot("editor-2")
        let saved = (try? ConfigFile.default.loadOrSeed())?.commands.first?.action.script?.script ?? "not a script"
        Driver.cmd(.w)
        let run = runAgain(adding: "!")
        Cases.annotate(&r, run?.record)
        r.status = run?.replaced == true && saved == typed ? .pass : .fail
        r.detail = "\(saved == typed ? "saved" : "SAVED \"\(saved)\""); \(run?.replaced == true ? "ran" : "DIDN'T RUN: \(run?.record?.errorMessage ?? "no record")")"
        return r
    }

    /// Not a test: opens Edit Commands on a script that waits for approval, for a
    /// screenshot. One per VM, because taking it makes macOS ask for permission.
    static func show(tab: String) {
        let script = """
        // Draws the selected text as a diagram.
        export default async function (input, tools) {
          const page = await tools.fetch(`https://example.com/${input.windowTitle}`);
          const png = await tools.shell("mmdc --input -", { stdin: input.selection });
          return { type: "image/png", data: png.stdout }; // 1 image
        }
        """
        try? install([command(script, permissions: [.url, .network, .shell], hosts: ["example.com"], name: "Diagram")], approval: .missing)
        guard Driver.chooseMenuItem("Edit Commands…"), let window = Driver.appWindow("Edit Commands") else { return }
        _ = Driver.openApp("Quick Transform")
        Driver.perform(Driver.find(kAXRadioButtonRole, tab, in: window))
        Driver.screenshot("tab-\(tab)")
    }

    // MARK: Engine and approval

    static let upper = "export default function (input) {\n  return input.selection.toUpperCase();\n}"
    static let loop = "export default () => { for (;;) {} }"

    func engine() -> [CaseResult] {
        [
            test("replaces the selection", [Self.command(Self.upper)]) { o in
                (o.record?.outcome == .replaced && o.replaced(with: o.base.word.uppercased()) && o.clipboard == Cases.sentinel,
                 "text \"\(o.text ?? "nil")\", clipboard \(o.clipboard == Cases.sentinel ? "restored" : "NOT RESTORED")")
            },
            test("not approved", [Self.command(Self.upper)], approval: .missing) { o in
                (o.unchanged && o.record?.errorMessage?.contains("needs your approval") == true, o.unchanged ? "nothing ran" : "TEXT CHANGED")
            },
            test("changed after it was approved", [Self.command(Self.upper)], approval: .changedAfterwards) { o in
                (o.unchanged && o.record?.errorMessage?.contains("needs your approval") == true, o.unchanged ? "nothing ran" : "TEXT CHANGED")
            },
            test("endless loop stops at the timeout", [Self.command(Self.loop, timeout: 2)]) { o in
                (o.unchanged && o.record?.errorMessage == "Timed out after 2 s", "after \(o.record?.duration.map { String(format: "%.1f s", $0) } ?? "?")")
            },
            test("endless loop stops with ✕", [Self.command(Self.loop)], during: {
                var point: CGPoint?
                Driver.wait(5) {
                    point = Driver.pillButtons().first { $0.label == "Cancel Script" }?.point
                    return point != nil
                }
                if let point { Driver.click(point) }
            }) { o in
                (o.unchanged && o.record?.cancelled == true && (o.record?.duration ?? 99) < 10, "cancelled \(o.record?.cancelled ?? false)")
            },
            test("runs again after a cancelled one", [Self.command(Self.upper)]) { o in
                (o.replaced(with: o.base.word.uppercased()), "text \"\(o.text ?? "nil")\"")
            },
            test("error with its line", [Self.command("export default (input) => {\n  return input.nope.length;\n}")]) { o in
                (o.unchanged && o.record?.errorMessage?.hasSuffix("(line 2)") == true, "text unchanged: \(o.unchanged)")
            },
            test("a permission that is off", [Self.command("export default (input) => input.clipboard")]) { o in
                (o.unchanged && o.record?.errorMessage?.contains("needs “Clipboard”") == true, "text unchanged: \(o.unchanged)")
            },
        ]
    }
}
