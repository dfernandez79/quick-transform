import Darwin
import Foundation
import Testing
@testable import QuickTransformCore

/// They run /bin/zsh, not the user's shell, so its settings don't matter.
@Suite("tools.shell")
struct ScriptShellTests {
    func run(_ command: String, stdin: Data = Data()) async throws -> ScriptShell.Output {
        try await ScriptShell.run(command, stdin: stdin, shell: "/bin/zsh")
    }

    func isAlive(_ pid: pid_t) -> Bool { kill(pid, 0) == 0 }

    @Test func givesOutputAndStatus() async throws {
        let output = try await run("printf out; printf err >&2; exit 3")
        #expect(output == .init(status: 3, stdout: Data("out".utf8), stderr: Data("err".utf8)))
        #expect(try await run("pwd").stdout == Data((NSHomeDirectory() + "\n").utf8))
        #expect(try await run("kill -9 $$").status == 137)
    }

    @Test func passesBytesThroughUnchanged() async throws {
        // More than a pipe holds, in both directions at once.
        let data = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        #expect(try await run("cat", stdin: data).stdout == data)
    }

    @Test func inputMayGoUnread() async throws {
        #expect(try await run("true", stdin: Data(count: 1_000_000)).status == 0)
    }

    @Test func missingShellIsAnError() async {
        await #expect(throws: ScriptError.self) { try await ScriptShell.run("true", shell: "/no/such/shell") }
    }

    @Test(.timeLimit(.minutes(1))) func cancellingEndsEveryProcess() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("qt-pids-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        // A child, one in a group of its own as Mermaid's browser is, and one that ignores the request to end.
        let script = """
        sleep 300 & echo $! >> \(file.path)
        perl -e 'setpgrp(0, 0); sleep 300' & echo $! >> \(file.path)
        (trap '' TERM; echo $$ >> \(file.path); while true; do sleep 1; done) &
        echo ready >> \(file.path); wait
        """
        let task = Task { try await run(script) }
        while (try? String(contentsOf: file, encoding: .utf8))?.contains("ready") != true { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(200))
        let pids = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").compactMap { pid_t($0) }
        #expect(pids.count == 3)
        #expect(pids.allSatisfy(isAlive))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        try await Task.sleep(for: .milliseconds(800))
        #expect(pids.filter(isAlive) == [])
    }

    @Test(.timeLimit(.minutes(1))) func nothingStaysInTheBackground() async throws {
        let start = ContinuousClock.now
        let output = try await run("sleep 300 & echo $!")
        let pid = try #require(pid_t(String(decoding: output.stdout, as: UTF8.self).trimmingCharacters(in: .newlines)))
        #expect(ContinuousClock.now - start < .seconds(10))
        try await Task.sleep(for: .milliseconds(100))
        #expect(!isAlive(pid))
    }

    /// It has the output open and nothing leads back to it. The run must still end.
    @Test(.timeLimit(.minutes(1))) func aProcessThatBrokeAwayDoesntHoldTheRun() async throws {
        let output = try await run("perl -MPOSIX -e 'if (fork() == 0) { setsid(); print \"$$\\n\"; $| = 1; print \"\"; sleep 8 }'; echo done")
        #expect(String(decoding: output.stdout, as: UTF8.self).contains("done"))
    }

    /// What was asked to stop can clean up, also after the shell itself ended.
    @Test(.timeLimit(.minutes(1))) func cancellingLeavesTimeToCleanUp() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("qt-clean-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let task = Task { try await run("(trap 'sleep 0.15; echo clean >> \(file.path); exit' TERM; echo ready >> \(file.path); while true; do sleep 0.02; done) & wait") }
        while (try? String(contentsOf: file, encoding: .utf8))?.contains("ready") != true { try await Task.sleep(for: .milliseconds(20)) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try String(contentsOf: file, encoding: .utf8) == "ready\nclean\n")
    }

