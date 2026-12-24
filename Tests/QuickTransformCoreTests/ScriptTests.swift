import Foundation
import Testing
@testable import QuickTransformCore

@Suite("Script engine")
struct ScriptEngineTests {
    func run(_ script: String, input: [String: ScriptValue] = ["selection": .string("hello")],
             tools: [String: ScriptEngine.Tool] = [:]) async throws -> ScriptValue {
        try await ScriptEngine(input: input, tools: tools).run(script)
    }

    func failure(_ script: String, tools: [String: ScriptEngine.Tool] = [:]) async -> ScriptError? {
        do { _ = try await run(script, tools: tools); return nil } catch { return error as? ScriptError }
    }

    @Test func callsTheDefaultExport() async throws {
        #expect(try await run(ScriptAction.template) == .string("HELLO"))
        #expect(try await run("export default async ({ selection }) => { await null; return selection + '!' }") == .string("hello!"))
        #expect(try await run("const f = (i) => i.selection.length; export default f") == .number(5))
    }

    @Test func keepsTextIntact() async throws {
        let text = "ñ 👩‍👩‍👧 \u{0} \"quoted\"\r\n日本"
        #expect(try await run("export default (i) => i.selection", input: ["selection": .string(text)]) == .string(text))
        #expect(try await run("export default (i) => i.selection", input: ["selection": .string("")]) == .string(""))
    }

