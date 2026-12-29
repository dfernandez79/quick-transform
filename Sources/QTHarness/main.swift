import AppKit
import ApplicationServices
import Foundation
import QuickTransformCore

// Quick Transform test harness.
//
//   QTHarness probe --out <dir>     checks the environment (VM, permissions, hotkey)
//   QTHarness run   --out <dir>     runs the tests and writes results.json / results.md
//
// It overwrites Quick Transform's config.json and posts real keystrokes, so it
// refuses to run outside a VM unless --allow-host is given.

let args = CommandLine.arguments.dropFirst()
let command = args.first ?? "help"
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), args.index(after: i) < args.endIndex else { return nil }
    return args[args.index(after: i)]
}
let outDir = URL(fileURLWithPath: option("--out") ?? FileManager.default.temporaryDirectory.appendingPathComponent("qt-results").path)
/// What `--only` takes besides target names. "paste-rich" is "paste" with only TextEdit.
let groups: Set = ["chooser", "cancel", "scripts", "scripts-ui", "scripts-tools", "scripts-formats",
                   "openai", "paste", "paste-rich", "snippets", "own-window", "not-allowed"]
/// Comma-separated target names and groups.
let only = option("--only").map { Set($0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }) }

func log(_ s: String) {
    print(s)
    fflush(stdout)
    try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    let url = outDir.appendingPathComponent("harness.log")
    let line = Data((s + "\n").utf8)
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line); try? h.close() }
    else { try? line.write(to: url) }
}

var inVM: Bool {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    return sysctlbyname("kern.hv_vmm_present", &value, &size, nil, 0) == 0 && value == 1
}

guard ["probe", "run"].contains(command) else {
    print("usage: QTHarness probe|run --out <dir> [--only <target name>] [--allow-host]")
    exit(2)
}
guard inVM || args.contains("--allow-host") else {
    log("Refusing to run: this is not a VM (kern.hv_vmm_present != 1). The harness overwrites config.json and posts keystrokes. Pass --allow-host to override.")
    exit(3)
}

// Preflight: one clear message instead of a page of failures.
let trusted = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
let appRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.diegoux.quicktransform").isEmpty
let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
log("macOS \(osVersion) · VM: \(inVM) · harness Accessibility: \(trusted) · Quick Transform running: \(appRunning)")
guard trusted else { log("PREFLIGHT FAILED: grant Accessibility to QTHarness in System Settings → Privacy & Security."); exit(4) }
guard appRunning else { log("PREFLIGHT FAILED: launch Quick Transform with --fake-provider first."); exit(5) }

let fixtures: Fixtures
do { fixtures = try Fixtures() } catch { log("PREFLIGHT FAILED: fixtures: \(error)"); exit(6) }
let targets = Targets.all()
let textEdit = targets.first { $0.name == "TextEdit" }!

// A mistyped name would run nothing, which looks like success.
if let only {
    let unknown = only.subtracting(groups).subtracting(targets.map(\.name))
    guard unknown.isEmpty, !only.isEmpty else {
        log("PREFLIGHT FAILED: --only got a name that is missing or unknown (\(unknown.sorted().joined(separator: ", "))). It takes: \((targets.map(\.name) + groups.sorted()).joined(separator: ", ")).")
        exit(2)
    }
}

if command == "probe" {
    // One replace in TextEdit proves the whole chain: input reaches the GUI
    // session, the Carbon hotkey fires, and the app can capture and paste.
    let r = Cases.replace(textEdit, fixtures: fixtures, read: .auto, write: .paste, label: "probe")
    log("PROBE \(r.status.rawValue): \(r.detail) [capture=\(r.captureMethod ?? "-") output=\(r.outputMethod ?? "-")]")
    if r.status != .pass, r.detail.hasPrefix("no run record") {
        log("Hint: the hotkey did not start a run. Check that Quick Transform has Accessibility, and that synthetic keys reach the GUI session.")
    }
    Driver.quit("com.apple.TextEdit")
    exit(r.status == .pass ? 0 : 1)
}

if let tab = option("--show-tab") {
    if tab == "OpenAI" { await OpenAICases.show() } else { ScriptCases.show(tab: tab) }
    exit(0)
}

var results: [CaseResult] = []
@MainActor func record(_ r: CaseResult) {
    results.append(r)
    log("\(r.status.rawValue.padding(toLength: 12, withPad: " ", startingAt: 0)) \(r.target) · \(r.test): \(r.detail) [capture=\(r.captureMethod ?? "-") output=\(r.outputMethod ?? "-") outcome=\(r.outcome ?? "-")]")
}