    /// Nothing leads from the shell to it once the shell ended.
    @Test(.timeLimit(.minutes(1))) func anotherGroupDoesntStayInTheBackground() async throws {
        let output = try await run("perl -e '$| = 1; setpgrp(0, 0); print \"$$\\n\"; close STDOUT; close STDERR; sleep 60' & sleep 0.5")
        let pid = try #require(pid_t(String(decoding: output.stdout, as: UTF8.self).trimmingCharacters(in: .newlines)))
        try await Task.sleep(for: .milliseconds(200))
        #expect(!isAlive(pid))
    }

    /// It prints until its pipe closes, or for 20 seconds.
    private let printer = "perl -MPOSIX -e 'if (fork() == 0) { setsid(); $| = 1; for (1..400) { print \"x\\n\"; select(undef, undef, undef, 0.05) } }'; sleep 0.5"

    @Test(.timeLimit(.minutes(1))) func aProcessThatBrokeAwayAndPrintsDoesntHoldTheRun() async throws {
        let start = ContinuousClock.now
        #expect(try await run(printer).stdout.starts(with: Data("x\n".utf8)))
        #expect(ContinuousClock.now - start < .seconds(6))
    }

    @Test(.timeLimit(.minutes(1))) func cancellingEndsTheReadToo() async throws {
        let task = Task { try await run(printer.replacingOccurrences(of: "sleep 0.5", with: "sleep 60")) }
        try await Task.sleep(for: .milliseconds(500))
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(ContinuousClock.now - start < .seconds(3))
    }

    @Test func limitsTheOutput() async {
        await #expect { try await run("yes") } throws: { ($0 as? ScriptError)?.message.contains("more than 64 MB") == true }
    }
}

/// Answers by path, without a network.
private final class FakeServer: URLProtocol {
    nonisolated(unsafe) static var seen: [URLRequest] = []
    static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        Self.lock.withLock { Self.seen.append(request) }
        let url = request.url!
        func reply(_ status: Int, _ headers: [String: String] = [:], _ body: String = "") {
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        switch url.path() {
        case "/redirect":
            var next = request
            next.url = URL(string: url.query(percentEncoded: false)!)
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: ["Location": next.url!.absoluteString])!)
        case "/hang": break
        case "/missing": reply(404, [:], "no")
        default: reply(200, ["X-Test": "yes"], "\(request.httpMethod ?? "") \(url.path())")
        }
    }
}

@Suite("tools.fetch")
struct ScriptFetchTests {
    func run(_ url: String, hosts: [String] = [], headers: [String: String] = [:]) async throws -> ScriptFetch.Response {
        var fetch = ScriptFetch(hosts: hosts)
        fetch.protocols = [FakeServer.self]
        var request = ScriptFetch.Request(url: url)
        request.headers = headers
        return try await fetch.run(request)
    }

    @Test func givesTheAnswer() async throws {
        let response = try await run("https://a.test/path", hosts: ["a.test"])
        #expect(response.status == 200)
        #expect(response.headers["x-test"] == "yes")
        #expect(response.body == Data("GET /path".utf8))
        #expect(try await run("https://a.test/missing").status == 404)
    }

    @Test(arguments: [
        ("http://a.test/", []), ("http://localhost:3000/", []), ("http://127.0.0.1/", []), ("file:///etc/passwd", []), ("data:text/plain,x", []),
        ("a.test/path", []), ("", []), ("https://b.test/", ["a.test"]), ("https://sub.a.test/", ["a.test"]),
        ("https://a.test@b.test/", ["a.test"]), ("https://a.test.b.test/", ["a.test"]),
    ] as [(String, [String])])
    func refuses(_ url: String, _ hosts: [String]) async {
        await #expect(throws: ScriptError.self) { try await run(url, hosts: hosts) }
    }

