import Foundation
import QuickTransformCore

enum CommandError: LocalizedError {
    case needsApproval(id: UUID, name: String)

    var errorDescription: String? {
        switch self {
        case .needsApproval(_, let name): "“\(name)” needs your approval to run"
        }
    }
}

/// Turns the input of one run into a result, with a prompt or a script.
@MainActor
final class CommandRunner {
    private let store: ConfigStore
    private let target: TargetSnapshot?
    /// The pasteboard text as it was when the shortcut fired.
    private let clipboard: String?
    private let provider: (ProviderID) -> any ModelProvider
    private let log: ScriptLog

    init(store: ConfigStore, target: TargetSnapshot?, clipboard: String?,
         provider: @escaping (ProviderID) -> any ModelProvider, log: ScriptLog) {
        self.store = store
        self.target = target
        self.clipboard = clipboard
        self.provider = provider
        self.log = log
    }

    /// `running` are the commands this one runs inside of.
    func run(_ command: Command, input: String, running: [UUID] = []) async throws -> RunResult {
        switch command.action {
        case .prompt(let action): try await run(action, input: input)
        case .script(let action): try await run(action, of: command, input: input, running: running + [command.id])
        }
    }

    private func run(_ action: PromptAction, input: String) async throws -> RunResult {
        let values = ContextCollector.values(selection: input, prompt: action.prompt, target: target, clipboard: clipboard)
        let request = ModelRequest(action: action, renderedPrompt: TemplateRenderer.render(action.prompt, values: values))
        let result = RunResult(try await provider(action.provider).run(request))
        guard case .text(let text) = result else { return result }
        return .text(PostProcessor.apply(action.postProcess, to: text, originalSelection: input))
    }

    private func run(_ action: ScriptAction, of command: Command, input: String, running: [UUID]) async throws -> RunResult {
        guard store.isApproved(action) else { throw CommandError.needsApproval(id: command.id, name: command.displayName) }
        var offInputs: [String: String] = [:], offTools: [String: String] = [:]
        for permission in Permission.allCases where !action.permissions.contains(permission) {
            for name in permission.inputNames { offInputs[name] = permission.offMessage }
            for name in permission.toolNames { offTools[name] = permission.offMessage }
        }
        let allowed = Set(action.permissions.flatMap(\.toolNames))
        let engine = ScriptEngine(input: ContextCollector.input(selection: input, permissions: action.permissions, target: target, clipboard: clipboard),
                                  tools: tools(hosts: action.hosts, running: running).filter { allowed.contains($0.key) },
                                  offInputs: offInputs, offTools: offTools, log: { [log] in log.add($0) })
        return try RunResult(script: await engine.run(action.script))
    }

    /// Every tool. Only the ones the script may use are given to it.
    private func tools(hosts: [String], running: [UUID]) -> [String: ScriptEngine.Tool] {
        let log = log
        let tools: [String: ScriptEngine.Tool] = [
            "generateText": { try await self.generate($0, kind: .text) },
            "generateImage": { try await self.generate($0, kind: .image) },
            "runCommand": { arguments in
                let (name, text) = try ScriptTools.commandCall(arguments)
                return try await self.runCommand(name, text: text, running: running)
            },
            "fetch": { ScriptTools.fetchValue(try await ScriptFetch(hosts: hosts).run(ScriptTools.fetchRequest($0))) },
            "shell": { arguments in
                let call = try ScriptTools.shellCall(arguments)
                let output = try await ScriptShell.run(call.command, stdin: call.stdin)
                guard output.status == 0 else {
                    let stderr = String(decoding: output.stderr, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !stderr.isEmpty { log.add(stderr) }
                    throw ScriptError("The shell command failed with status \(output.status). The log has what it printed.")
                }
                return ScriptTools.shellValue(output, bytes: call.bytes)
            },
        ]
        var logged: [String: ScriptEngine.Tool] = [:]
        for (name, tool) in tools {
            logged[name] = { arguments in
                log.used(name)
                return try await tool(arguments)
            }
        }
        return logged
    }

    private func generate(_ arguments: [ScriptValue], kind: ResultKind) async throws -> ScriptValue {
        let (id, request) = try ScriptTools.modelRequest(arguments, kind: kind)
        return RunResult(try await provider(id).run(request)).scriptValue
    }

    /// Gives the result to the script. It is never pasted or copied.
    private func runCommand(_ name: String, text: String, running: [UUID]) async throws -> ScriptValue {
        let command = try ScriptTools.command(name, in: store.commands, running: running)
        return try await run(command, input: text, running: running).scriptValue
    }
}
