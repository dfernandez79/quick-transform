import Foundation
import FoundationModels
import QuickTransformCore

/// Apple Foundation Models, on device (design §9.1). A new session per run.
struct AppleFMProvider: ModelProvider {
    let id: ProviderID = .appleOnDevice

    static func availabilityReason() -> ProviderAvailability {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .ready
        case .unavailable(.deviceNotEligible):
            return .unavailable("Apple Intelligence isn’t supported on this Mac.")
        case .unavailable(.appleIntelligenceNotEnabled):
            return .unavailable("Enable Apple Intelligence in System Settings.")
        case .unavailable(.modelNotReady):
            return .unavailable("The on-device model is still downloading")
        case .unavailable:
            return .unavailable("The on-device model is unavailable")
        }
    }

    func availability() async -> ProviderAvailability { Self.availabilityReason() }

    func run(_ request: ModelRequest) async throws -> ModelResult {
        if request.resultKind == .image {
            throw ProviderError.unsupported("The on-device model returns text only")
        }
        if case .unavailable(let reason) = Self.availabilityReason() {
            throw ProviderError.unavailable(reason)
        }
        let model = SystemLanguageModel.default
        let contextSize = model.contextSize

        var measured: Int?
        if #available(macOS 26.4, *) {
            measured = try? await model.tokenCount(for: request.prompt)
        }
        guard TokenEstimator.fits(prompt: request.prompt,
                                  maxOutputTokens: request.maxOutputTokens, contextSize: contextSize,
                                  measuredInputTokens: measured) else {
            throw ProviderError.inputTooLong
        }

        // The whole prompt goes in one message. With the instructions sent
        // apart and the selection alone as the message, the model answered
        // selected questions instead of transforming them (design §9.1).
        let session = LanguageModelSession(model: model)
        let options = GenerationOptions(temperature: request.temperature, maximumResponseTokens: request.maxOutputTokens)
        do {
            let response = try await session.respond(to: request.prompt, options: options)
            try Task.checkCancellation()
            return .text(response.content)
        } catch let error as CancellationError {
            throw error
        } catch {
            throw Self.map(error)
        }
    }

    static func map(_ error: any Error) -> ProviderError {
        if #available(macOS 27, *), let e = error as? LanguageModelError {
            switch e {
            case .contextSizeExceeded: return .inputTooLong
            case .rateLimited: return .rateLimited
            default: return .modelError(e.localizedDescription)
            }
        }
        if let e = error as? LanguageModelSession.GenerationError {
            if case .exceededContextWindowSize = e { return .inputTooLong }
            return .modelError(e.localizedDescription)
        }
        return .modelError(error.localizedDescription)
    }
}
