import Foundation
import Testing
@testable import QuickTransformCore

@Suite("Starter commands")
struct StarterCommandsTests {
    func run(_ name: String, _ text: String, date: String = "2026-03-15T12:00:00Z", tools: [String: ScriptEngine.Tool] = [:]) async throws -> ScriptValue {
        let script = try #require(StarterCommands.all.first { $0.name == name }?.action.script)
        return try await ScriptEngine(input: ["selection": .string(text), "date": .string(date)], tools: tools).run(script.script)
    }

    @Test func shortcutsAreTwoGroupsInOrder() {
        let groups = Config.starter.groups
        #expect(Set(groups.keys) == [StarterCommands.textShortcut, StarterCommands.linesShortcut])
        #expect(StarterCommands.textShortcut.displayString == "⌃⌥\\")
        #expect(StarterCommands.linesShortcut.displayString == "⌃⌥L")
        // The practice page runs the first shortcut on a text with mistakes.
        #expect(StarterCommands.all.first?.name == "Fix Spelling and Grammar")
        #expect(groups[StarterCommands.textShortcut]?.first?.name == "Fix Spelling and Grammar")
        for commands in groups.values { #expect(commands.map(\.order) == Array(commands.indices)) }
    }

    @Test func enabledOnesNeedNoKeyAndNoPermission() {
        #expect(StarterCommands.all.filter { !$0.enabled }.map(\.name) == ["Draw Diagram"])
        for command in StarterCommands.all where command.enabled {
            if let prompt = command.action.prompt { #expect(prompt.provider == .appleOnDevice) }
            if let script = command.action.script { #expect(script.permissions.isEmpty) }
        }
    }

    @Test func scriptsRunOnceApprovedAndAChangeNeedsApproval() throws {
        var approvals = ScriptApprovals()
        #expect(StarterCommands.all.contains { !approvals.isApproved($0) })
        approvals.approveStarterCommands()
        // As the app reads them back from the file.
        let codec = ConfigCodec.standard
        let read = try codec.decode(codec.encode(.starter)).commands
        #expect(read.allSatisfy(approvals.isApproved))

        var changed = try #require(read.first { $0.action.script != nil })
        changed.action = .script(ScriptAction(script: "export default () => 'x'", permissions: [.shell]))
        #expect(!approvals.isApproved(changed))
    }

    @Test func itemize() async throws {
        let text = "one\n\n\ttwo\n  three\n"
        #expect(try await run("Itemize with Dashes", text) == .string("- one\n\n\t- two\n  - three\n"))
        #expect(try await run("Itemize with Numbers", text) == .string("1. one\n\n\t2. two\n  3. three\n"))
        #expect(try await run("Itemize with Checkboxes", text) == .string("- [ ] one\n\n\t- [ ] two\n  - [ ] three\n"))
    }

    @Test func sortLines() async throws {
        #expect(try await run("Sort Lines Ascending", "zorro\nÁrbol\nbarco\nárbol\nAzul\n") == .string("Árbol\nárbol\nAzul\nbarco\nzorro\n"))
        #expect(try await run("Sort Lines Ascending", "b\r\na") == .string("a\nb"))
    }

    @Test func monthlyUpdateIsASnippetWithTheMonth() async throws {
        let command = try #require(StarterCommands.all.first { $0.name == "Insert Monthly Update" })
        #expect(command.emptySelection == .insert)
        let text = "Hi team,\n\nHere is my update for March 2026:\n\n- Done:\n- In progress:\n- Next:\n"
        #expect(try await run("Insert Monthly Update", "") == .string(text))
        #expect(try await run("Insert Monthly Update", "ignored") == .string(text))
    }

    @Test(arguments: ["a -> b\n", "```d2\na -> b\n```", "Here it is:\n```\na -> b\n```\n"])
    func diagramGivesTheModelsCodeToD2(answer: String) async throws {
        let png = Data([0x89, 0x50])
        let result = try await run("Draw Diagram", "A calls B", tools: [
            "generateText": { arguments in
                let (provider, request) = try ScriptTools.modelRequest(arguments, kind: .text)
                #expect(provider == .openRouter)
                #expect(request.prompt.hasSuffix("Text:\nA calls B"))
                return .string(answer)
            },
            "shell": { arguments in
                let call = try ScriptTools.shellCall(arguments)
                #expect(call.command.hasPrefix("d2 "))
                #expect(call.stdin == Data("a -> b\n".utf8))
                #expect(call.bytes)
                return ScriptTools.shellValue(.init(status: 0, stdout: png, stderr: Data()), bytes: call.bytes)
            },
        ])
        #expect(result == .object(["type": .string("image/png"), "data": .bytes(png)]))
    }
}