    @Test func convertsValues() async throws {
        let script = "export default () => ({ a: [1, true, null], b: new Uint8Array([0, 255]), c: new Uint8Array([7]).buffer, d: new Uint8Array(0) })"
        #expect(try await run(script) == .object([
            "a": .array([.number(1), .bool(true), .null]), "b": .bytes(Data([0, 255])), "c": .bytes(Data([7])), "d": .bytes(Data()),
        ]))
        // Only the part of the buffer that the view shows.
        #expect(try await run("export default () => new Uint8Array([1, 2, 3, 4]).subarray(1, 3)") == .bytes(Data([2, 3])))
        #expect(await failure("export default () => { const a = {}; a.a = a; return a }")?.message.contains("contains itself") == true)
        #expect(await failure("export default () => ({ f() {} })")?.message == "A script can't pass a function here.")
    }

    @Test func errorsHaveTheLine() async throws {
        #expect(await failure("export default function () {\n  let x = ;\n}")?.line == 2)
        let thrown = await failure("export default function (input) {\n\n  return input.missing.length;\n}")
        #expect(thrown?.line == 3)
        #expect(thrown?.message.hasPrefix("TypeError: ") == true)
        #expect(await failure("export default async () => {\n  throw new Error('Too short');\n}")?.localizedDescription == "Too short (line 2)")
        #expect(await failure("export default () => { throw 'plain' }")?.localizedDescription == "plain")
        #expect(await failure("throw new Error('while loading'); export default 1")?.message == "while loading")
    }

    @Test func needsADefaultFunction() async throws {
        for script in ["", "export const a = 1", "export default 'text'"] {
            #expect(await failure(script)?.message.contains("export default") == true)
        }
    }

    @Test func importsDontWork() async throws {
        #expect(await failure("import fs from 'fs'; export default () => ''") != nil)
        #expect(await failure("export default async () => { await import('os') }") != nil)
    }

    @Test func checkFindsSyntaxErrorsWithoutRunning() async {
        #expect(await ScriptEngine.check("export default () => {\n  return (;\n}")?.line == 2)
        #expect(await ScriptEngine.check("throw new Error('not run'); export default 1") == nil)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [
        "export default () => { for (;;) {} }",
        "for (;;) {} export default 1",
        "export default async () => { for (;;) await null }",
        "export default async () => { try { for (;;) {} } catch { for (;;) {} } }",
        "export default () => /^(a+)+$/.test('a'.repeat(40) + 'b')",
        "export default (i, t) => t.never()",
    ])
    func stopsAtTheTimeout(_ script: String) async {
        let engine = ScriptEngine(input: [:], tools: ["never": { _ in
            try await Task.sleep(for: .seconds(1000))
            return .null
        }])
        let start = ContinuousClock.now
        await #expect(throws: ProviderError.timedOut(seconds: 0)) {
            try await withTimeout(.milliseconds(300)) { try await engine.run(script) }
        }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func limitsMemoryAndRecursion() async {
        #expect(await failure("export default () => { const a = []; for (;;) a.push('x'.repeat(1 << 20) + a.length) }")?.message == "The script used too much memory.")
        #expect(await failure("const f = () => f() + 1; export default f") != nil)
    }

    @Test func neverSettlingIsAnError() async {
        #expect(await failure("export default () => new Promise(() => {})")?.message == "The script waits for something that never happens.")
    }

    @Test func toolsAreAsync() async throws {
        let echo: ScriptEngine.Tool = { args in
            guard case .number(let ms)? = args.first else { throw ScriptError("Needs a number.") }
            try await Task.sleep(for: .milliseconds(Int(ms)))
            return .string("\(Int(ms))")
        }
        let script = "export default async (i, { echo }) => (await Promise.all([echo(30), echo(1), echo(10)])).join()"
        #expect(try await run(script, tools: ["echo": echo]) == .string("30,1,10"))
        #expect(await failure("export default (i, t) => t.echo('x')", tools: ["echo": echo])?.message == "Needs a number.")
        #expect(try await run("export default async (i, t) => { try { await t.echo() } catch (e) { return e.message } }", tools: ["echo": echo]) == .string("Needs a number."))
    }

    @Test func unfinishedToolsAreCancelled() async throws {
        let cancelled = AsyncStream<Bool>.makeStream()
        let slow: ScriptEngine.Tool = { _ in
            do { try await Task.sleep(for: .seconds(100)) } catch { cancelled.continuation.yield(true); throw error }
            return .null
        }
        #expect(try await run("export default (i, t) => { t.slow(); return 'done' }", tools: ["slow": slow]) == .string("done"))
        var results = cancelled.stream.makeAsyncIterator()
        #expect(await results.next() == true)
    }

    @Test func whatIsOffThrowsWhenUsed() async throws {
        let engine = ScriptEngine(input: ["selection": .string("s")], offInputs: ["url": "url is off"], offTools: ["shell": "shell is off"])
        #expect(try await engine.run("export default (i) => ({ ...i }).selection") == .string("s"))
        for (script, message) in [("export default ({ url }) => url", "url is off"), ("export default (i, t) => t.shell('ls')", "shell is off")] {
            await #expect { try await engine.run(script) } throws: { ($0 as? ScriptError)?.message == message }
        }
    }

    @Test func consoleLogsLines() async throws {
        let lines = Lines()
        let engine = ScriptEngine(input: [:], log: { lines.add($0) })
        _ = try await engine.run("export default () => { console.log('a', 1, { b: [2] }, undefined); console.error(new Error('x')); return '' }")
        #expect(lines.all == [#"a 1 {"b":[2]} undefined"#, "Error: x"])
    }

    @Test func runsManyAtOnce() async throws {
        try await withThrowingTaskGroup(of: ScriptValue.self) { group in
            for i in 0..<20 {
                group.addTask { try await run("export default async (i) => { await null; return i.selection + 1 }", input: ["selection": .number(Double(i))]) }
            }
            var sum = 0.0
            for try await case .number(let n) in group { sum += n }
            #expect(sum == 210)
        }
    }

    final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) { lock.withLock { lines.append(line) } }
        var all: [String] { lock.withLock { lines } }
    }
}

@Suite("Script results")
struct RunResultTests {
    func object(_ type: String, _ data: ScriptValue) -> ScriptValue { .object(["type": .string(type), "data": data]) }

    @Test func acceptsTextAndFormats() throws {
        #expect(try RunResult(script: .string("hi")) == .text("hi"))
        #expect(try RunResult(script: object("text/plain", .string("hi"))) == .text("hi"))
        #expect(try RunResult(script: object("IMAGE/PNG", .bytes(Data([1])))) == .formats([.init(type: "image/png", data: Data([1]))]))
        #expect(try RunResult(script: object("text/html; charset=utf-8", .string("<b>"))) == .formats([.init(type: "text/html", data: Data("<b>".utf8))]))
        let list = RunResult.formats([.init(type: "image/svg+xml", data: Data("<svg/>".utf8)), .init(type: "image/png", data: Data([1]))])
        #expect(try RunResult(script: .array([object("image/svg+xml", .string("<svg/>")), object("image/png", .bytes(Data([1])))])) == list)
        // What runCommand gives can be returned as it is.
        #expect(try RunResult(script: list.scriptValue) == list)
    }

