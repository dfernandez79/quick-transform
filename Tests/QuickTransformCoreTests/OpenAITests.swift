import FakeServer
import Foundation
import Testing
@testable import QuickTransformCore

@Suite("OpenAI base URL")
struct OpenAIServerTests {
    @Test(arguments: [
        ("https://api.openai.com/v1", "https://api.openai.com/v1", "OpenAI"),
        (" HTTPS://LiteLLM.Example.com/v1// ", "https://litellm.example.com/v1", "litellm.example.com"),
        ("http://localhost:11434/v1", "http://localhost:11434/v1", "a server on this Mac"),
        ("http://127.0.0.1:4000", "http://127.0.0.1:4000", "a server on this Mac"),
        ("http://[::1]:4000/", "http://[::1]:4000", "a server on this Mac"),
        ("http://studio.local:1234/v1", "http://studio.local:1234/v1", "studio.local"),
        ("http://192.168.1.5/v1", "http://192.168.1.5/v1", "192.168.1.5"),
        ("https://api.openai.com.example.com", "https://api.openai.com.example.com", "api.openai.com.example.com"),
    ])
    func accepted(text: String, url: String, destination: String) throws {
        let server = try OpenAIServer(text)
        #expect(server.url.absoluteString == url)
        #expect(server.destination == destination)
        #expect(server.isOpenAI == (destination == "OpenAI"))
    }

    @Test(arguments: ["", "litellm.example.com", "localhost:11434", "ftp://a.com", "https://", "https://user:pass@a.com", "https://a.com/v1?key=1", "https://a.com#x"])
    func notAnAddress(_ text: String) {
        #expect(throws: OpenAIServer.Invalid.notAnAddress) { try OpenAIServer(text) }
    }

    @Test(arguments: ["http://api.openai.com/v1", "http://litellm.example.com", "http://127.example.com", "http://localhost.example.com", "http://local"])
    func plainHTTPOnlyNearby(_ text: String) {
        #expect(throws: OpenAIServer.Invalid.needsHTTPS) { try OpenAIServer(text) }
    }

    @Test func eachAddressHasItsKey() throws {
        #expect(OpenAIServer.openAI.keychainAccount == "openai-api-key https://api.openai.com/v1")
        #expect(try OpenAIServer("http://localhost:1").keychainAccount != OpenAIServer("http://localhost:2").keychainAccount)
    }
}

