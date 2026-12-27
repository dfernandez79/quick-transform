import Foundation

/// Where the OpenAI provider sends requests: OpenAI, or a server that speaks its
/// API, such as LiteLLM, Ollama or LM Studio (design §9.3, docs/adr/0003).
public struct OpenAIServer: Sendable, Equatable {
    public enum Invalid: Error, Equatable, LocalizedError {
        case notAnAddress, needsHTTPS

        public var errorDescription: String? {
            switch self {
            case .notAnAddress: "Enter a full address (e.g., https://litellm.example.com/v1)."
            case .needsHTTPS: "Use https. Only this Mac, .local names, and IP addresses can use http."
            }
        }
    }

    public static let openAI = OpenAIServer(checked: URL(string: "https://api.openai.com/v1")!)

    public let url: URL

    private init(checked url: URL) { self.url = url }

    /// From what the user typed. The same address always gives the same URL, because
    /// its key is stored under it.
    public init(_ text: String) throws(Invalid) {
        guard var parts = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { throw .notAnAddress }
        parts.scheme = scheme
        parts.host = host
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        guard let url = parts.url else { throw .notAnAddress }
        self.url = url
        guard scheme == "https" || isThisMac || isOnLocalNetwork else { throw .needsHTTPS }
    }

    var host: String { (url.host() ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "[]")) }

    /// OpenAI itself, which needs a key. Includes its regional addresses.
    public var isOpenAI: Bool { url.scheme == "https" && (host == "api.openai.com" || host.hasSuffix(".api.openai.com")) }

    var isThisMac: Bool { host == "localhost" || host == "::1" || (Self.isIPAddress(host) && host.hasPrefix("127.")) }

    var isOnLocalNetwork: Bool { !isThisMac && (host.hasSuffix(".local") || Self.isIPAddress(host)) }

    private static func isIPAddress(_ host: String) -> Bool {
        var v4 = in_addr(), v6 = in6_addr()
        return inet_pton(AF_INET, host, &v4) == 1 || inet_pton(AF_INET6, host, &v6) == 1
    }

    /// Completes "Text is sent to …".
    public var destination: String { isOpenAI ? "OpenAI" : isThisMac ? "a server on this Mac" : host }

    /// In error messages.
    var name: String { isThisMac ? "the server on this Mac" : destination }

    /// One key for each address, so a server never gets another server's key.
    public var keychainAccount: String { "openai-api-key \(url.absoluteString)" }

    private var hasVersion: Bool { url.lastPathComponent.wholeMatch(of: /v\d+/) != nil }

    /// The same address with `/v1`, or nil when it already has a version.
    var withVersion: OpenAIServer? { hasVersion ? nil : OpenAIServer(checked: url.appending(path: "v1")) }
}

/// Requests and errors of OpenAI's Chat Completions and Images APIs. Compatible
/// servers support these, and not always the newer Responses API. The answers have
/// the same shape as OpenRouter's.
enum OpenAIAPI {
    struct ChatBody: Encodable {
        var model: String
        var messages: [OpenRouterAPI.ChatBody.Message]
        var reasoning_effort: String?
        var temperature: Double?
        var max_completion_tokens: Int?
        var max_tokens: Int?
        var stream = false
    }

    struct ImageBody: Encodable {
        var model: String
        var prompt: String
        var n = 1
    }

    static func chatRequest(_ request: ModelRequest, server: OpenAIServer, apiKey: String?) throws -> URLRequest {
        // OpenAI replaced max_tokens, but some servers only know the old name.
        let body = ChatBody(model: request.model, messages: [.init(role: "user", content: request.prompt)],
                            reasoning_effort: request.effort?.rawValue, temperature: request.temperature,
                            max_completion_tokens: server.isOpenAI ? request.maxOutputTokens : nil,
                            max_tokens: server.isOpenAI ? nil : request.maxOutputTokens)
        return try OpenRouterAPI.makeRequest(url: server.url.appending(path: "chat/completions"), body: body, apiKey: apiKey, headers: [:])
    }

    static func imageRequest(_ request: ModelRequest, server: OpenAIServer, apiKey: String?) throws -> URLRequest {
        try OpenRouterAPI.makeRequest(url: server.url.appending(path: "images/generations"),
                                      body: ImageBody(model: request.model, prompt: request.prompt), apiKey: apiKey, headers: [:])
    }

    static func modelsRequest(server: OpenAIServer, apiKey: String?) -> URLRequest {
        var request = OpenRouterAPI.getRequest(server.url.appending(path: "models"), apiKey: apiKey, headers: [:])
        request.timeoutInterval = 10
        return request
    }

    static func mapError(_ error: ServerError, server: OpenAIServer, model: String?, sentKey: Bool) -> ProviderError {
        let message = error.message
        let isUnknownModel = error.code == "model_not_found"
            || (error.status == 404 && message.localizedCaseInsensitiveContains("model")) // Ollama
            || (error.status == 400 && message.localizedCaseInsensitiveContains("invalid model name")) // LiteLLM
        if let model, isUnknownModel { return .unknownModel(model, server: server.name) }
        switch error.status {
        case 300..<400: return .http(status: error.status, message: "The server redirects to another address")
        case 401: return server.isOpenAI ? .invalidKey("OpenAI") : .keyRefused(server: server.name, sentKey: sentKey)
        case 402: return .outOfCredits
        case 403: return .forbidden(server: server.name, message)
        case 429: return ["insufficient_quota", "credit_balance_exhausted"].contains(error.code) ? .outOfCredits : .rateLimited
        default: return .http(status: error.status, message: message)
        }
    }
}

