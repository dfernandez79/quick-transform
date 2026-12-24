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
    /// Lines of `console.log`.
    private let log: @Sendable (String) -> Void

    init(store: ConfigStore, target: TargetSnapshot?, clipboard: String?,
         provider: @escaping (ProviderID) -> any ModelProvider, log: @escaping @Sendable (String) -> Void) {
        self.store = store
        self.target = target
        self.clipboard = clipboard
        self.provider = provider
        self.log = log
    }

    func run(_ command: Command, input: String) async throws -> RunResult {
        switch command.action {
        case .prompt(let action): try await run(action, input: input)
        case .script(let action): try await run(action, of: command, input: input)
        }
    }

    private func run(_ action: PromptAction, input: String) async throws -> RunResult {
        let values = ContextCollector.values(selection: input, prompt: action.prompt, target: target, clipboard: clipboard)
        let request = ModelRequest(action: action, renderedPrompt: TemplateRenderer.render(action.prompt, values: values))
        let result = RunResult(try await provider(action.provider).run(request))
        guard case .text(let text) = result else { return result }
        return .text(PostProcessor.apply(action.postProcess, to: text, originalSelection: input))
    }

    private func run(_ action: ScriptAction, of command: Command, input: String) async throws -> RunResult {
        guard store.isApproved(action) else { throw CommandError.needsApproval(id: command.id, name: command.displayName) }
        let values: [String: ScriptValue] = ["selection": .string(input), "date": .string(Date().ISO8601Format())]
        var offInputs: [String: String] = [:], offTools: [String: String] = [:]
        for permission in Permission.allCases {
            for name in permission.inputNames { offInputs[name] = permission.offMessage }
            for name in permission.toolNames { offTools[name] = permission.offMessage }
        }
        let engine = ScriptEngine(input: values, offInputs: offInputs, offTools: offTools, log: log)
        return try RunResult(script: await engine.run(action.script))
    }
}
