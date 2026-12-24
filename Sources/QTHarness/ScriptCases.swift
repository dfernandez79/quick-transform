import AppKit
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

    func all() -> [CaseResult] { engine() }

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
