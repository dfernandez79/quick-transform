import Foundation

public enum ValidationIssue: Equatable, Sendable, CustomStringConvertible {
    case emptyName
    case unknownPlaceholder(String)
    /// The template uses a context placeholder whose context option is off.
    case placeholderNeedsContext(Placeholder)
    case imageWithReplace
    case imageOnDevice
    case missingModel
    case missingOpenRouterKey
    case invalidTimeout
    case shellNotSupported

    public var isError: Bool {
        switch self {
        // Image + replace is forced to clipboard at run time, so it is a warning.
        case .imageWithReplace, .placeholderNeedsContext: false
        default: true
        }
    }

    public var description: String {
        switch self {
        case .emptyName: "The command needs a name."
        case .unknownPlaceholder(let name): "Unknown placeholder {{\(name)}}."
        case .placeholderNeedsContext(let p): "{{\(p.rawValue)}} is empty unless \"\(p.label)\" context is turned on."
        case .imageWithReplace: "Image results can't replace text. They will be copied to the clipboard."
        case .imageOnDevice: "The on-device model returns text only. Choose an OpenRouter image model."
        case .missingModel: "Choose an OpenRouter model."
        case .missingOpenRouterKey: "Add an OpenRouter API key in Settings → Providers."
        case .invalidTimeout: "Timeout must be between 1 and 600 seconds."
        case .shellNotSupported: "Shell commands are not supported in this version."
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
        case .shell:
            issues.append(.shellNotSupported)
        case .prompt(let prompt):
            for name in TemplateRenderer.unknownPlaceholders(in: prompt.template) {
                issues.append(.unknownPlaceholder(name))
            }
            var seen = Set<Placeholder>()
            for name in TemplateRenderer.placeholderNames(in: prompt.template) {
                guard let p = Placeholder(rawValue: name), !p.isEnabled(by: prompt.context), seen.insert(p).inserted else { continue }
                issues.append(.placeholderNeedsContext(p))
            }
            if prompt.resultKind == .image {
                if command.output == .replace { issues.append(.imageWithReplace) }
                if prompt.provider == .appleOnDevice { issues.append(.imageOnDevice) }
            }
            if prompt.provider == .openRouter {
                if prompt.model.trimmingCharacters(in: .whitespaces).isEmpty { issues.append(.missingModel) }
                if !hasOpenRouterKey { issues.append(.missingOpenRouterKey) }
            }
        }
        return issues
    }

    public static func errors(_ command: Command, hasOpenRouterKey: Bool) -> [ValidationIssue] {
        validate(command, hasOpenRouterKey: hasOpenRouterKey).filter(\.isError)
    }
}