for t in targets where only == nil || only!.contains(t.name) {
    guard t.installed else {
        record(CaseResult(target: t.name, test: "all", status: .skipped, detail: "\(t.bundleID) is not installed"))
        continue
    }
    // Warm-up: the first launch of an app (VS Code especially) is slow, and
    // its AX tree may not be ready. Open it once, untimed, before measuring.
    _ = t.prepare(fixtures)
    Driver.pause(ms: 3000)
    switch t.kind {
    case .editable:
        record(Cases.replace(t, fixtures: fixtures, read: .auto, write: .paste, label: "default (AX→⌘C read, paste)"))
        record(Cases.replace(t, fixtures: fixtures, read: .copy, write: .paste, label: "⌘C read, paste"))
        record(Cases.replace(t, fixtures: fixtures, read: .auto, write: .axWrite, label: "AX write"))
        record(Cases.noSelection(t, fixtures: fixtures))
    case .readOnly:
        record(Cases.readOnly(t, fixtures: fixtures))
    }
    Driver.quit(t.bundleID)
}
if only == nil || only!.contains("chooser") {
    _ = textEdit.prepare(fixtures) // warm-up, as above
    Driver.pause(ms: 3000)
    for r in Cases.chooser(fixtures: fixtures, textEdit: textEdit) { record(r) }
    Driver.quit("com.apple.TextEdit")
}

if only == nil || only!.contains("cancel") {
    _ = textEdit.prepare(fixtures) // warm-up, as above
    Driver.pause(ms: 3000)
    record(Cases.menuOrder())
    record(Cases.debugMenu())
    record(Cases.dockIcon())
    record(Cases.about())
    record(Cases.cancelWhilePasting(fixtures: fixtures, textEdit: textEdit))
    record(Cases.errorButtonLabels(fixtures: fixtures, textEdit: textEdit))
    record(Cases.modelErrorIsPrivate(fixtures: fixtures, textEdit: textEdit))
    Driver.quit("com.apple.TextEdit")
}

if only == nil || !only!.isDisjoint(with: ["scripts", "scripts-ui", "scripts-tools", "scripts-formats"]) {
    _ = textEdit.prepare(fixtures) // warm-up, as above
    Driver.pause(ms: 3000)
    let cases = ScriptCases(fixtures: fixtures, textEdit: textEdit)
    let part = only.flatMap { $0.contains("scripts-ui") ? cases.ui() : $0.contains("scripts-tools") ? cases.tools() : $0.contains("scripts-formats") ? cases.formats() : nil } ?? cases.all()
    for r in part { record(r) }
    Driver.quit("com.apple.TextEdit")
}

if only == nil || only!.contains("openai") {
    _ = textEdit.prepare(fixtures) // warm-up, as above
    Driver.pause(ms: 3000)
    for r in await OpenAICases(scripts: ScriptCases(fixtures: fixtures, textEdit: textEdit)).all() { record(r) }
    Driver.quit("com.apple.TextEdit")
}

let rich = Target(name: "TextEdit (rich text)", bundleID: "com.apple.TextEdit", kind: .editable) { f in
    guard Driver.open(f.richFile, app: "TextEdit"), Driver.wait(10, { Driver.focusedRole() == "AXTextArea" }) else { return "could not open TextEdit" }
    return nil
}
if only == nil || only!.contains("paste") || only!.contains("paste-rich") {
    let names: Set = ["Notes", "Safari contenteditable", "Chrome contenteditable", "VS Code"]
    for t in [rich] + targets.filter({ names.contains($0.name) }) where t.installed && (only?.contains("paste-rich") != true || t.name == rich.name) {
        _ = t.prepare(fixtures) // warm-up, as above
        Driver.pause(ms: 3000)
        record(ScriptCases.paste(t, fixtures))
        Driver.quit(t.bundleID)
    }
}

if only == nil || only!.contains("snippets") {
    // Preview and Terminal start with nothing selected. The Safari page doesn't.
    for t in targets + [rich] where t.installed && t.name != "Safari page text" {
        _ = t.prepare(fixtures) // warm-up, as above
        Driver.pause(ms: 3000)
        if t.kind == .editable {
            for empty in [false, true] { record(ScriptCases.insertsSnippet(t, fixtures, emptyField: empty)) }
        } else {
            record(ScriptCases.copiesSnippet(t, fixtures))
        }
        Driver.quit(t.bundleID)
    }
}

if only == nil || only!.contains("own-window") {
    record(Cases.practiceText(read: .auto))
    record(Cases.practiceText(read: .copy))
}

// Only when asked for: the usual VM allows every app.
if only?.contains("not-allowed") == true {
    let preview = targets.first { $0.name == "Preview (PDF)" }!
    _ = preview.prepare(fixtures) // warm-up, as above
    Driver.pause(ms: 3000)
    record(Cases.notAllowed(preview, name: "Preview", fixtures: fixtures))
    Driver.quit(preview.bundleID)
}

// Leave the guest with the default starter config.
try? ConfigFile.default.save(.starter)

let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
try? encoder.encode(results).write(to: outDir.appendingPathComponent("results.json"))
var md = "| Target | Test | Status | Capture | Output | Detail |\n|---|---|---|---|---|---|\n"
for r in results {
    md += "| \(r.target) | \(r.test) | \(r.status.rawValue) | \(r.captureMethod ?? "") | \(r.outputMethod ?? "") | \(r.detail.replacingOccurrences(of: "|", with: "\\|")) |\n"
}
try? md.write(to: outDir.appendingPathComponent("results.md"), atomically: true, encoding: .utf8)
let failed = results.filter { $0.status == .fail }.count
log("Done: \(results.filter { $0.status == .pass }.count) passed, \(failed) failed, \(results.filter { $0.status == .setupFailed }.count) setup failed, \(results.filter { $0.status == .skipped }.count) skipped.")
exit(failed == 0 ? 0 : 1)
