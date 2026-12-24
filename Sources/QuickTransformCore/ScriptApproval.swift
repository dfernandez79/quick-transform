import CryptoKit
import Foundation

/// The scripts this Mac may run (docs/adr/0002). config.json only says what a
/// script asks for, so a changed copy of the file can't give a script more.
public struct ScriptApprovals: Codable, Sendable, Equatable {
    public struct Approval: Codable, Sendable, Equatable {
        public var fingerprint: String
        public var permissions: [Permission]
        public var hosts: [String]
    }

    /// Where the app keeps them in its UserDefaults, as JSON.
    public static let defaultsKey = "scriptApprovals"

    /// The last approval of each command, by its id.
    public private(set) var byCommand: [String: Approval]

    public init() { byCommand = [:] }

    /// Changes when the script, its permissions or its hosts do.
    public static func fingerprint(_ action: ScriptAction) -> String {
        // JSON keeps the parts apart, so text can't move from one to another.
        let parts = [[action.script], action.sortedPermissions.map(\.rawValue), action.hosts]
        let data = (try? JSONEncoder().encode(parts)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Under any id: a command written by hand can have none, and then it gets a
    /// new one each time the file is read.
    public func isApproved(_ action: ScriptAction) -> Bool {
        let fingerprint = Self.fingerprint(action)
        return byCommand.values.contains { $0.fingerprint == fingerprint }
    }

    public mutating func approve(_ action: ScriptAction, for id: UUID) {
        byCommand[id.uuidString] = Approval(fingerprint: Self.fingerprint(action),
                                            permissions: action.sortedPermissions, hosts: action.hosts)
    }

    /// What the script asks for that it didn't have when it was last approved. Nil
    /// if this command was never approved.
    public func newPermissions(_ action: ScriptAction, for id: UUID) -> Set<Permission>? {
        guard let last = byCommand[id.uuidString] else { return nil }
        var new = action.permissions.subtracting(last.permissions)
        // Fewer limits on where the text can go is more access too.
        if action.permissions.contains(.network), !last.hosts.isEmpty,
           action.hosts.isEmpty || !Set(action.hosts).isSubset(of: last.hosts) { new.insert(.network) }
        return new
    }

    /// Call after an edit in the app. An approved script stays approved, and a
    /// prompt that became a script is approved. A script that was waiting for
    /// approval still is: the user may not have seen the rest of it.
    public mutating func commandsEdited(from old: [Command], to new: [Command]) {
        let before = Dictionary(old.map { ($0.id, $0.action) }, uniquingKeysWith: { a, _ in a })
        let known = self
        for command in new {
            guard let action = command.action.script, before[command.id] != command.action else { continue }
            let allowed = switch before[command.id] {
            case .script(let previous): known.isApproved(previous)
            case .prompt: true
            case nil: known.isApproved(action) // a duplicate, or an undone deletion
            }
            if allowed { approve(action, for: command.id) }
        }
    }
}
