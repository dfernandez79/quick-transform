import Foundation

// MARK: - Command model (design §7.1)
//
// The JSON shape is hand-written rather than synthesized so config.json stays
// readable and forgiving: every field except `id`, `name` and `action` has a
// default, the action carries a `"type"` discriminator, and durations are
// plain seconds.

public enum OutputMode: String, Codable, Sendable, CaseIterable {
    case replace
    case clipboard
}

public enum EmptySelectionPolicy: String, Codable, Sendable, CaseIterable {
    case abort
    case useClipboard
    case selectAll
    /// Runs with an empty text and writes the result at the caret, for snippets.
    case insert

    /// Its name in the editor.
    public var label: String {
        switch self {
        case .abort: "Show an error"
        case .useClipboard: "Use the clipboard"
        case .selectAll: "Select all, then run"
        case .insert: "Insert the result"
        }
    }
}

public enum ProviderID: String, Codable, Sendable, CaseIterable {
    case appleOnDevice
    case openRouter
}

/// OpenRouter `reasoning.effort` levels, as listed in its reasoning-tokens guide.
public enum ReasoningEffort: String, Codable, Sendable, CaseIterable {
    case none, minimal, low, medium, high, xhigh, max
}

public enum ResultKind: String, Codable, Sendable, CaseIterable {
    case text
    case image
}

public struct PostProcess: Codable, Sendable, Equatable {
    public var trim: Bool
    public var matchTrailingNewline: Bool

    public init(trim: Bool = true, matchTrailingNewline: Bool = true) {
        self.trim = trim
        self.matchTrailingNewline = matchTrailingNewline
    }

    public static let `default` = PostProcess()

    enum CodingKeys: String, CodingKey { case trim, matchTrailingNewline }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trim = try c.decodeIfPresent(Bool.self, forKey: .trim) ?? true
        matchTrailingNewline = try c.decodeIfPresent(Bool.self, forKey: .matchTrailingNewline) ?? true
    }
}

public struct PromptAction: Codable, Sendable, Equatable {
    public var provider: ProviderID
    /// OpenRouter model slug. Ignored for the on-device provider.
    public var model: String
    /// Everything sent to the model, as one message. Its placeholders decide
    /// which context is sent along (design §7.1).
    public var prompt: String
    public var effort: ReasoningEffort?
    /// Only settable in config.json. Nil uses the model's default.
    public var temperature: Double?
    public var maxOutputTokens: Int?
    public var resultKind: ResultKind
    public var postProcess: PostProcess

    public init(provider: ProviderID, model: String = "", prompt: String = "{{selection}}", effort: ReasoningEffort? = nil,
                temperature: Double? = nil, maxOutputTokens: Int? = nil,
                resultKind: ResultKind = .text,
                postProcess: PostProcess = .default) {
        self.provider = provider
        self.model = model
        self.prompt = prompt
        self.effort = effort
        self.temperature = temperature
        self.maxOutputTokens = maxOutputTokens
        self.resultKind = resultKind
        self.postProcess = postProcess
    }

    enum CodingKeys: String, CodingKey {
        case provider, model, prompt, effort, temperature, maxOutputTokens, resultKind, postProcess
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = try c.decode(ProviderID.self, forKey: .provider)
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? LegacyPrompt(from: decoder).merged
        effort = try c.decodeIfPresent(ReasoningEffort.self, forKey: .effort)
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature)
        maxOutputTokens = try c.decodeIfPresent(Int.self, forKey: .maxOutputTokens)
        resultKind = try c.decodeIfPresent(ResultKind.self, forKey: .resultKind) ?? .text
        postProcess = try c.decodeIfPresent(PostProcess.self, forKey: .postProcess) ?? .default
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(provider, forKey: .provider)
        if provider == .openRouter { try c.encode(model, forKey: .model) }
        try c.encode(prompt, forKey: .prompt)
        try c.encodeIfPresent(effort, forKey: .effort)
        try c.encodeIfPresent(temperature, forKey: .temperature)
        try c.encodeIfPresent(maxOutputTokens, forKey: .maxOutputTokens)
        try c.encode(resultKind, forKey: .resultKind)
        if postProcess != .default { try c.encode(postProcess, forKey: .postProcess) }
    }
}

/// Version 1 of config.json split the prompt into `instructions` and
/// `template`, with `context` switches that had to be on for a placeholder to
/// be filled in. Reads those fields as one prompt that sends the same things.
private struct LegacyPrompt: Decodable {
    struct Context: Decodable {
        var appName: Bool?
        var windowTitle: Bool?
        var url: Bool?
        var clipboard: Bool?
        var surroundingText: Int?
        var dateTime: Bool?
    }

