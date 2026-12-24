import Foundation

public enum ValidationIssue: Equatable, Sendable, CustomStringConvertible {
    case emptyName
    case unknownPlaceholder(String)
    case imageOnDevice
    case missingModel
    case missingOpenRouterKey
    case invalidTimeout
    /// The script uses something its switches don't allow.
    case permissionOff(Permission)
    case invalidHost(String)
    /// A script runs a command by a name that no command has.
    case unknownCommand(String)

    public var description: String {
        switch self {
        case .emptyName: "The command needs a name."
        case .unknownPlaceholder(let name): "Unknown placeholder {{\(name)}}."
        case .imageOnDevice: "The on-device model returns text only. Choose an OpenRouter image model."
        case .missingModel: "Choose an OpenRouter model."
        case .missingOpenRouterKey: "Add an OpenRouter API key in Settings → Providers."
        case .invalidTimeout: "Timeout must be between 1 and 600 seconds."
        case .permissionOff(let permission): "The script uses something that is off. Turn on “\(permission.label)” in Behavior."
        case .unknownCommand(let name): "The script runs “\(name)”, but no command has that name."
        case .invalidHost(let host): "“\(host)” isn't a host name. Write it like api.example.com."
        }
    }
}

public enum CommandValidator {
    public static func validate(_ command: Command, hasOpenRouterKey: Bool, commandNames: Set<String>? = nil) -> [ValidationIssue] {
        var issues: [ValidationIssue] = []
        if command.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(.emptyName)
        }
        if !(1...600).contains(command.timeoutSeconds) {
            issues.append(.invalidTimeout)
        }
        switch command.action {
        case .script(let script):
            let off = ScriptSyntax.usedPermissions(script.script).subtracting(script.permissions)
            issues += Permission.allCases.filter(off.contains).map { .permissionOff($0) }
            if let commandNames, script.permissions.contains(.commands) {
                issues += ScriptSyntax.commandNames(script.script).filter { !commandNames.contains($0) }.map { .unknownCommand($0) }
            }
            if script.permissions.contains(.network) {
                issues += script.hosts.filter { !ScriptHosts.isValid($0) }.map { .invalidHost($0) }
            }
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
