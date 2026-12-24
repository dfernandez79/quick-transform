import Foundation

public enum ValidationIssue: Equatable, Sendable, CustomStringConvertible {
    case emptyName
    case unknownPlaceholder(String)
    case imageOnDevice
    case missingModel
    case missingOpenRouterKey
    case invalidTimeout

    public var description: String {
        switch self {
        case .emptyName: "The command needs a name."
        case .unknownPlaceholder(let name): "Unknown placeholder {{\(name)}}."
        case .imageOnDevice: "The on-device model returns text only. Choose an OpenRouter image model."
        case .missingModel: "Choose an OpenRouter model."
        case .missingOpenRouterKey: "Add an OpenRouter API key in Settings → Providers."
        case .invalidTimeout: "Timeout must be between 1 and 600 seconds."
        }
    }
}

public enum CommandValidator {
    public static func validate(_ command: Command, hasOpenRouterKey: Bool) -> [ValidationIssue] {
        var issues: [ValidationIssue] = []
        if command.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(.emptyName)
        }
        if !(1...600).contains(command.timeoutSeconds) {
            issues.append(.invalidTimeout)
        }
        switch command.action {
        case .script:
            break
        case .prompt(let prompt):
            for name in TemplateRenderer.unknownPlaceholders(in: prompt.prompt) {
                issues.append(.unknownPlaceholder(name))
            }
            if prompt.resultKind == .image, prompt.provider == .appleOnDevice {
                issues.append(.imageOnDevice)
            }
            if prompt.provider == .openRouter {
                if prompt.model.trimmingCharacters(in: .whitespaces).isEmpty { issues.append(.missingModel) }
                if !hasOpenRouterKey { issues.append(.missingOpenRouterKey) }
            }
        }
        return issues
    }
}
