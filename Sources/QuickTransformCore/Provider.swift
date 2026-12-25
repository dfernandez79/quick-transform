import Foundation

public struct ModelRequest: Sendable, Equatable {
    public var model: String
    public var prompt: String
    public var effort: ReasoningEffort?
    public var temperature: Double?
    public var maxOutputTokens: Int?
    public var resultKind: ResultKind

    public init(model: String = "", prompt: String, effort: ReasoningEffort? = nil,
                temperature: Double? = nil, maxOutputTokens: Int? = nil, resultKind: ResultKind = .text) {
        self.model = model
        self.prompt = prompt
        self.effort = effort
        self.temperature = temperature
        self.maxOutputTokens = maxOutputTokens
        self.resultKind = resultKind
    }

    public init(action: PromptAction, renderedPrompt: String) {
        self.init(model: action.model, prompt: renderedPrompt,
                  effort: action.effort, temperature: action.temperature,
                  maxOutputTokens: action.maxOutputTokens, resultKind: action.resultKind)
    }
}

public enum ModelResult: Sendable, Equatable {
    case text(String)
    /// Image bytes and their media type (e.g. "image/png").
    case image(Data, mediaType: String)
}

public enum ProviderAvailability: Sendable, Equatable {
    case ready
    case unavailable(String)
}

/// Errors a provider reports, with the short message the pill shows.
public enum ProviderError: Error, Sendable, Equatable, LocalizedError {
    case unavailable(String)
    case missingAPIKey
    case invalidKey
    case outOfCredits
    case rateLimited
    case forbidden(String)
    case timedOut(seconds: Int)
    case inputTooLong
    /// In the words of the model or its server.
    case modelError(String)
    case outOfTokens
    case badResponse(String)
    case network(String)
    case http(status: Int, message: String)
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable(let reason): reason
        case .missingAPIKey: "Add an OpenRouter key in Settings"
        case .invalidKey: "Invalid OpenRouter key"
        case .outOfCredits: "Out of credits"
        case .rateLimited: "Rate limited"
        case .forbidden(let message): message.isEmpty ? "Request blocked by OpenRouter" : message
        case .timedOut(let s): "Timed out after \(s) s"
        case .inputTooLong: "Selection too long for the on-device model. Use an OpenRouter model."
        case .modelError(let m): m
        case .outOfTokens: "The model used its whole token budget before answering. Raise max tokens or lower the effort."
        case .badResponse(let m): "Unexpected response: \(m)"
        case .network(let m): m
        case .http(let status, let m): m.isEmpty ? "HTTP \(status)" : m
        case .unsupported(let m): m
        }
    }

    /// What the log can say when the message comes from the model or its server: it
    /// can quote the text that was sent.
    var forLog: String? {
        switch self {
        case .forbidden: "The model's server blocked the request."
        case .modelError: "The model failed."
        case .http(let status, _): "The model's server answered with HTTP \(status)."
        default: nil
        }
    }
}

public protocol ModelProvider: Sendable {
    var id: ProviderID { get }
    func availability() async -> ProviderAvailability
    /// Must honor Task cancellation.
    func run(_ request: ModelRequest) async throws -> ModelResult
}

/// A provider with a configurable delay, result or error, for tests and demos (plan Phase 4).
public struct FakeProvider: ModelProvider {
    public enum Behavior: Sendable {
        case succeed(ModelResult)
        case fail(ProviderError)
        /// Echo the prompt back uppercased.
        case uppercase
    }

    public var id: ProviderID
    public var delay: Duration
    public var behavior: Behavior

    public init(id: ProviderID = .appleOnDevice, delay: Duration = .zero, behavior: Behavior = .uppercase) {
        self.id = id
        self.delay = delay
        self.behavior = behavior
    }

    /// A PNG of one pixel.
    static let pixel = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==")!

    public func availability() async -> ProviderAvailability { .ready }

    public func run(_ request: ModelRequest) async throws -> ModelResult {
        if delay > .zero { try await Task.sleep(for: delay) }
        try Task.checkCancellation()
        switch behavior {
        case .succeed(let result): return result
        case .fail(let error): throw error
        case .uppercase: return request.resultKind == .image ? .image(Self.pixel, mediaType: "image/png") : .text(request.prompt.uppercased())
        }
    }
}

/// Runs `operation` with a deadline, throwing `ProviderError.timedOut` when it passes.
public func withTimeout<T: Sendable>(_ timeout: Duration, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(for: timeout)
            throw ProviderError.timedOut(seconds: Int(timeout.components.seconds))
        }
        defer { group.cancelAll() }
        guard let first = try await group.next() else { throw CancellationError() }
        return first
    }
}

// MARK: - Token estimation (design §9.1)

public enum TokenEstimator {
    /// A conservative estimate: about 3 characters per token, rounded up.
    /// Real tokenizers average ~4 for English; using 3 leaves headroom for
    /// other scripts and punctuation-heavy text.
    public static func estimate(_ text: String) -> Int {
        let count = text.unicodeScalars.count
        return count == 0 ? 0 : (count + 2) / 3
    }

    /// Tokens reserved for the response when the command sets no maximum.
    public static let defaultOutputReserve = 1024

    /// Whether the prompt and the expected output fit the context window.
    public static func fits(prompt: String, maxOutputTokens: Int?, contextSize: Int,
                            measuredInputTokens: Int? = nil) -> Bool {
        let input = measuredInputTokens ?? estimate(prompt)
        let output = maxOutputTokens ?? defaultOutputReserve
        return input + output <= contextSize
    }
}
