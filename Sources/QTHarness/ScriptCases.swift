import AppKit
import ApplicationServices
import Foundation
import QuickTransformCore

/// Commands written in JavaScript (design §7.3), run on text in TextEdit.
struct ScriptCases {
    let fixtures: Fixtures
    let textEdit: Target

    enum Start { case wordSelected, caretAtEnd, emptyField }
    enum Approval { case approved, missing, changedAfterwards }

    static func setApprovals(_ approvals: ScriptApprovals) {
        let defaults = UserDefaults(suiteName: "com.diegoux.quicktransform")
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
    static func install(_ commands: [Command], approval: Approval = .approved, approving: (Command) -> Bool = { _ in true }) throws {
        var approvals = ScriptApprovals()
        if approval != .missing {
            for command in commands where approving(command) {
                guard var action = command.action.script else { continue }
                var command = command
                if approval == .changedAfterwards { action.script += "\n// before" }
                command.action = .script(action)
                approvals.approve(command)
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
        /// What was on the clipboard, one dictionary for each item.
        var items: [[String: Data]]

        var unchanged: Bool { text == base.text }
        func replaced(with word: String) -> Bool { text == String(base.text.dropLast(base.word.count)) + word }
    }

    /// Types text, selects its last word, runs the first command, and checks what happened.
    func test(_ name: String, _ commands: [Command], start: Start = .wordSelected, approval: Approval = .approved, approving: (Command) -> Bool = { _ in true }, wait: Double = 15,
              during: () -> Void = {}, _ check: (Outcome) -> (Bool, String)) -> CaseResult {
        var r = CaseResult(target: "TextEdit", test: "script: \(name)", status: .setupFailed, detail: "")
        do { try Self.install(commands, approval: approval, approving: approving) } catch { r.detail = "config: \(error)"; return r }
        if let why = textEdit.prepare(fixtures) { r.detail = why; return r }
        var base: Cases.Baseline
        switch Cases.setUpText() {
        case .failure(let why): r.detail = why; return r
        case .success(let b): base = b
        }
        switch start {
        case .wordSelected: break
        case .caretAtEnd: Driver.cmd(.right)
        case .emptyField:
            Driver.cmd(.a)
            Driver.press(.delete)
            base = Cases.Baseline(text: "", word: "")
        }
        Driver.pause(ms: 200)
        Driver.setClipboard(Cases.sentinel)
        let watcher = RunWatcher()
        Cases.fireSingle()
        during()
        let record = watcher.newRecord(timeout: wait)
        Cases.annotate(&r, record)
        if name == "an SVG" { Driver.screenshot("pill-svg") } // its thumbnail
        Driver.pause(ms: 700)
        let clipboard = Driver.clipboard
        // Before reading the text, which uses the clipboard.
        let items = (Driver.pasteboard.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { type in item.data(forType: type).map { (type.rawValue, $0) } })
        }
        let (ok, detail) = check(Outcome(base: base, record: record,
                                         text: Driver.readAll()?.trimmingCharacters(in: .newlines),
                                         clipboard: clipboard, items: items))
        r.status = ok ? .pass : .fail
        r.detail = detail + (record?.errorMessage.map { " [error: \($0)]" } ?? (record == nil ? " [no run record]" : ""))
        return r
    }

    func all() -> [CaseResult] { engine() + tools() + formats() + ui() }
    func ui() -> [CaseResult] { [review(), writtenInTheEditor()] }

    // MARK: Context and tools

    private static func running(_ command: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-f", command]
        p.standardOutput = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    private static let upperPrompt = Command(name: "Upper", action: .prompt(PromptAction(provider: .appleOnDevice, prompt: "{{selection}}")))

    /// The fake provider answers with the prompt in uppercase.
    func tools() -> [CaseResult] {
        let all = Set(Permission.allCases)
        func text(_ o: Outcome) -> String { "text \"\(o.text ?? "nil")\"" }
        return [
            test("context", [Self.command("""
            export default (i) => [i.app, i.windowTitle.includes("plain"), i.url === "", i.clipboard, i.before.trim(), i.after, i.date.length > 9].join("|")
            """, permissions: [.app, .url, .clipboard, .surroundingText])]) { o in
                let before = String(o.base.text.dropLast(o.base.word.count))
                let expected = "TextEdit|true|true|\(Cases.sentinel)|\(before.trimmingCharacters(in: .whitespaces))||true"
                return (o.replaced(with: expected), text(o))
            },
            test("a model, a command, the network and the shell in one", [
                Self.command("""
                export default async (input, tools) => {
                  const model = await tools.generateText({ provider: "appleOnDevice", prompt: input.selection });
                  const command = await tools.runCommand("Nested", input.selection);
                  const page = await tools.fetch("https://example.org");
                  const shell = await tools.shell("tr a-z A-Z", { stdin: input.selection });
                  console.log("status", page.status);
                  return [model, command, (await page.text()).includes("Example Domain"), shell.stdout].join("-");
                }
                """, permissions: [.models, .commands, .network, .shell], hosts: ["example.org"]),
                Self.command("export default (i, t) => t.runCommand('Upper', i.selection)", permissions: [.commands], name: "Nested", shortcut: nil),
                Self.upperPrompt,
            ]) { o in
                let word = o.base.word.uppercased()
                let used = o.record?.tools ?? []
                return (o.replaced(with: "\(word)-\(word)-true-\(word)") && used == ["generateText", "runCommand", "fetch", "shell"], "\(text(o)), tools \(used)")
            },
            test("each tool says when it is off", [Self.command("""
            export default (i, tools) => ["generateText", "generateImage", "runCommand", "fetch", "shell"]
              .filter((name) => { try { tools[name]("x"); } catch (e) { return e.message.includes("Turn it on in Behavior"); } }).length + " off"
            """)]) { o in (o.replaced(with: "5 off"), text(o)) },
            test("a command that isn't approved inside another", [
                Self.command("export default (i, t) => t.runCommand('Nested', i.selection)", permissions: [.commands]),
                Self.command(Self.upper, name: "Nested", shortcut: nil),
            ], approving: { $0.name == "Script" }) { o in
                // The log leaves the name out: the script chose it.
                let buttons = Driver.pillButtons().map(\.label)
                return (o.unchanged && o.record?.errorMessage?.contains("A command the script runs needs your approval") == true
                    && buttons == ["Review", "Dismiss"], "\(text(o)), pill buttons \(buttons)")
            },
            test("a loop of commands", [
                Self.command("export default (i, t) => t.runCommand('Nested', i.selection)", permissions: [.commands]),
                Self.command("export default (i, t) => t.runCommand('Script', i.selection)", permissions: [.commands], name: "Nested", shortcut: nil),
            ]) { o in (o.unchanged && o.record?.errorMessage?.contains("already running") == true, text(o)) },
            test("a shell command that fails", [Self.command("export default (i, t) => t.shell('echo oops >&2; exit 3')", permissions: all)]) { o in
                (o.unchanged && o.record?.errorMessage?.contains("(exit 3)") == true, text(o))
            },
            test("the timeout ends shell processes", [Self.command("export default (i, t) => t.shell('sleep 301 | cat; true')", permissions: all, timeout: 2)],
                 during: { Driver.wait(2) { Self.running("sleep 301") } }) { o in
                (o.unchanged && o.record?.errorMessage == "Timed out after 2 s" && !Self.running("sleep 301"), Self.running("sleep 301") ? "STILL RUNNING" : "ended")
            },
            test("✕ ends shell processes", [Self.command("export default (i, t) => t.shell('sleep 302 | cat; true')", permissions: all)], during: {
                Driver.wait(5) { Self.running("sleep 302") }
                Self.pressCancel()
            }) { o in
                (o.unchanged && o.record?.cancelled == true && !Self.running("sleep 302"), Self.running("sleep 302") ? "STILL RUNNING" : "ended")
            },
            test("a host that isn't allowed", [Self.command("export default (i, t) => t.fetch('https://example.com')", permissions: all, hosts: ["example.org"])]) { o in
                (o.unchanged && o.record?.errorMessage?.contains("can't reach a host") == true, text(o))
            },
            test("plain http, also to this Mac", [Self.command("export default (i, t) => t.fetch('http://localhost:8080')", permissions: all)]) { o in
                (o.unchanged && o.record?.errorMessage?.contains("only opens https") == true, text(o))
            },
            test("its own error message isn't written to disk", [Self.command("export default (i) => { throw new Error('about ' + i.selection) }")]) { o in
                (o.unchanged && o.record?.errorMessage?.contains("isn't kept") == true, text(o))
            },
        ]
    }

    /// Clicks the ✕ of the pill, when it is there.
    private static func pressCancel() {
        var point: CGPoint?
        Driver.wait(5) {
            point = Driver.pillButtons().first { $0.label == "Cancel Script" }?.point
            return point != nil
        }
        if let point { Driver.click(point) }
    }

    // MARK: Clipboard formats

    static let svg = #"<svg xmlns="http://www.w3.org/2000/svg" width="200" height="100"><rect width="200" height="100" fill="teal"/></svg>"#

    func formats() -> [CaseResult] {
        func copied(_ o: Outcome, _ expected: Set<String>) -> (Bool, String) {
            let types = o.items.first?.keys.sorted() ?? []
            // macOS adds others, such as TIFF for a PNG.
            return (o.unchanged && o.record?.outcome == .copied && expected.isSubset(of: types) && o.items.count == 1, "\(types)")
        }
        var results = [
            test("an SVG", [Self.command("export default () => ({ type: 'image/svg+xml', data: `\(Self.svg)` })")]) { o in
                let (ok, detail) = copied(o, ["public.svg-image", "public.utf8-plain-text"])
                return (ok && o.clipboard == Self.svg, detail)
            },
            test("a generated image", [Self.command("export default (i, t) => t.generateImage({ provider: 'openRouter', model: 'a/b', prompt: i.selection })", permissions: [.models])]) { o in
                let (ok, detail) = copied(o, ["public.png"])
                return (ok && o.clipboard == nil, detail)
            },
            test("an SVG and a PNG together", [Self.command("""
            export default async (i, t) => [{ type: 'image/svg+xml', data: `\(Self.svg)` }, await t.generateImage({ provider: 'openAI', model: 'm', prompt: 'x' })]
            """, permissions: [.models])]) { o in copied(o, ["public.svg-image", "public.png", "public.utf8-plain-text"]) },
            test("an image that can't be read", [Self.command("export default () => ({ type: 'image/png', data: 'no' })")]) { o in
                (o.unchanged && o.clipboard == Cases.sentinel && o.record?.errorMessage?.contains("isn't an image") == true, "clipboard kept: \(o.clipboard == Cases.sentinel)")
            },
        ]
        results.append(mermaid())
        return results
    }

    /// The example in the README, with the real tool. Skipped where it isn't installed.
    func mermaid() -> CaseResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-lc", "which mmdc"]
        p.standardOutput = FileHandle.nullDevice
        try? p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            return CaseResult(target: "TextEdit", test: "script: Mermaid to PNG", status: .skipped, detail: "mmdc is not installed")
        }
        return test("Mermaid to PNG", [Self.command("""
        export default async function (input, tools) {
          const code = `graph TD; A[${input.selection}] --> B[World]`;
          const png = await tools.shell("mmdc --input - --output - --outputFormat png", { stdin: code, output: "bytes" });
          return { type: "image/png", data: png.stdout };
        }
        """, permissions: [.shell], timeout: 60)], wait: 60) { o in
            let png = o.items.first?["public.png"]
            let image = png.flatMap { NSBitmapImageRep(data: $0) }
            try? png?.write(to: outDir.appendingPathComponent("mermaid.png"))
            return (o.unchanged && o.record?.outcome == .copied && (image?.pixelsWide ?? 0) > 50, "\(image?.pixelsWide ?? 0) × \(image?.pixelsHigh ?? 0) pixels")
        }
    }

    /// What apps make of each format (design §10). Not pass or fail: they
    /// choose. The clipboard is written as the app writes it.
    static func paste(_ target: Target, _ fixtures: Fixtures) -> CaseResult {
        var r = CaseResult(target: target.name, test: "what pasting gives", status: .setupFailed, detail: "")
        let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 200, pixelsHigh: 100, bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let png = ResultFormat(type: "image/png", data: picture.representation(using: .png, properties: [:])!)
        let svg = ResultFormat(type: "image/svg+xml", data: Data(Self.svg.utf8))
        let html = ResultFormat(type: "text/html", data: Data("<b>ñandú</b>".utf8))
        let cases = [("SVG", [svg]), ("PNG", [png]), ("SVG and PNG", [svg, png]), ("HTML", [html])]
        var notes: [String] = []
        // Once: TextEdit asks what to do with a text file that got an image, when it is opened again.
        if let why = target.prepare(fixtures) { r.detail = why; return r }
        for (name, formats) in cases {
            Driver.cmd(.a)
            Driver.press(.delete)
            guard let content = try? ClipboardContent(formats) else { r.detail = "no content"; return r }
            let item = NSPasteboardItem()
            for format in content.items { item.setData(format.data, forType: .init(format.type.identifier)) }
            Driver.pasteboard.clearContents()
            Driver.pasteboard.writeObjects([item])
            Driver.cmd(.v)
            Driver.pause(ms: 1500)
            Driver.setClipboard("")
            Driver.screenshot("paste-\(target.bundleID)-\(name)")
            let text = Driver.readAll() ?? ""
            let types = Set(Driver.pasteboard.types?.map(\.rawValue) ?? [])
            let markup = Driver.pasteboard.string(forType: .html) ?? ""
            let hasImage = !types.isDisjoint(with: ["com.apple.flat-rtfd", "public.png", "public.tiff", "com.apple.notes.richtext"]) && !text.contains("<") && name != "HTML" || markup.contains("<img")
            let result = hasImage ? "an image" : text.contains("ñandú") ? (text.contains("<b>") ? "its source" : "formatted text") : text.contains("<svg") ? "its source" : text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "nothing" : "“\(text.prefix(30))”"
            notes.append("\(name): \(result)")
        }
        r.status = .pass
        r.detail = notes.joined(separator: "; ")
        return r
    }

    // MARK: Snippets in every app

    /// Runs a snippet with nothing selected: before the last word, or in an empty field.
    static func insertsSnippet(_ target: Target, _ fixtures: Fixtures, emptyField: Bool) -> CaseResult {
        var r = CaseResult(target: target.name, test: emptyField ? "snippet in an empty field" : "snippet at the caret", status: .setupFailed, detail: "")
        do { try install([snippet]) } catch { r.detail = "config: \(error)"; return r }
        if let why = target.prepare(fixtures) { r.detail = why; return r }
        guard case .success(let base) = Cases.setUpText() else { r.detail = "could not type and select the text"; return r }
        var expected = "[]"
        if emptyField {
            Driver.cmd(.a)
            Driver.press(.delete)
        } else {
            Driver.press(.left) // to the start of the selected word
            expected = base.text.dropLast(base.word.count) + "[]" + base.word
        }
        Driver.pause(ms: 300)
        Driver.setClipboard(Cases.sentinel)
        let watcher = RunWatcher()
        Cases.fireSingle()
        let record = watcher.newRecord(timeout: 15)
        Cases.annotate(&r, record)
        Driver.screenshot("snippet-\(target.name.filter(\.isLetter))")
        Driver.pause(ms: 700)
        let restored = Driver.clipboard == Cases.sentinel
        let text = Driver.readAll()?.trimmingCharacters(in: .newlines)
        r.status = record?.captureMethod == .nothing && record?.outcome == .replaced && text == expected && restored ? .pass : .fail
        r.detail = "text \"\(text ?? "nil")\", expected \"\(expected)\", clipboard \(restored ? "restored" : "NOT RESTORED")"
            + (record?.errorMessage.map { " [error: \($0)]" } ?? "")
        return r
    }

    /// Nowhere to insert it: the snippet goes to the clipboard.
    static func copiesSnippet(_ target: Target, _ fixtures: Fixtures) -> CaseResult {
        var r = CaseResult(target: target.name, test: "snippet without a field", status: .setupFailed, detail: "")
        do { try install([snippet]) } catch { r.detail = "config: \(error)"; return r }
        if let why = target.prepare(fixtures) { r.detail = why; return r }
        Driver.setClipboard(Cases.sentinel)
        let watcher = RunWatcher()
        Cases.fireSingle()
        let record = watcher.newRecord(timeout: 15)
        Cases.annotate(&r, record)
        Driver.pause(ms: 700)
        let clipboard = Driver.clipboard
        r.status = record?.captureMethod == .nothing && record?.outcome == .copiedFallback && clipboard == "[]" ? .pass : .fail
        r.detail = "clipboard \"\(clipboard ?? "nil")\"" + (record?.errorMessage.map { " [error: \($0)]" } ?? "")
        return r
    }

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
        guard Driver.perform(Driver.find(kAXButtonRole, "Allow", in: second)) else { r.detail = "no Allow button"; return r }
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
        guard Driver.wait(5, { Driver.click(point); return Driver.appHasFocus("com.diegoux.quicktransform", on: kAXTextAreaRole) }) else {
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
        if tab == "Models" { return showModels() }
        if tab == "Welcome" {
            if Driver.chooseMenuItem("Show Welcome Window…", holdingOption: true) { Driver.screenshot("welcome") }
            return
        }
        let script = """
        // Draws the selected text as a diagram.
        export default async function (input, tools) {
          const page = await tools.fetch(`https://example.com/${input.windowTitle}`);
          const png = await tools.shell("mmdc --input -", { stdin: input.selection });
          return { type: "image/png", data: png.stdout }; // 1 image
        }
        """
        var command = command(script, permissions: [.url, .network, .shell], hosts: ["example.com"], name: "Diagram")
        command.emptySelection = .useClipboard
        try? install([command], approval: .missing)
        guard Driver.chooseMenuItem("Edit Commands…"), let window = Driver.appWindow("Edit Commands") else { return }
        _ = Driver.openApp("Quick Transform")
        if tab == "Review" {
            Driver.perform(Driver.find(kAXButtonRole, "Review…", in: window) ?? Driver.find(kAXButtonRole, "Review", in: window))
            Driver.wait(5) { Driver.appWindow("Review Script") != nil }
        } else {
            Driver.perform(Driver.find(kAXRadioButtonRole, tab, in: window))
        }
        Driver.screenshot("tab-\(tab)")
    }

    /// Not a test either: the model list, and the Settings pages.
    private static func showModels() {
        try? install([Command(name: "New Command", action: .prompt(PromptAction(provider: .openRouter, prompt: "Rewrite this for {{app}}, in the tone of {{before:5}}:\n\n{{selecton}}\n\n{{selection}}")))])
        guard Driver.chooseMenuItem("Edit Commands…"), let window = Driver.appWindow("Edit Commands") else { return }
        _ = Driver.openApp("Quick Transform")
        Driver.screenshot("models-1-editor")
        _ = Driver.openApp("Quick Transform") // the first screenshot's alert takes the focus, which closes a popover
        Driver.pause(ms: 500)
        Driver.perform(Driver.find(kAXButtonRole, "Browse…", in: window))
        Driver.screenshot("models-2-list")
        Driver.pause(ms: 6000)
        Driver.type("claude")
        Driver.screenshot("models-3-search")
        Driver.press(.escape)
        Driver.screenshot("models-4-cleared")
        Driver.press(.escape)
        Driver.pause(ms: 500)
        guard Driver.chooseMenuItem("Settings…"), let settings = Driver.appWindow("General") else { return }
        for page in ["General", "Providers", "Behavior", "Apps"] {
            Driver.perform(Driver.find(kAXButtonRole, page, in: settings) ?? Driver.find(kAXRadioButtonRole, page, in: settings))
            Driver.screenshot("models-5-\(page)")
        }
        Driver.perform(Driver.find(kAXCheckBoxRole, "Show built-in overrides", in: settings))
        Driver.screenshot("models-6-built-in")
    }

    // MARK: Engine and approval

    static let upper = "export default function (input) {\n  return input.selection.toUpperCase();\n}"
    /// Shows what it was given between brackets.
    static var snippet: Command {
        var command = command("export default ({ selection }) => `[${selection}]`")
        command.emptySelection = .insert
        return command
    }
    static let loop = "export default () => { for (;;) {} }"

    func engine() -> [CaseResult] {
        [
            test("replaces the selection", [Self.command(Self.upper)]) { o in
                (o.record?.outcome == .replaced && o.replaced(with: o.base.word.uppercased()) && o.clipboard == Cases.sentinel,
                 "text \"\(o.text ?? "nil")\", clipboard \(o.clipboard == Cases.sentinel ? "restored" : "NOT RESTORED")")
            },
            test("inserts a snippet at the caret", [Self.snippet], start: .caretAtEnd) { o in
                (o.record?.outcome == .replaced && o.record?.captureMethod == .nothing && o.text == o.base.text + "[]" && o.clipboard == Cases.sentinel,
                 "text \"\(o.text ?? "nil")\", clipboard \(o.clipboard == Cases.sentinel ? "restored" : "NOT RESTORED")")
            },
            test("inserts a snippet in an empty field", [Self.snippet], start: .emptyField) { o in
                (o.record?.captureMethod == .nothing && o.text == "[]" && o.clipboard == Cases.sentinel, "text \"\(o.text ?? "nil")\"")
            },
            test("a snippet command with text selected", [Self.snippet]) { o in
                (o.replaced(with: "[\(o.base.word)]"), "text \"\(o.text ?? "nil")\"")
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
            test("endless loop stops with ✕", [Self.command(Self.loop)], during: { Self.pressCancel() }) { o in
                (o.unchanged && o.record?.cancelled == true && (o.record?.duration ?? 99) < 10, "cancelled \(o.record?.cancelled ?? false)")
            },
            test("runs again after a cancelled one", [Self.command(Self.upper)]) { o in
                (o.replaced(with: o.base.word.uppercased()), "text \"\(o.text ?? "nil")\"")
            },
            test("error with its line", [Self.command("export default (input) => {\n  return input.nope.length;\n}")]) { o in
                (o.unchanged && o.record?.errorMessage?.contains("on line 2.") == true, "text unchanged: \(o.unchanged)")
            },
            test("a permission that is off", [Self.command("export default (input) => input.clipboard")]) { o in
                (o.unchanged && o.record?.errorMessage?.contains("needs “Clipboard”") == true, "text unchanged: \(o.unchanged)")
            },
        ]
    }
}
