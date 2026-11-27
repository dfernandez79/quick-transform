import Foundation

/// Request building and response parsing for OpenRouter (design §9.2).
///
/// Text goes through `POST /api/v1/chat/completions`. Images go through
/// `POST /api/v1/images`: the current OpenRouter image-generation guide
/// documents that endpoint, not chat-completion `modalities`, so this follows
/// the docs rather than the design draft.
public enum OpenRouterAPI {
    public static let baseURL = URL(string: "https://openrouter.ai/api/v1/")!
    public static var chatURL: URL { baseURL.appendingPathComponent("chat/completions") }
    public static var imagesURL: URL { baseURL.appendingPathComponent("images") }
    public static var modelsURL: URL { baseURL.appendingPathComponent("models") }
    public static var imageModelsURL: URL { baseURL.appendingPathComponent("images/models") }
    public static var keyURL: URL { baseURL.appendingPathComponent("key") }

    /// Attribution carries only the app's generic name (design §9.2).
    /// `HTTP-Referer` is left out: the app has no website, and the header is
    /// only needed for a public OpenRouter app page.
    public static let attributionHeaders: [String: String] = [
        "X-OpenRouter-Title": "Quick Transform",
        "X-Title": "Quick Transform",
    ]

    // MARK: Requests

    struct ChatBody: Encodable {
        struct Message: Encodable { var role: String; var content: String }
        struct Reasoning: Encodable { var effort: String }
        var model: String
        var messages: [Message]
        var reasoning: Reasoning?
        var temperature: Double?
        var max_tokens: Int?
        var stream = false
    }

    struct ImageBody: Encodable {
        var model: String
        var prompt: String
        var n = 1
        var response_format = "b64_json"
        var output_format = "png"
    }

    /// - Parameter supportsReasoning: from the model catalog; `false` drops `reasoning`.
    public static func chatRequest(_ request: ModelRequest, apiKey: String, supportsReasoning: Bool? = nil) throws -> URLRequest {
        var messages: [ChatBody.Message] = []
        if !request.instructions.isEmpty { messages.append(.init(role: "system", content: request.instructions)) }
        messages.append(.init(role: "user", content: request.prompt))
        let reasoning = (supportsReasoning == false) ? nil : request.effort.map { ChatBody.Reasoning(effort: $0.rawValue) }
        let body = ChatBody(model: request.model, messages: messages, reasoning: reasoning,
                            temperature: request.temperature, max_tokens: request.maxOutputTokens)
        return try makeRequest(url: chatURL, body: body, apiKey: apiKey)
    }

    public static func imageRequest(_ request: ModelRequest, apiKey: String) throws -> URLRequest {
        var prompt = request.prompt
        if !request.instructions.isEmpty { prompt = request.instructions + "\n\n" + prompt }
        return try makeRequest(url: imagesURL, body: ImageBody(model: request.model, prompt: prompt), apiKey: apiKey)
    }

    public static func getRequest(_ url: URL, apiKey: String?) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = "GET"
        if let apiKey { r.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        for (k, v) in attributionHeaders { r.setValue(v, forHTTPHeaderField: k) }
        return r
    }

    static func makeRequest(url: URL, body: some Encodable, apiKey: String) throws -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        for (k, v) in attributionHeaders { r.setValue(v, forHTTPHeaderField: k) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        r.httpBody = try encoder.encode(body)
        return r
    }

    // MARK: Responses

    struct ErrorEnvelope: Decodable {
        struct Body: Decodable { var code: Int?; var message: String? }
        var error: Body?
    }