    @Test func rejectsTheRest() {
        for value in [.undefined, .null, .number(1), .bytes(Data()), .array([]), .array([.string("a")]), .object([:]),
                      object("image/nonsense", .string("")), object("image/png", .number(1)),
                      .array([object("image/png", .string("a")), object("image/png", .string("b"))])] as [ScriptValue] {
            #expect(throws: ScriptError.self) { try RunResult(script: value) }
        }
    }
}

@Suite("Script commands in config.json")
struct ScriptActionTests {
    @Test func savesLinesAndReadsBoth() throws {
        let action = ScriptAction(script: "a\n\n  b\n", permissions: [.shell, .url, .network], hosts: ["example.com"])
        let data = try ConfigCodec.standard.encode(Config(commands: [Command(name: "s", action: .script(action))]))
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let saved = try #require((json["commands"] as? [[String: Any]])?.first?["action"] as? [String: Any])
        #expect(saved["type"] as? String == "script")
        #expect(saved["script"] as? [String] == ["a", "", "  b", ""])
        #expect(saved["permissions"] as? [String] == ["url", "network", "shell"])
        #expect(try ConfigCodec.standard.decode(data).commands.first?.action == .script(action))

        let text = #"{ "commands": [ { "name": "s", "action": { "type": "script", "script": "a\nb" } } ] }"#
        #expect(try ConfigCodec.standard.decode(Data(text.utf8)).commands.first?.action == .script(ScriptAction(script: "a\nb")))
    }

    @Test func everyPermissionGivesSomething() {
        for permission in Permission.allCases { #expect(permission.inputNames.isEmpty != permission.toolNames.isEmpty) }
    }
}

@Suite("Script approval")
struct ScriptApprovalTests {
    let script = ScriptAction(script: "one", permissions: [.url])

    func command(_ action: ScriptAction, id: UUID = UUID()) -> Command { Command(id: id, name: "c", action: .script(action)) }

    @Test func coversTheExactScript() {
        var approvals = ScriptApprovals()
        #expect(!approvals.isApproved(script))
        approvals.approve(script, for: UUID())
        #expect(approvals.isApproved(script))
        #expect(!approvals.isApproved(ScriptAction(script: "two", permissions: [.url])))
        #expect(!approvals.isApproved(ScriptAction(script: "one", permissions: [.url, .shell])))
        #expect(!approvals.isApproved(ScriptAction(script: "one", permissions: [.url], hosts: ["a.com"])))
    }

    @Test func saysWhatIsNew() {
        var approvals = ScriptApprovals()
        let id = UUID()
        #expect(approvals.newPermissions(script, for: id) == nil)
        approvals.approve(ScriptAction(script: "one", permissions: [.url, .network], hosts: ["a.com"]), for: id)
        #expect(approvals.newPermissions(ScriptAction(script: "two", permissions: [.url, .shell]), for: id) == [.shell])
        #expect(approvals.newPermissions(ScriptAction(script: "two", permissions: [.network]), for: id) == [.network])
        #expect(approvals.newPermissions(ScriptAction(script: "two", permissions: [.network], hosts: ["a.com"]), for: id) == [])
    }

    @Test func editingKeepsAnApproval() {
        let old = command(script)
        let new = command(ScriptAction(script: "one!", permissions: [.shell]), id: old.id)
        var approvals = ScriptApprovals()
        approvals.approve(script, for: old.id)
        approvals.commandsEdited(from: [old], to: [new])
        #expect(approvals.isApproved(new.action.script!))
    }

    @Test func editingNeverApprovesAWaitingScript() {
        let old = command(script)
        let new = command(ScriptAction(script: "one!", permissions: [.url]), id: old.id)
        var approvals = ScriptApprovals()
        approvals.commandsEdited(from: [old], to: [new])
        #expect(!approvals.isApproved(new.action.script!))
    }