@Suite("OpenAI requests")
struct OpenAIProviderTests {
    static let answer = FakeServer.Response(#"{"choices":[{"message":{"content":"Hi"},"finish_reason":"stop"}]}"#)

    static func provider(_ fake: FakeServer, path: String = "/v1", key: String? = nil) throws -> OpenAIProvider {
        OpenAIProvider(server: try OpenAIServer("http://127.0.0.1:\(fake.port)\(path)")) { key }
    }

    @Test func text() async throws {
        let fake = try await FakeServer { _ in Self.answer }
        let request = ModelRequest(model: "m", prompt: "p", effort: .high, temperature: 0.5, maxOutputTokens: 9)
        #expect(try await Self.provider(fake, key: "k").run(request) == .text("Hi"))
        let sent = try #require(fake.requests.first)
        #expect(sent.method == "POST" && sent.path == "/v1/chat/completions")
        #expect(sent.headers["authorization"] == "Bearer k")
        #expect(sent.headers["x-title"] == nil)
        #expect(Set(sent.json.keys) == ["model", "messages", "reasoning_effort", "temperature", "max_tokens", "stream"])
        #expect(sent.json["reasoning_effort"] as? String == "high")

        // With nothing set, nothing is sent: no key and only what is needed.
        _ = try await Self.provider(fake).run(ModelRequest(model: "m", prompt: "p"))
        #expect(fake.requests[1].headers["authorization"] == nil)
        #expect(Set(fake.requests[1].json.keys) == ["model", "messages", "stream"])
    }

    @Test func openAINeedsAKeyAndTheNewName() async throws {
        let provider = OpenAIProvider(server: .openAI) { nil }
        await #expect(throws: ProviderError.missingAPIKey("OpenAI")) { try await provider.run(ModelRequest(model: "m", prompt: "p")) }
        let body = try bodyJSON(OpenAIAPI.chatRequest(ModelRequest(model: "m", prompt: "p", maxOutputTokens: 9), server: .openAI, apiKey: "k"))
        #expect(body["max_completion_tokens"] as? Int == 9 && body["max_tokens"] == nil)
    }

    @Test func image() async throws {
        let fake = try await FakeServer { _ in .init(#"{"data":[{"b64_json":"iVBORw0KGgo="}]}"#) }
        guard case .image(let data, _) = try await Self.provider(fake).run(ModelRequest(model: "m", prompt: "p", resultKind: .image)) else {
            Issue.record("expected an image"); return
        }
        #expect(data.count == 8)
        #expect(fake.requests.first?.path == "/v1/images/generations")
        #expect(fake.requests.first.map { Set($0.json.keys) } == ["model", "prompt", "n"])
    }

    @Test(arguments: [
        (401, #"{"error":{"message":"bad","code":"invalid_api_key"}}"#, ProviderError.keyRefused(server: "the server on this Mac", sentKey: true)),
        (404, #"{"error":{"message":"model 'm' not found","type":"not_found_error","param":null,"code":null}}"#, .unknownModel("m", server: "the server on this Mac")),
        (400, #"{"error":{"message":"Invalid model name passed in model=m","code":"400"}}"#, .unknownModel("m", server: "the server on this Mac")),
        (404, "not found", .http(status: 404, message: "")),
        (400, #"{"error":{"message":"Unsupported value: 'max'","code":"unsupported_value"}}"#, .http(status: 400, message: "Unsupported value: 'max'")),
        (429, #"{"error":{"message":"x","code":"insufficient_quota"}}"#, .outOfCredits),
        (429, #"{"error":{"message":"x","code":"rate_limit_exceeded"}}"#, .rateLimited),
        (500, #"{"error":"it broke"}"#, .http(status: 500, message: "it broke")),
    ])
    func errors(status: Int, body: String, expected: ProviderError) async throws {
        let fake = try await FakeServer { _ in .init(status, body) }
        await #expect(throws: expected) { try await Self.provider(fake, key: "k").run(ModelRequest(model: "m", prompt: "p")) }
    }

    @Test func keyMessages() {
        let refused = OpenAIAPI.mapError(ServerError(status: 401), server: .openAI, model: "m", sentKey: true)
        #expect(refused.localizedDescription == "Invalid OpenAI key")
        #expect(ProviderError.keyRefused(server: "a.com", sentKey: false).localizedDescription == "Add a key for a.com in Settings")
    }

    @Test func neverFollowsToAnotherServer() async throws {
        let other = try await FakeServer { _ in Self.answer }
        let port = other.port
        let fake = try await FakeServer { $0.path == "/v1/chat/completions" ? .init(307, "", headers: ["Location": "http://127.0.0.1:\(port)/"]) : Self.answer }
        await #expect(throws: ProviderError.http(status: 307, message: "The server redirects to another address")) {
            try await Self.provider(fake, key: "k").run(ModelRequest(model: "m", prompt: "p"))
        }
        #expect(other.requests.isEmpty)
    }

    @Test func noServer() async throws {
        let provider = OpenAIProvider(server: try OpenAIServer("http://127.0.0.1:1/v1")) { nil }
        await #expect(throws: ProviderError.unreachable(server: "the server on this Mac", localNetwork: false)) {
            try await provider.run(ModelRequest(model: "m", prompt: "p"))
        }
    }

    @Test func addsTheMissingVersion() async throws {
        let list = #"{"object":"list","data":[{"id":"m","object":"model"}]}"#
        for (path, answer, expected) in [("", (200, list), "/v1"), ("/", (401, #"{"error":{}}"#), "/v1"), ("", (404, ""), ""),
                                         ("", (200, "<html>"), ""), ("/api", (200, list), "/api/v1"), ("/v1", (404, ""), "/v1")] {
            let fake = try await FakeServer { _ in .init(answer.0, answer.1) }
            let typed = try OpenAIServer("http://127.0.0.1:\(fake.port)\(path)")
            let (found, error) = await OpenAIProvider.findVersion(of: typed) { _ in nil }
            #expect(found.url.absoluteString == "http://127.0.0.1:\(fake.port)\(expected)", "\(path) \(answer)")
            #expect(error == nil)
        }
        let off = await OpenAIProvider.findVersion(of: try OpenAIServer("http://127.0.0.1:1")) { _ in nil }
        #expect(off.0.url.absoluteString == "http://127.0.0.1:1" && off.1 != nil)
    }

    @Test func modelLists() async throws {
        let ids = ["gpt-5.5", "gpt-5.5-pro", "o3-pro-2025-06-10", "gpt-image-2", "tts-1", "text-embedding-3-small", "gpt-realtime", "gpt-5-codex", "gpt-5-mini"]
        let hidden = OpenAICatalog.catalog(ids.map { OpenRouterModel(id: $0) }, server: .openAI)
        #expect(hidden.textModels.map(\.id) == ["gpt-5.5", "gpt-5-mini"])
        #expect(OpenRouterCatalog.filter(hidden.imageModels, for: .image).map(\.id) == ["gpt-image-2"])
        let fake = try await FakeServer { _ in .init(#"{"data":[{"id":"tts-1"},{"id":"flux"}]}"#) }
        let all = try await Self.provider(fake).models()
        #expect(OpenRouterCatalog.filter(all.textModels, for: .text).count == 2)
        #expect(OpenRouterCatalog.filter(all.imageModels, for: .image).count == 2)
        #expect(fake.requests.first?.path == "/v1/models")
    }

    @Test func savedInCommands() throws {
        let action = PromptAction(provider: .openAI, model: "gpt-5.5")
        #expect(try JSONDecoder().decode(PromptAction.self, from: JSONEncoder().encode(action)) == action)
        let command = Command(name: "c", action: .prompt(action))
        #expect(CommandValidator.validate(command, missingKeys: [.openAI]) == [.missingKey(.openAI)])
        #expect(CommandValidator.validate(command, missingKeys: [.openRouter]).isEmpty)
    }
}