    @Test func redirectsFollowTheSameRules() async throws {
        #expect(try await run("https://a.test/redirect?https://b.test/end", hosts: ["a.test", "b.test"]).url == "https://b.test/end")
        for target in ["https://evil.test/end", "http://a.test/end"] {
            await #expect(throws: ScriptError.self) { try await run("https://a.test/redirect?\(target)", hosts: ["a.test"]) }
        }
        await #expect(throws: ScriptError.self) { try await run("https://a.test/redirect?http://a.test/end") }
        let seen = FakeServer.lock.withLock { FakeServer.seen }
        #expect(!seen.contains { $0.url?.host() == "evil.test" || $0.url?.scheme == "http" })
    }

    @Test func aRedirectToAnotherHostGetsNoPassword() async throws {
        _ = try await run("https://a.test/redirect?https://secret.test/x", headers: ["Authorization": "Bearer k"])
        let last = FakeServer.lock.withLock { FakeServer.seen.last { $0.url?.host() == "secret.test" } }
        #expect(last != nil)
        #expect(last?.value(forHTTPHeaderField: "Authorization") == nil)
    }

    @Test(.timeLimit(.minutes(1))) func canBeCancelled() async throws {
        let task = Task { try await run("https://a.test/hang") }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}

@Suite("Arguments of tools")
struct ScriptToolsTests {
    @Test func modelRequests() throws {
        let (provider, request) = try ScriptTools.modelRequest([.object(["provider": .string("openRouter"), "model": .string("a/b"), "prompt": .string("p"), "effort": .string("low"),
                                                                         "temperature": .number(0.5), "maxOutputTokens": .number(10)])], kind: .text)
        #expect(provider == .openRouter)
        #expect(request == ModelRequest(model: "a/b", prompt: "p", effort: .low, temperature: 0.5, maxOutputTokens: 10))
        #expect(try ScriptTools.modelRequest([.object(["prompt": .string("p"), "provider": .string("appleOnDevice")])], kind: .text).0 == .appleOnDevice)
        #expect(try ScriptTools.modelRequest([.object(["prompt": .string("p"), "provider": .string("openAI"), "model": .string("m")])], kind: .image).0 == .openAI)
        #expect { try ScriptTools.modelRequest([.object(["prompt": .string("p"), "model": .string("m")])], kind: .text) } throws: {
            ($0 as? ScriptError)?.message == "tools.generateText needs a “provider”: appleOnDevice, openRouter, openAI."
        }
        for (options, kind) in [([:], .text), (["prompt": .string("p"), "modle": .string("x")], .text), (["prompt": .number(1)], .text),
                                (["prompt": .string("p"), "provider": .string("other")], .text), (["prompt": .string("p")], .image), (["prompt": .string("p"), "provider": .string("openAI")], .text),
                                (["prompt": .string("p"), "provider": .string("openRouter")], .text),
                                (["prompt": .string("p"), "model": .string("m"), "provider": .string("appleOnDevice")], .image)] as [([String: ScriptValue], ResultKind)] {
            #expect(throws: ScriptError.self) { try ScriptTools.modelRequest([.object(options)], kind: kind) }
        }
    }

    @Test func findsCommands() throws {
        let a = Command(name: "a", action: .script(ScriptAction())), b1 = Command(name: "b", action: .script(ScriptAction()))
        let b2 = Command(name: "b", action: .script(ScriptAction())), off = Command(name: "off", enabled: false, action: .script(ScriptAction()))
        let all = [a, b1, b2, off]
        #expect(try ScriptTools.command("a", in: all, running: [b1.id]) == a)
        for (name, running) in [("A", []), ("b", []), ("off", []), ("a", [a.id])] {
            #expect(throws: ScriptError.self) { try ScriptTools.command(name, in: all, running: running) }
        }
    }

