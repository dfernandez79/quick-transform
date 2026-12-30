import CryptoKit
import Foundation

/// The scripts this Mac may run (docs/adr/0002). config.json only says what a
/// script asks for, so a changed copy of the file can't give a script more.
public struct ScriptApprovals: Codable, Sendable, Equatable {
    public struct Approval: Codable, Sendable, Equatable {
        public var fingerprint: String
        public var permissions: [Permission]
        public var hosts: [String]
        /// Nil in approvals from before they covered it.
        public var emptySelection: EmptySelectionPolicy?
    }

    /// Where the app keeps them in its UserDefaults, as JSON.
    public static let defaultsKey = "scriptApprovals"

    /// The last approval of each command, by its id.
    public private(set) var byCommand: [String: Approval]

    public init() { byCommand = [:] }

    /// Changes when the script, its permissions, its hosts or what it gets when
    /// nothing is selected do. That can be the clipboard.
    public static func fingerprint(_ action: ScriptAction, emptySelection: EmptySelectionPolicy) -> String {
        // JSON keeps the parts apart, so text can't move from one to another.
        let parts = [[action.script], action.sortedPermissions.map(\.rawValue), action.hosts, [emptySelection.rawValue]]
        let data = (try? JSONEncoder().encode(parts)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Under any id: a command written by hand can have none, and then it gets a
    /// new one each time the file is read. A prompt needs no approval.
    public func isApproved(_ command: Command) -> Bool {
        guard let action = command.action.script else { return true }
        let fingerprint = Self.fingerprint(action, emptySelection: command.emptySelection)
        return byCommand.values.contains { $0.fingerprint == fingerprint }
    }

    public mutating func approve(_ command: Command) {
        guard let action = command.action.script else { return }
        byCommand[command.id.uuidString] = Approval(fingerprint: Self.fingerprint(action, emptySelection: command.emptySelection),
                                                    permissions: action.sortedPermissions, hosts: action.hosts,
                                                    emptySelection: command.emptySelection)
    }

    /// Call when the app writes a new config.json. The starter scripts come from the
    /// app, so they are approved from its own copy, never from what a file says.
    public mutating func approveStarterCommands() {
        Config.starter.commands.forEach { approve($0) }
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

    /// Whether what it gets when nothing is selected changed since it was last approved.
    public func hasNewEmptySelection(_ command: Command) -> Bool {
        guard let last = byCommand[command.id.uuidString]?.emptySelection else { return false }
        return last != command.emptySelection
    }

    /// Call after an edit in the app. An approved script stays approved, and a
    /// prompt that became a script is approved. A script that was waiting for
    /// approval still is: the user may not have seen the rest of it. Two commands
    /// can have the same id, and then both must allow it.
    public mutating func commandsEdited(from old: [Command], to new: [Command]) {
        let before = Dictionary(grouping: old, by: \.id)
        let known = self
        for command in new where command.action.script != nil {
            let previous = before[command.id] ?? []
            guard !previous.contains(where: { $0.action == command.action && $0.emptySelection == command.emptySelection }) else { continue }
            let allowed = previous.isEmpty
                ? known.isApproved(command) // a duplicate, or an undone deletion
                : previous.allSatisfy(known.isApproved)
            if allowed { approve(command) }
        }
    }
}
