import Foundation

/// Something a script may read or use (design §7.3). The raw values are what
/// config.json holds, and the order is the one the editor shows.
public enum Permission: String, Codable, Sendable, CaseIterable {
    // Context
    case app
    case url
    case clipboard
    case surroundingText
    // Tools
    case models
    case commands
    case network
    case shell

    public var isTool: Bool { !toolNames.isEmpty }

    /// The properties of `input` it fills in.
    public var inputNames: [String] {
        switch self {
        case .app: ["app", "windowTitle"]
        case .url: ["url"]
        case .clipboard: ["clipboard"]
        case .surroundingText: ["before", "after"]
        case .models, .commands, .network, .shell: []
        }
    }

    /// The functions of `tools` it turns on.
    public var toolNames: [String] {
        switch self {
        case .models: ["generateText", "generateImage"]
        case .commands: ["runCommand"]
        case .network: ["fetch"]
        case .shell: ["shell"]
        case .app, .url, .clipboard, .surroundingText: []
        }
    }

    /// As a script writes them: "input.url", "tools.shell".
    public var names: [String] { inputNames.map { "input.\($0)" } + toolNames.map { "tools.\($0)" } }

    /// Its switch in the Behavior tab.
    public var label: String {
        switch self {
        case .app: "App and window title"
        case .url: "Page URL"
        case .clipboard: "Clipboard"
        case .surroundingText: "Text around the selection"
        case .models: "Ask AI models"
        case .commands: "Run other commands"
        case .network: "Fetch from the network"
        case .shell: "Run shell commands"
        }
    }

    /// The error when a script uses it while it is off.
    public var offMessage: String { "This script needs “\(label)”. Turn it on in Behavior." }
}

/// A transformation written in JavaScript.
public struct ScriptAction: Codable, Sendable, Equatable {
    public var script: String
    public var permissions: Set<Permission>
    /// The hosts `fetch` may reach. Empty means any.
    public var hosts: [String]

    /// What a new script starts with.
    public static let template = """
    export default function (input, tools) {
      return input.selection.toUpperCase();
    }
    """

    public init(script: String = ScriptAction.template, permissions: Set<Permission> = [], hosts: [String] = []) {
        self.script = script
        self.permissions = permissions
        self.hosts = hosts
    }

    enum CodingKeys: String, CodingKey { case script, permissions, hosts }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let text = try? c.decode(String.self, forKey: .script) {
            script = text
        } else {
            script = try c.decodeIfPresent([String].self, forKey: .script)?.joined(separator: "\n") ?? ""
        }
        permissions = Set(try c.decodeIfPresent([Permission].self, forKey: .permissions) ?? [])
        hosts = try c.decodeIfPresent([String].self, forKey: .hosts) ?? []
    }

    /// The script is written as a list of lines: JSON has no multi-line strings.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(script.components(separatedBy: "\n"), forKey: .script)
        if !permissions.isEmpty { try c.encode(sortedPermissions, forKey: .permissions) }
        if !hosts.isEmpty { try c.encode(hosts, forKey: .hosts) }
    }

    public var sortedPermissions: [Permission] { Permission.allCases.filter(permissions.contains) }
}