    struct ChatResponse: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable {
                var content: Content?
                var refusal: String?
            }
            var message: Message?
            var finish_reason: String?
        }
        var choices: [Choice]?
        var error: ErrorEnvelope.Body?
    }

    /// `content` is usually a string but may be an array of typed parts.
    enum Content: Decodable {
        case text(String)
        case parts([Part])
        struct Part: Decodable { var type: String?; var text: String? }

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) { self = .text(s) }
            else { self = .parts(try c.decode([Part].self)) }
        }

        var string: String {
            switch self {
            case .text(let s): s
            case .parts(let parts): parts.compactMap { $0.type == nil || $0.type == "text" ? $0.text : nil }.joined()
            }
        }
    }

    struct ImageResponse: Decodable {
        struct Item: Decodable { var b64_json: String?; var url: String?; var media_type: String? }
        var data: [Item]?
        var error: ErrorEnvelope.Body?
    }

    /// The parsed image result. A URL result must be downloaded by the caller.
    public enum ImagePayload: Equatable, Sendable {
        case data(Data, mediaType: String)
        case url(URL, mediaType: String)
    }

    public static func parseChat(status: Int, data: Data) throws -> String {
        try checkStatus(status, data: data)
        let response: ChatResponse
        do { response = try JSONDecoder().decode(ChatResponse.self, from: data) }
        catch { throw ProviderError.badResponse("could not decode chat completion") }
        if let err = response.error { throw mapError(status: err.code ?? status, message: err.message ?? "") }
        guard let choice = response.choices?.first, let message = choice.message else {
            throw ProviderError.badResponse("no choices")
        }
        if let refusal = message.refusal, !refusal.isEmpty { throw ProviderError.modelError(refusal) }
        let text = message.content?.string ?? ""
        if text.isEmpty {
            if choice.finish_reason == "length" {
                throw ProviderError.modelError("The model used its whole token budget before answering. Raise max tokens or lower the effort.")
            }
            throw ProviderError.badResponse("empty content")
        }
        return text
    }

    public static func parseImage(status: Int, data: Data) throws -> ImagePayload {
        try checkStatus(status, data: data)
        let response: ImageResponse
        do { response = try JSONDecoder().decode(ImageResponse.self, from: data) }
        catch { throw ProviderError.badResponse("could not decode image response") }
        if let err = response.error { throw mapError(status: err.code ?? status, message: err.message ?? "") }
        guard let item = response.data?.first else { throw ProviderError.badResponse("no image returned") }
        let mediaType = item.media_type ?? "image/png"
        if let b64 = item.b64_json {
            let raw = b64.hasPrefix("data:") ? String(b64.split(separator: ",", maxSplits: 1).last ?? "") : b64
            guard let bytes = Data(base64Encoded: raw, options: .ignoreUnknownCharacters) else {
                throw ProviderError.badResponse("invalid base64 image")
            }
            return .data(bytes, mediaType: mediaType)
        }
        if let s = item.url, let url = URL(string: s) {
            if s.hasPrefix("data:"), let comma = s.firstIndex(of: ","),
               let bytes = Data(base64Encoded: String(s[s.index(after: comma)...])) {
                return .data(bytes, mediaType: mediaType)
            }
            return .url(url, mediaType: mediaType)
        }
        throw ProviderError.badResponse("image without data")
    }

    static func checkStatus(_ status: Int, data: Data) throws {
        guard !(200..<300).contains(status) else { return }
        let message = (try? JSONDecoder().decode(ErrorEnvelope.self, from: data))?.error?.message ?? ""
        throw mapError(status: status, message: message)
    }

    /// Maps an HTTP status and OpenRouter message to the pill's short message (design §9.2).
    public static func mapError(status: Int, message: String) -> ProviderError {
        switch status {
        case 401: .invalidKey
        case 402: .outOfCredits
        case 403: .forbidden(message)
        case 408: .timedOut(seconds: 0)
        case 429: .rateLimited
        case 502: .http(status: 502, message: "The model is down or returned an invalid response")
        case 503: .http(status: 503, message: "No provider is available for this model")
        default: .http(status: status, message: message)
        }
    }
}

// MARK: - Model catalog

public struct OpenRouterModel: Codable, Sendable, Equatable, Identifiable, Hashable {
    public struct Architecture: Codable, Sendable, Equatable, Hashable {
        public var input_modalities: [String]?
        public var output_modalities: [String]?

        public init(input_modalities: [String]? = nil, output_modalities: [String]? = nil) {
            self.input_modalities = input_modalities
            self.output_modalities = output_modalities
        }
    }
    public struct Reasoning: Codable, Sendable, Equatable, Hashable {
        public var supported_efforts: [String]?
    }

    public var id: String
    public var name: String?
    public var architecture: Architecture?
    public var reasoning: Reasoning?

    public init(id: String, name: String? = nil, outputModalities: [String]? = nil, supportedEfforts: [String]? = nil) {
        self.id = id
        self.name = name
        self.architecture = outputModalities.map { Architecture(input_modalities: nil, output_modalities: $0) }
        self.reasoning = supportedEfforts.map { Reasoning(supported_efforts: $0) }
    }

    public var displayName: String { name ?? id }

    public var supportsReasoning: Bool { reasoning != nil }

    public func produces(_ kind: ResultKind) -> Bool {
        guard let outputs = architecture?.output_modalities else { return kind == .text }
        return outputs.contains(kind.rawValue)
    }
}

public enum OpenRouterCatalog {
    struct ListResponse: Decodable { var data: [OpenRouterModel] }

    public static func parse(_ data: Data) throws -> [OpenRouterModel] {
        try JSONDecoder().decode(ListResponse.self, from: data).data
    }

    public static func filter(_ models: [OpenRouterModel], for kind: ResultKind) -> [OpenRouterModel] {
        models.filter { $0.produces(kind) }.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }
}

/// A day-long cache of the model list (design §9.2).
public struct CachedCatalog: Codable, Sendable {
    public var fetchedAt: Date
    public var textModels: [OpenRouterModel]
    public var imageModels: [OpenRouterModel]

    public init(fetchedAt: Date, textModels: [OpenRouterModel], imageModels: [OpenRouterModel]) {
        self.fetchedAt = fetchedAt
        self.textModels = textModels
        self.imageModels = imageModels
    }

    public func isFresh(now: Date = Date(), maxAge: TimeInterval = 86_400) -> Bool {
        now.timeIntervalSince(fetchedAt) < maxAge
    }
}

public struct OpenRouterKeyInfo: Decodable, Sendable, Equatable {
    public var label: String?
    public var limit: Double?
    public var limit_remaining: Double?
    public var usage: Double?
    public var is_free_tier: Bool?

    struct Envelope: Decodable { var data: OpenRouterKeyInfo }

    public static func parse(status: Int, data: Data) throws -> OpenRouterKeyInfo {
        try OpenRouterAPI.checkStatus(status, data: data)
        do { return try JSONDecoder().decode(Envelope.self, from: data).data }
        catch { throw ProviderError.badResponse("could not decode key info") }
    }
}
