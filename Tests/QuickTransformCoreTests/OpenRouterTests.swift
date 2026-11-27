import Foundation
import Testing
@testable import QuickTransformCore

func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

func bodyJSON(_ request: URLRequest) throws -> [String: Any] {
    let data = try #require(request.httpBody)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}

@Suite("OpenRouter request encoding")
struct OpenRouterRequestTests {
    let base = ModelRequest(model: "openai/gpt-5-mini", instructions: "Be brief.", prompt: "Hello", effort: .low, temperature: 0.2, maxOutputTokens: 300)

    @Test func chatRequestShape() throws {
        let r = try OpenRouterAPI.chatRequest(base, apiKey: "sk-test")
        #expect(r.url?.absoluteString == "https://openrouter.ai/api/v1/chat/completions")
        #expect(r.httpMethod == "POST")
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
        #expect(r.value(forHTTPHeaderField: "X-OpenRouter-Title") == "Quick Transform")
        let body = try bodyJSON(r)
        #expect(body["model"] as? String == "openai/gpt-5-mini")
        #expect((body["reasoning"] as? [String: Any])?["effort"] as? String == "low")
        #expect(body["temperature"] as? Double == 0.2)
        #expect(body["max_tokens"] as? Int == 300)
        #expect(body["stream"] as? Bool == false)
        let messages = try #require(body["messages"] as? [[String: String]])
        #expect(messages == [["role": "system", "content": "Be brief."], ["role": "user", "content": "Hello"]])
    }

    @Test func reasoningOmittedWhenNilOrUnsupported() throws {
        var req = base
        req.effort = nil
        #expect(try bodyJSON(OpenRouterAPI.chatRequest(req, apiKey: "k"))["reasoning"] == nil)
        #expect(try bodyJSON(OpenRouterAPI.chatRequest(base, apiKey: "k", supportsReasoning: false))["reasoning"] == nil)
        #expect(try bodyJSON(OpenRouterAPI.chatRequest(base, apiKey: "k", supportsReasoning: true))["reasoning"] != nil)
    }

    @Test func optionalFieldsAreOmitted() throws {
        let body = try bodyJSON(OpenRouterAPI.chatRequest(ModelRequest(model: "m", prompt: "p"), apiKey: "k"))
        #expect(body["temperature"] == nil)
        #expect(body["max_tokens"] == nil)
        #expect((body["messages"] as? [Any])?.count == 1)
    }

    @Test func imageRequestUsesImagesEndpoint() throws {
        let r = try OpenRouterAPI.imageRequest(ModelRequest(model: "google/gemini-image", instructions: "Flat style.", prompt: "A cat", resultKind: .image), apiKey: "k")
        #expect(r.url?.absoluteString == "https://openrouter.ai/api/v1/images")
        let body = try bodyJSON(r)
        #expect(body["prompt"] as? String == "Flat style.\n\nA cat")
        #expect(body["response_format"] as? String == "b64_json")
        #expect(body["n"] as? Int == 1)
    }
}

@Suite("OpenRouter response decoding")
struct OpenRouterResponseTests {
    @Test func textContent() throws {
        #expect(try OpenRouterAPI.parseChat(status: 200, data: fixture("chat_text")) == "Hello, world.")
    }

    @Test func contentParts() throws {
        #expect(try OpenRouterAPI.parseChat(status: 200, data: fixture("chat_parts")) == "Part one. Part two.")
    }

    @Test func emptyContentAfterLengthExplainsBudget() throws {
        do {
            _ = try OpenRouterAPI.parseChat(status: 200, data: fixture("chat_length_empty"))
            Issue.record("expected error")
        } catch let ProviderError.modelError(message) {
            #expect(message.contains("token budget"))
        }
    }

    @Test func errorInsideHTTP200() throws {
        #expect(throws: ProviderError.http(status: 502, message: "The model is down or returned an invalid response")) {
            try OpenRouterAPI.parseChat(status: 200, data: fixture("chat_error_200"))
        }
    }

    @Test(arguments: [("error_401", 401, ProviderError.invalidKey), ("error_402", 402, .outOfCredits), ("error_429", 429, .rateLimited)])
    func statusMapping(name: String, status: Int, expected: ProviderError) throws {
        #expect(throws: expected) { try OpenRouterAPI.parseChat(status: status, data: fixture(name)) }
        #expect(expected.errorDescription != nil)
    }

    @Test func pillMessagesMatchDesign() {
        #expect(ProviderError.invalidKey.errorDescription == "Invalid OpenRouter key")
        #expect(ProviderError.outOfCredits.errorDescription == "Out of credits")
        #expect(ProviderError.rateLimited.errorDescription == "Rate limited")
        #expect(ProviderError.timedOut(seconds: 60).errorDescription == "Timed out after 60 s")
    }

    @Test func nonJSONErrorBody() {
        #expect(throws: ProviderError.http(status: 500, message: "")) {
            try OpenRouterAPI.parseChat(status: 500, data: Data("<html>".utf8))
        }
    }

    @Test func imageBase64() throws {
        let payload = try OpenRouterAPI.parseImage(status: 200, data: fixture("image_b64"))
        guard case .data(let bytes, let type) = payload else { Issue.record("expected data"); return }
        #expect(type == "image/png")
        #expect(bytes.prefix(4) == Data([0x89, 0x50, 0x4E, 0x47]))
    }

    @Test func imageURL() throws {
        let payload = try OpenRouterAPI.parseImage(status: 200, data: fixture("image_url"))
        #expect(payload == .url(URL(string: "https://example.com/signed/image.png")!, mediaType: "image/png"))
    }

    @Test func imageDataURLInB64Field() throws {
        let json = #"{ "data": [ { "b64_json": "data:image/png;base64,iVBORw0KGgo=" } ] }"#
        guard case .data(let bytes, _) = try OpenRouterAPI.parseImage(status: 200, data: Data(json.utf8)) else {
            Issue.record("expected data"); return
        }
        #expect(bytes.count == 8)
    }

    @Test func modelCatalogFiltering() throws {
        let models = try OpenRouterCatalog.parse(fixture("models"))
        #expect(models.count == 4)
        let text = OpenRouterCatalog.filter(models, for: .text).map(\.id)
        #expect(text == ["anthropic/claude-sonnet", "google/gemini-image", "meta-llama/llama-4", "openai/gpt-5-mini"])
        #expect(OpenRouterCatalog.filter(models, for: .image).map(\.id) == ["google/gemini-image"])
        #expect(models.first?.supportsReasoning == true)
        #expect(models[1].supportsReasoning == false)
    }

    @Test func catalogFreshness() {
        let c = CachedCatalog(fetchedAt: Date(timeIntervalSince1970: 0), textModels: [], imageModels: [])
        #expect(c.isFresh(now: Date(timeIntervalSince1970: 3600)))
        #expect(!c.isFresh(now: Date(timeIntervalSince1970: 90_000)))
    }

    @Test func keyInfo() throws {
        let info = try OpenRouterKeyInfo.parse(status: 200, data: fixture("key"))
        #expect(info.limit_remaining == 7.5)
        #expect(throws: ProviderError.invalidKey) { try OpenRouterKeyInfo.parse(status: 401, data: fixture("error_401")) }
    }
}
