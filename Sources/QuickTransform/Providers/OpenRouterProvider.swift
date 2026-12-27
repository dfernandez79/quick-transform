import Foundation
import QuickTransformCore

/// OpenRouter over URLSession (design §9.2). `URLSession.data(for:)` cancels
/// the request when the surrounding task is cancelled.
struct OpenRouterProvider: ModelProvider {
    /// Doesn't cache: the model list has its own file, and answers aren't repeated.
    static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    let id: ProviderID = .openRouter
    /// Read at request time only (design §11).
    var apiKey: @Sendable () -> String?
    /// From the cached catalog; nil when unknown.
    var supportsReasoning: @Sendable (String) -> Bool?
    var session: URLSession = Self.defaultSession

    func availability() async -> ProviderAvailability {
        apiKey() == nil ? .unavailable("Add an OpenRouter key in Settings") : .ready
    }

    func run(_ request: ModelRequest) async throws -> ModelResult {
        guard let key = apiKey() else { throw ProviderError.missingAPIKey("OpenRouter") }
        switch request.resultKind {
        case .text:
            let urlRequest = try OpenRouterAPI.chatRequest(request, apiKey: key, supportsReasoning: supportsReasoning(request.model))
            let (data, status) = try await send(urlRequest)
            return .text(try OpenRouterAPI.parseChat(status: status, data: data))
        case .image:
            let urlRequest = try OpenRouterAPI.imageRequest(request, apiKey: key)
            let (data, status) = try await send(urlRequest)
            switch try OpenRouterAPI.parseImage(status: status, data: data) {
            case .data(let bytes, let type):
                return .image(bytes, mediaType: type)
            case .url(let url, let type):
                let (bytes, imgStatus) = try await send(URLRequest(url: url))
                guard (200..<300).contains(imgStatus) else { throw ProviderError.http(status: imgStatus, message: "Image download failed") }
                return .image(bytes, mediaType: type)
            }
        }
    }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let error as URLError {
            switch error.code {
            case .cancelled: throw CancellationError()
            case .timedOut: throw ProviderError.timedOut(seconds: Int(request.timeoutInterval))
            case .notConnectedToInternet, .networkConnectionLost: throw ProviderError.network("No internet connection")
            default: throw ProviderError.network(error.localizedDescription)
            }
        }
    }

    // MARK: Catalog and key

    static func fetchCatalog(apiKey: String?, session: URLSession = defaultSession) async throws -> CachedCatalog {
        async let text = fetchModels(OpenRouterAPI.modelsURL, apiKey: apiKey, session: session)
        async let images = fetchModels(OpenRouterAPI.imageModelsURL, apiKey: apiKey, session: session)
        let textModels = try await text
        let imageModels = (try? await images) ?? textModels.filter { $0.produces(.image) }
        return CachedCatalog(fetchedAt: Date(), textModels: textModels,
                             imageModels: imageModels.map { m in
                                 var m = m
                                 if m.architecture?.output_modalities == nil {
                                     m.architecture = .init(input_modalities: nil, output_modalities: ["image"])
                                 }
                                 return m
                             })
    }

    private static func fetchModels(_ url: URL, apiKey: String?, session: URLSession) async throws -> [OpenRouterModel] {
        let (data, response) = try await session.data(for: OpenRouterAPI.getRequest(url, apiKey: apiKey))
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw OpenRouterAPI.mapError(ServerError(status: status)) }
        return try OpenRouterCatalog.parse(data)
    }

    static func verifyKey(_ key: String, session: URLSession = defaultSession) async throws -> OpenRouterKeyInfo {
        let (data, response) = try await session.data(for: OpenRouterAPI.getRequest(OpenRouterAPI.keyURL, apiKey: key))
        return try OpenRouterKeyInfo.parse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data)
    }
}