    @Test func newScriptsAreApprovedAndCopiesKeepTheirState() {
        let prompt = Command(name: "p", action: .prompt(PromptAction(provider: .appleOnDevice)))
        var asScript = prompt
        asScript.action = .script(ScriptAction())
        var approvals = ScriptApprovals()
        approvals.commandsEdited(from: [prompt], to: [asScript])
        #expect(approvals.isApproved(ScriptAction()))

        let copy = command(ScriptAction())
        approvals.commandsEdited(from: [asScript], to: [asScript, copy])
        #expect(approvals.byCommand[copy.id.uuidString] != nil)
        let waiting = command(script)
        approvals.commandsEdited(from: [waiting], to: [waiting, command(script)])
        #expect(!approvals.isApproved(script))
    }
}

@Suite("Script syntax")
struct ScriptSyntaxTests {
    func tokens(_ script: String) -> [String] {
        ScriptSyntax.tokens(script).map { "\($0.kind):\((script as NSString).substring(with: $0.range))" }
    }

    @Test func findsTokens() {
        #expect(tokens("const a = 'x\\'y' // no 'string'") == ["keyword:const", "string:'x\\'y'", "comment:// no 'string'"])
        #expect(tokens("a / 2 / b") == ["number:2"])
        #expect(tokens("return /[/]'/g.test(a)") == ["keyword:return", "regex:/[/]'/g"])
        #expect(tokens("`a ${ b + '}' } c`") == ["string:`a ${", "string:'}'", "string:} c`"])
        #expect(tokens("a.default") == [])
        #expect(tokens("'ñ👩‍👧' 1") == ["string:'ñ👩‍👧'", "number:1"])
    }

    @Test(arguments: ["'open", "`open ${", "`${`${", "/*", "/", "\"\\", "`\\", "/a\\", "}}}", "${"])
    func survivesUnfinishedCode(_ script: String) {
        for token in ScriptSyntax.tokens(script) {
            #expect(token.range.location >= 0 && NSMaxRange(token.range) <= script.utf16.count)
        }
        _ = ScriptSyntax.usedNames(script)
    }

    @Test(arguments: [
        ("export default (input, tools) => tools.shell(input.url)", [.shell, .url]),
        ("export default async function ({ selection, clipboard: c = '' }, { fetch }) {}", [.clipboard, .network]),
        ("export default function (i, t) { return t?.runCommand('x', i.before) }", [.commands, .surroundingText]),
        ("export default function (input, tools) { const { generateText } = tools; }", [.models]),
        ("export default (input) => input.selection + 'input.url' // tools.shell", []),
        ("export default async input => `${input.app} tools.fetch`", [.app]),
        ("export default (input) => ({ shell: 1, url: new Map().url })", []),
    ] as [(String, Set<Permission>)])
    func findsWhatAScriptUses(_ script: String, _ expected: Set<Permission>) {
        #expect(ScriptSyntax.usedPermissions(script) == expected)
    }

    @Test func warnsAboutWhatIsOff() {
        let action = ScriptAction(script: "export default (input, tools) => tools.fetch(input.url)", permissions: [.network],
                                  hosts: ["ok.com", "https://no.com"])
        #expect(CommandValidator.validate(Command(name: "c", action: .script(action)), hasOpenRouterKey: false)
            == [.permissionOff(.url), .invalidHost("https://no.com")])
        #expect(CommandValidator.validate(Command(name: "c", action: .script(ScriptAction())), hasOpenRouterKey: false).isEmpty)
    }

    @Test func hosts() {
        #expect(ScriptHosts.parse("API.github.com, example.com\nexample.com") == ["api.github.com", "example.com"])
        for bad in ["", "a b", "https://a.com", "a.com/x", "a.com:80", "*.a.com", ".com", "a..b"] { #expect(!ScriptHosts.isValid(bad)) }
        #expect(ScriptHosts.isValid("a-b.example.com"))
        #expect(ScriptHosts.allows("Example.com", in: ["example.com"]))
        #expect(ScriptHosts.allows("any.com", in: []))
        #expect(!ScriptHosts.allows("evil-example.com", in: ["example.com"]))
        #expect(!ScriptHosts.allows("a.example.com", in: ["example.com"]))
    }

    @Test func hiddenCharacters() {
        #expect(ScriptSyntax.hasHiddenCharacters("a \u{202E} b"))
        #expect(!ScriptSyntax.hasHiddenCharacters("const s = 'ñ 日本'"))
    }
}