    @Test func shellAndFetch() throws {
        #expect(try ScriptTools.shellCall([.string("ls"), .object(["stdin": .bytes(Data([1])), "output": .string("bytes")])])
            == .init(command: "ls", stdin: Data([1]), bytes: true))
        #expect(throws: ScriptError.self) { try ScriptTools.shellCall([.string("ls"), .object(["output": .string("json")])]) }
        #expect(throws: ScriptError.self) { try ScriptTools.fetchRequest([.string("https://a"), .object(["body": .string("x")])]) }
        let post = try ScriptTools.fetchRequest([.string("https://a"), .object(["method": .string("post"), "body": .string("x")])])
        #expect(post.method == "POST" && post.body == Data("x".utf8))
    }

    @Test func fetchInAScript() async throws {
        let response = ScriptFetch.Response(status: 201, url: "u", headers: ["x-a": "1"], body: Data(#"{"n":[1]}"#.utf8))
        let engine = ScriptEngine(input: [:], tools: ["fetch": { _ in ScriptTools.fetchValue(response) }])
        #expect(try await engine.run("export default async (i, t) => { const r = await t.fetch('u'); return [r.ok, r.status, r.headers.get('X-A'), (await r.json()).n[0], (await r.bytes()).length].join() }")
            == .string("true,201,1,1,9"))
    }

    @Test func warnsAboutCommandNames() {
        let script = "export default (i, tools) => tools.runCommand('Fix', 'a') + tools.runCommand( \"Gone\", i.selection) // runCommand('no')"
        #expect(ScriptSyntax.commandNames(script) == ["Fix", "Gone"])
        let command = Command(name: "c", action: .script(ScriptAction(script: script, permissions: [.commands])))
        #expect(CommandValidator.validate(command, missingKeys: [.openRouter], commandNames: ["Fix", "c"]) == [.unknownCommand("Gone")])
    }

    /// A script can put the selected text in an error, and that isn't kept.
    @Test func messagesFromScriptsAreMarked() async {
        func error(_ script: String) async -> ScriptError? {
            let nested = ScriptEngine(input: [:], tools: ["fail": { _ in throw ScriptError("ours") }])
            let tools: [String: ScriptEngine.Tool] = [
                "fail": { _ in throw ScriptError("ours") },
                "command": { .string(try ScriptTools.command(ScriptTools.commandCall($0).name, in: [], running: []).name) },
                "model": { _ = try ScriptTools.modelRequest($0, kind: .text); throw ProviderError.http(status: 400, message: "secret isn't a model") },
                "fetch": { ScriptTools.fetchValue(try await ScriptFetch(hosts: ["a.test"]).run(ScriptTools.fetchRequest($0))) },
                "nested": { arguments in
                    guard case .string(let script)? = arguments.first else { return .null }
                    return try RunResult(script: await nested.run(script)).scriptValue
                },
            ]
            let engine = ScriptEngine(input: [:], tools: tools, offInputs: ["url": "url is off"])
            do { _ = try RunResult(script: await engine.run(script)); return nil } catch { return error as? ScriptError }
        }
        // The app's own messages that quote the script: the user sees all, the log doesn't.
        for script in [
            "(i, t) => t.command('secret', '')",
            "(i, t) => t.model({ secret: 1 })",
            "(i, t) => t.model({ provider: 'appleOnDevice', prompt: 'secret' })",
            "(i, t) => t.fetch('https://secret.test')",
            "(i, t) => t.fetch('https://a.test', { headers: { secret: 1 } })",
            "() => ({ type: 'text/secret', data: '' })",
            "(i, t) => t.nested(`export default () => ({ type: 'text/secret', data: '' })`)",
        ] {
            let error = await error("export default \(script)")
            #expect(error?.isFromScript == true, "\(script)")
            #expect(error?.message.contains("secret") == true, "\(script)")
            #expect(error?.forLog?.isEmpty == false && error?.forLog?.contains("secret") == false, "\(script)")
        }
        // An error that another script wrote is no safer when it comes through a tool.
        let nested = await error("export default (i, t) => t.nested(`export default () => { throw new Error('secret') }`)")
        #expect(nested?.message == "secret (line 1)")
        #expect(nested?.isFromScript == true)
        #expect(await error("export default (i, t) => t.nested('export default (i, t) => t.fail()')")?.isFromScript == false)
        #expect(await error("export default async (i, t) => { try { await t.fail() } catch (e) { e.name = 'secret'; throw e } }")?.isFromScript == true)
        #expect(await error("export default () => { throw new Error('secret') }")?.isFromScript == true)
        #expect(await error("export default () => JSON.parse('secret')")?.isFromScript == true)
        #expect(await error("export default (i, t) => t.fail()")?.isFromScript == false)
        #expect(await error("export default (i) => i.url")?.isFromScript == false)
    }
}

