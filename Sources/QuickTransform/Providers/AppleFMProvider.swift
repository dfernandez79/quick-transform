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
            return .unavailable("This Mac can't run Apple Intelligence")
        case .unavailable(.appleIntelligenceNotEnabled):
            return .unavailable("Turn on Apple Intelligence in System Settings")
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
            let combined = request.instructions.isEmpty ? request.prompt : request.instructions + "\n\n" + request.prompt
            measured = try? await model.tokenCount(for: combined)
        }
        guard TokenEstimator.fits(instructions: request.instructions, prompt: request.prompt,
                                  maxOutputTokens: request.maxOutputTokens, contextSize: contextSize,
                                  measuredInputTokens: measured) else {
            throw ProviderError.inputTooLong
        }

        let session = LanguageModelSession(model: model, instructions: request.instructions.isEmpty ? nil : request.instructions)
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
