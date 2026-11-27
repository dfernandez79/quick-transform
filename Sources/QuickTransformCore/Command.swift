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
    public var stripCodeFence: Bool
    public var stripPreamble: Bool
    public var matchTrailingNewline: Bool

    public init(trim: Bool = true, stripCodeFence: Bool = true, stripPreamble: Bool = true, matchTrailingNewline: Bool = true) {
        self.trim = trim
        self.stripCodeFence = stripCodeFence
        self.stripPreamble = stripPreamble
        self.matchTrailingNewline = matchTrailingNewline
    }

    public static let `default` = PostProcess()

    enum CodingKeys: String, CodingKey { case trim, stripCodeFence, stripPreamble, matchTrailingNewline }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        trim = try c.decodeIfPresent(Bool.self, forKey: .trim) ?? true
        stripCodeFence = try c.decodeIfPresent(Bool.self, forKey: .stripCodeFence) ?? true
        stripPreamble = try c.decodeIfPresent(Bool.self, forKey: .stripPreamble) ?? true
        matchTrailingNewline = try c.decodeIfPresent(Bool.self, forKey: .matchTrailingNewline) ?? true
    }
}

public struct ContextOptions: Codable, Sendable, Equatable {
    public var appName: Bool
    public var windowTitle: Bool
    public var url: Bool
    public var clipboard: Bool
    /// N characters before/after the selection, read over AX.
    public var surroundingText: Int?
    public var dateTime: Bool

    public init(appName: Bool = false, windowTitle: Bool = false, url: Bool = false,
                clipboard: Bool = false, surroundingText: Int? = nil, dateTime: Bool = false) {
        self.appName = appName
        self.windowTitle = windowTitle
        self.url = url
        self.clipboard = clipboard
        self.surroundingText = surroundingText
        self.dateTime = dateTime
    }

    public static let none = ContextOptions()

    public var isEmpty: Bool { self == .none }

    enum CodingKeys: String, CodingKey { case appName, windowTitle, url, clipboard, surroundingText, dateTime }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        appName = try c.decodeIfPresent(Bool.self, forKey: .appName) ?? false
        windowTitle = try c.decodeIfPresent(Bool.self, forKey: .windowTitle) ?? false
        url = try c.decodeIfPresent(Bool.self, forKey: .url) ?? false
        clipboard = try c.decodeIfPresent(Bool.self, forKey: .clipboard) ?? false
        surroundingText = try c.decodeIfPresent(Int.self, forKey: .surroundingText)
        dateTime = try c.decodeIfPresent(Bool.self, forKey: .dateTime) ?? false
    }
}

public struct PromptAction: Codable, Sendable, Equatable {
    public var provider: ProviderID
    /// OpenRouter model slug. Ignored for the on-device provider.
    public var model: String
    public var instructions: String
    public var template: String
    public var effort: ReasoningEffort?
    public var temperature: Double?
    public var maxOutputTokens: Int?
    public var context: ContextOptions
    public var resultKind: ResultKind
    public var postProcess: PostProcess

    public init(provider: ProviderID, model: String = "", instructions: String = "",
                template: String = "{{selection}}", effort: ReasoningEffort? = nil,
                temperature: Double? = nil, maxOutputTokens: Int? = nil,
                context: ContextOptions = .none, resultKind: ResultKind = .text,
                postProcess: PostProcess = .default) {
        self.provider = provider
        self.model = model
        self.instructions = instructions
        self.template = template
        self.effort = effort
        self.temperature = temperature
        self.maxOutputTokens = maxOutputTokens
        self.context = context
        self.resultKind = resultKind
        self.postProcess = postProcess
    }

    enum CodingKeys: String, CodingKey {
        case provider, model, instructions, template, effort, temperature, maxOutputTokens, context, resultKind, postProcess
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        provider = try c.decode(ProviderID.self, forKey: .provider)
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        instructions = try c.decodeIfPresent(String.self, forKey: .instructions) ?? ""
        template = try c.decodeIfPresent(String.self, forKey: .template) ?? "{{selection}}"
        effort = try c.decodeIfPresent(ReasoningEffort.self, forKey: .effort)
        temperature = try c.decodeIfPresent(Double.self, forKey: .temperature)
        maxOutputTokens = try c.decodeIfPresent(Int.self, forKey: .maxOutputTokens)
        context = try c.decodeIfPresent(ContextOptions.self, forKey: .context) ?? .none
        resultKind = try c.decodeIfPresent(ResultKind.self, forKey: .resultKind) ?? .text
        postProcess = try c.decodeIfPresent(PostProcess.self, forKey: .postProcess) ?? .default
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(provider, forKey: .provider)
        if provider == .openRouter { try c.encode(model, forKey: .model) }
        try c.encode(instructions, forKey: .instructions)
        try c.encode(template, forKey: .template)
        try c.encodeIfPresent(effort, forKey: .effort)
        try c.encodeIfPresent(temperature, forKey: .temperature)
        try c.encodeIfPresent(maxOutputTokens, forKey: .maxOutputTokens)
        if !context.isEmpty { try c.encode(context, forKey: .context) }
        try c.encode(resultKind, forKey: .resultKind)
        if postProcess != .default { try c.encode(postProcess, forKey: .postProcess) }
    }
}

/// Selection on stdin, stdout as the result. Modeled so the config format is
/// stable, but not runnable in v1 (design §14 Q2, plan "Later").
public struct ShellAction: Codable, Sendable, Equatable {
    public var command: String
    public var workingDirectory: String?

    public init(command: String, workingDirectory: String? = nil) {
        self.command = command
        self.workingDirectory = workingDirectory
    }
}

public enum Action: Sendable, Equatable {
    case prompt(PromptAction)
    case shell(ShellAction)

    public var prompt: PromptAction? {
        if case .prompt(let p) = self { return p }
        return nil
    }
}

extension Action: Codable {
    enum TypeKey: String, CodingKey { case type }
    enum Kind: String, Codable { case prompt, shell }

    /// The action is a flat object: `{"type": "prompt", "provider": …}`.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: TypeKey.self)
        switch try c.decode(Kind.self, forKey: .type) {
        case .prompt: self = .prompt(try PromptAction(from: decoder))
        case .shell: self = .shell(try ShellAction(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: TypeKey.self)
        switch self {
        case .prompt(let p):
            try c.encode(Kind.prompt, forKey: .type)
            try p.encode(to: encoder)
        case .shell(let s):
            try c.encode(Kind.shell, forKey: .type)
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

    /// The output that will actually be used: image results always go to the clipboard.
    public var effectiveOutput: OutputMode {
        action.prompt?.resultKind == .image ? .clipboard : output
    }

    public var sendsTextOffDevice: Bool {
        action.prompt?.provider == .openRouter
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