@Suite("Quick reference")
struct ScriptReferenceTests {
    let entries = ScriptReference.sections.flatMap(\.entries)

    @Test(arguments: Permission.allCases) func hasEveryName(of permission: Permission) {
        let names = entries.filter { $0.permission == permission }.map { String($0.signature.prefix { $0 != ":" }) }
        #expect(names == permission.names)
    }

    @Test func hasEveryOption() throws {
        for (tool, options) in [("generateText", ScriptTools.modelOptions), ("fetch", ScriptTools.fetchOptions),
                                ("shell", ScriptTools.shellOptions)] {
            let entry = try #require(entries.first { $0.signature == "tools.\(tool)" })
            // In the example, or named in a note.
            let inExample = (entry.example ?? "").matches(of: /\n  (\w+):/).map { String($0.output.1) }
            let inNotes = entry.notes.joined(separator: "\n").matches(of: /`(\w+)(?:: [^`]*)?`/).map { String($0.output.1) }
            #expect(options.isSubset(of: inExample + inNotes), "\(tool)")
            #expect(Set(inExample).isSubset(of: options), "\(tool)")
        }
    }

    /// An example that is copied should load, and use only what its label says.
    @Test func examplesWork() async {
        for script in ScriptReference.sections.compactMap(\.example) {
            #expect(await ScriptEngine.check(script) == nil)
        }
        for entry in entries {
            guard let example = entry.example else { continue }
            let code = "export default async function (input, tools) {\n\(example)\n}"
            #expect(await ScriptEngine.check(code) == nil, "\(entry.signature)")
            #expect(ScriptSyntax.usedPermissions(code) == Set([entry.permission].compactMap(\.self)), "\(entry.signature)")
        }
    }

    /// The view tells them apart by these.
    @Test func titlesAndSignaturesAreUnique() {
        #expect(Set(ScriptReference.sections.map(\.title)).count == ScriptReference.sections.count)
        for section in ScriptReference.sections { #expect(Set(section.entries.map(\.signature)).count == section.entries.count) }
        for entry in entries { #expect(Set(entry.notes).count == entry.notes.count) }
    }
}

@Suite("Approval of a command inside another")
struct NestedApprovalTests {
    let waiting = Command(name: "Nested", action: .script(ScriptAction()))

    func failure(_ script: String) async -> ScriptError? {
        let inner = ScriptEngine(input: [:], tools: ["runCommand": { [waiting] _ in throw ScriptTools.needsApproval(waiting, nested: true) }])
        let engine = ScriptEngine(input: [:], tools: ["runCommand": inner.tools["runCommand"]!,
                                                      "deeper": { _ in try await inner.run("export default (i, t) => t.runCommand()") }])
        do { _ = try await engine.run(script); return nil } catch { return error as? ScriptError }
    }

    @Test func theErrorSaysWhichCommand() async {
        for tool in ["runCommand", "deeper"] {
            let error = await failure("export default (i, t) => t.\(tool)()")
            #expect(error?.needsApproval == waiting.id)
            #expect(error?.message.contains("“Nested” needs your approval") == true)
            #expect(error?.forLog?.contains("needs your approval") == true && error?.forLog?.contains("Nested") == false)
        }
        #expect(await failure("export default async (i, t) => { try { await t.runCommand() } catch { throw new Error('other') } }")?.needsApproval == nil)
        // The name of the command itself isn't a secret: every record has it.
        #expect(ScriptTools.needsApproval(waiting, nested: false).isFromScript == false)
    }
}

@Suite("Scripts in the log on disk")
struct ScriptRecordTests {
    @Test func dropsWhatAScriptSaid() throws {
        var record = RunRecord(commandID: UUID(), commandName: "c")
        (record.console, record.tools, record.errorLine) = (["secret"], ["shell"], 2)
        (record.errorMessage, record.errorDetail, record.errorIsPrivate) = ("secret", "secret", true)
        let kept = record.persisted(keepText: false)
        #expect(!String(describing: kept).contains("secret"))
        #expect(kept.errorMessage?.contains("line 2") == true)
        #expect(kept.tools == ["shell"])
        record.fullText = true
        #expect(record.persisted(keepText: true) == record)
        record.errorIsPrivate = nil
        #expect(record.persisted(keepText: false).errorMessage == "secret")
    }

    @Test func keepsAUsefulMessage() {
        var record = RunRecord(commandID: UUID(), commandName: "c")
        record.fail(ScriptError("No “secret”", line: 3, forLog: "Not found"))
        #expect(record.errorMessage == "No “secret” (line 3)")
        let kept = record.persisted(keepText: false)
        #expect(kept.errorMessage == "Not found (line 3)")
        #expect(!String(describing: kept).contains("secret"))
        // The app reads its log and writes it again.
        #expect(kept.persisted(keepText: false) == kept)
        record.fail(ScriptError("ours"))
        #expect(record.persisted(keepText: false).errorMessage == "ours")
    }

    /// A prompt command fails with the error of its model.
    @Test func whatAModelSaidIsPrivate() {
        for error in [ProviderError.modelError("secret"), .forbidden(server: "s", "secret"), .http(status: 500, message: "secret")] {
            var record = RunRecord(commandID: UUID(), commandName: "c", fullText: true)
            record.fail(error)
            #expect(record.errorMessage == "secret")
            #expect(record.persisted(keepText: true).errorMessage == "secret")
            let kept = record.persisted(keepText: false)
            #expect(!String(describing: kept).contains("secret"))
            #expect(kept.errorMessage == error.forLog)
        }
        // The app's own messages stay.
        for error in [ProviderError.outOfTokens, .rateLimited, .network("No internet connection")] {
            var record = RunRecord(commandID: UUID(), commandName: "c")
            record.fail(error)
            #expect(record.persisted(keepText: false).errorMessage == error.localizedDescription)
        }
    }

    /// Turning the setting on is for the runs that follow.
    @Test func fullTextIsDecidedWhenItRuns() throws {
        func record(fullText: Bool) -> RunRecord {
            var record = RunRecord(commandID: UUID(), commandName: "c", fullText: fullText)
            (record.console, record.inputText) = (["secret"], "secret")
            record.fail(ScriptError("secret", forLog: "failed"))
            return record
        }
        #expect(!String(describing: record(fullText: false).persisted(keepText: true)).contains("secret"))
        #expect(record(fullText: true).persisted(keepText: true).console == ["secret"])
        #expect(!String(describing: record(fullText: true).persisted(keepText: false)).contains("secret"))
        // From before records said it: what is on disk was allowed.
        let old = #"{"id":"\#(UUID())","commandID":"\#(UUID())","commandName":"c","inputLength":1,"startedAt":0,"cancelled":false,"console":["a"]}"#
        let decoded = try JSONDecoder().decode(RunRecord.self, from: Data(old.utf8))
        #expect(decoded.persisted(keepText: true).console == ["a"])
        #expect(decoded.persisted(keepText: false).console == nil)
    }
}