public enum OpenAICatalog {
    /// OpenAI's list has only names, so the models that can't answer are told by them.
    /// The last group works only with the Responses API.
    private static let notText = ["image", "dall-e", "sora", "whisper", "tts", "transcribe", "realtime", "audio", "embedding", "moderation",
                                  "babbage", "davinci", "instruct",
                                  "codex", "deep-research", "computer-use"]

    static func isText(_ id: String) -> Bool {
        !notText.contains(where: id.contains) && id.firstMatch(of: /-pro(-\d|$)/) == nil
    }

    static func isImage(_ id: String) -> Bool { id.contains("image") || id.contains("dall-e") }

    /// Another server can call its models anything, so nothing is hidden.
    static func catalog(_ models: [OpenRouterModel], server: OpenAIServer, now: Date = Date()) -> CachedCatalog {
        let ids = models.map(\.id)
        return CachedCatalog(fetchedAt: now,
                             textModels: ids.filter { !server.isOpenAI || isText($0) }.map { OpenRouterModel(id: $0) },
                             imageModels: ids.filter { !server.isOpenAI || isImage($0) }.map { OpenRouterModel(id: $0, outputModalities: ["image"]) })
    }
}

/// OpenAI, or a compatible server, over URLSession (design §9.3).
public struct OpenAIProvider: ModelProvider {
    public let id: ProviderID = .openAI
    let server: OpenAIServer
    /// Read at request time only (design §11).
    let apiKey: @Sendable () -> String?

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    public init(server: OpenAIServer, apiKey: @escaping @Sendable () -> String?) {
        self.server = server
        self.apiKey = apiKey
    }

    public func availability() async -> ProviderAvailability {
        server.isOpenAI && apiKey() == nil ? .unavailable("Add an OpenAI key in Settings") : .ready
    }

    public func run(_ request: ModelRequest) async throws -> ModelResult {
        let key = try key()
        let mapError = { OpenAIAPI.mapError($0, server: server, model: request.model, sentKey: key != nil) }
        switch request.resultKind {
        case .text:
            let (data, status) = try await send(OpenAIAPI.chatRequest(request, server: server, apiKey: key))
            return .text(try OpenRouterAPI.parseChat(status: status, data: data, mapError: mapError))
        case .image:
            let (data, status) = try await send(OpenAIAPI.imageRequest(request, server: server, apiKey: key))
            switch try OpenRouterAPI.parseImage(status: status, data: data, mapError: mapError) {
            case .data(let bytes, let type):
                return .image(bytes, mediaType: type)
            case .url(let url, let type):
                guard url.scheme == "https" else { throw ProviderError.badResponse("image address without https") }
                // Without the key: the image can be on any server.
                let (bytes, response) = try await Self.session.data(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw ProviderError.badResponse("image download failed") }
                return .image(bytes, mediaType: type)
            }
        }
    }

    /// The server's models. Also tells whether the address and the key work.
    public func models() async throws -> CachedCatalog {
        let key = try key()
        let (data, status) = try await send(OpenAIAPI.modelsRequest(server: server, apiKey: key))
        try OpenRouterAPI.checkStatus(status, data: data) { OpenAIAPI.mapError($0, server: server, model: nil, sentKey: key != nil) }
        do { return OpenAICatalog.catalog(try OpenRouterCatalog.parse(data), server: server) }
        catch { throw ProviderError.badResponse("could not decode the model list") }
    }

    /// Adds the `/v1` that is easy to forget, if the server answers there. The error
    /// is why it couldn't check.
    public static func findVersion(of server: OpenAIServer, apiKey: @Sendable (OpenAIServer) -> String?) async -> (OpenAIServer, ProviderError?) {
        guard let versioned = server.withVersion else { return (server, nil) }
        let key = apiKey(versioned)
        do {
            let (data, status) = try await OpenAIProvider(server: versioned) { nil }.send(OpenAIAPI.modelsRequest(server: versioned, apiKey: key))
            let isJSON = (try? JSONSerialization.jsonObject(with: data)) != nil
            let answers = status == 200 ? (try? OpenRouterCatalog.parse(data)) != nil : [401, 403].contains(status) && isJSON
            return (answers ? versioned : server, nil)
        } catch {
            return (server, error as? ProviderError)
        }
    }

    private func key() throws -> String? {
        let key = apiKey()
        if key == nil, server.isOpenAI { throw ProviderError.missingAPIKey("OpenAI") }
        return key
    }

    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await Self.session.data(for: request, delegate: SameServerOnly())
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw ProviderError.timedOut(seconds: Int(request.timeoutInterval))
            // macOS also says "no internet" when the app may not use the local network.
            case .notConnectedToInternet where server.isOnLocalNetwork: throw ProviderError.unreachable(server: server.name, localNetwork: true)
            case .notConnectedToInternet where !server.isThisMac: throw ProviderError.network("No internet connection")
            case .notConnectedToInternet, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
                throw ProviderError.unreachable(server: server.name, localNetwork: false)
            default: throw ProviderError.network(error.localizedDescription)
            }
        }
    }

    /// Follows no redirect to another server, which would get the text and the key.
    private final class SameServerOnly: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            let from = response.url, to = request.url
            return from?.scheme == to?.scheme && from?.host() == to?.host() && from?.port == to?.port ? request : nil
        }
    }
}