    var instructions: String?
    var template: String?
    var context: Context?

    var merged: String {
        let body = (template ?? Placeholder.selection.token).replacing(TemplateRenderer.pattern) { match in
            guard match.output.2 == nil, let placeholder = Placeholder(rawValue: String(match.output.1)) else {
                return String(match.output.0)
            }
            let characters = context?.surroundingText ?? 0
            let wasOn = switch placeholder {
            case .selection: true
            case .app: context?.appName ?? false
            case .windowTitle: context?.windowTitle ?? false
            case .url: context?.url ?? false
            case .clipboard: context?.clipboard ?? false
            case .date: context?.dateTime ?? false
            case .before, .after: characters > 0
            }
            // A placeholder that was switched off sent nothing, so it must not start to now.
            guard wasOn else { return "" }
            guard placeholder.takesLines else { return String(match.output.0) }
            return "{{\(placeholder.rawValue):\(max(1, (characters + 79) / 80))}}"
        }
        return [instructions ?? "", body]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n\n")
    }
}

public enum Action: Sendable, Equatable {
    case prompt(PromptAction)
    case script(ScriptAction)

    public var prompt: PromptAction? {
        if case .prompt(let p) = self { return p }
        return nil
    }

    public var script: ScriptAction? {
        if case .script(let s) = self { return s }
        return nil
    }
}

extension Action: Codable {
    enum TypeKey: String, CodingKey { case type }
    enum Kind: String, Codable { case prompt, script }

    /// The action is a flat object: `{"type": "prompt", "provider": …}`.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TypeKey.self)
        switch try c.decode(Kind.self, forKey: .type) {
        case .prompt: self = .prompt(try PromptAction(from: decoder))
        case .script: self = .script(try ScriptAction(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: TypeKey.self)
        switch self {
        case .prompt(let p):
            try c.encode(Kind.prompt, forKey: .type)
            try p.encode(to: encoder)
        case .script(let s):
            try c.encode(Kind.script, forKey: .type)
            try s.encode(to: encoder)
        }
    }
}

public struct Command: Codable, Identifiable, Sendable, Equatable {
    public var id: UUID
    public var name: String
    /// Commands sharing a KeyCombo form a group (design §7.1).
    public var shortcut: KeyCombo?
    /// Position within the group; the sorted position sets the digit.
    public var order: Int
    public var enabled: Bool
    public var action: Action
    public var output: OutputMode
    public var emptySelection: EmptySelectionPolicy
    public var timeout: Duration

    public static let defaultTimeout: Duration = .seconds(60)

    public init(id: UUID = UUID(), name: String, shortcut: KeyCombo? = nil, order: Int = 0,
                enabled: Bool = true, action: Action, output: OutputMode = .replace,
                emptySelection: EmptySelectionPolicy = .abort, timeout: Duration = Command.defaultTimeout) {
        self.id = id
        self.name = name
        self.shortcut = shortcut
        self.order = order
        self.enabled = enabled
        self.action = action
        self.output = output
        self.emptySelection = emptySelection
        self.timeout = timeout
    }

    /// The name to show in lists, where a cleared name would leave a blank row.
    public var displayName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled" : name
    }

    /// The output that will actually be used: image results always go to the clipboard.
    public var effectiveOutput: OutputMode {
        action.prompt?.resultKind == .image ? .clipboard : output
    }

    public var timeoutSeconds: Double {
        let c = timeout.components
        return Double(c.seconds) + Double(c.attoseconds) / 1e18
    }

    enum CodingKeys: String, CodingKey {
        case id, name, shortcut, order, enabled, action, output, emptySelection, timeoutSeconds
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decode(String.self, forKey: .name)
        shortcut = try c.decodeIfPresent(KeyCombo.self, forKey: .shortcut)
        order = try c.decodeIfPresent(Int.self, forKey: .order) ?? 0
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        action = try c.decode(Action.self, forKey: .action)
        output = try c.decodeIfPresent(OutputMode.self, forKey: .output) ?? .replace
        emptySelection = try c.decodeIfPresent(EmptySelectionPolicy.self, forKey: .emptySelection) ?? .abort
        let seconds = try c.decodeIfPresent(Double.self, forKey: .timeoutSeconds) ?? 60
        timeout = .milliseconds(Int64((seconds * 1000).rounded()))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(shortcut, forKey: .shortcut)
        try c.encode(order, forKey: .order)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(action, forKey: .action)
        try c.encode(output, forKey: .output)
        try c.encode(emptySelection, forKey: .emptySelection)
        try c.encode(timeoutSeconds, forKey: .timeoutSeconds)
    }
}
