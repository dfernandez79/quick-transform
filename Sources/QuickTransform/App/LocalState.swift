import Foundation
import Observation
import QuickTransformCore

/// Per-machine state that must not land in config.json, so the config can be
/// shared (e.g. committed to public dotfiles) without noisy diffs.
@MainActor
@Observable
final class LocalState {
    @ObservationIgnored private let defaults: UserDefaults

    var shortcutsPaused: Bool { didSet { defaults.set(shortcutsPaused, forKey: Keys.paused) } }
    var keepFullTextInLog: Bool { didSet { defaults.set(keepFullTextInLog, forKey: Keys.fullText) } }
    /// Debug menu: force a read or write method on this Mac, over config.json.
    var debugReadMethod: ReadMethod? { didSet { defaults.set(debugReadMethod?.rawValue, forKey: Keys.read) } }
    var debugWriteMethod: WriteMethod? { didSet { defaults.set(debugWriteMethod?.rawValue, forKey: Keys.write) } }

    /// The scripts approved on this Mac (docs/adr/0002). Read each time, because
    /// it is small and seldom needed.
    var approvals: ScriptApprovals {
        get {
            access(keyPath: \.approvals)
            return defaults.data(forKey: ScriptApprovals.defaultsKey)
                .flatMap { try? JSONDecoder().decode(ScriptApprovals.self, from: $0) } ?? ScriptApprovals()
        }
        set {
            withMutation(keyPath: \.approvals) {
                defaults.set(try? JSONEncoder().encode(newValue), forKey: ScriptApprovals.defaultsKey)
            }
        }
    }

    private enum Keys {
        static let paused = "shortcutsPaused"
        static let fullText = "keepFullTextInLog"
        static let read = "debugReadMethod"
        static let write = "debugWriteMethod"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        shortcutsPaused = defaults.bool(forKey: Keys.paused)
        keepFullTextInLog = defaults.bool(forKey: Keys.fullText)
        debugReadMethod = defaults.string(forKey: Keys.read).flatMap(ReadMethod.init(rawValue:))
        debugWriteMethod = defaults.string(forKey: Keys.write).flatMap(WriteMethod.init(rawValue:))
    }

    /// The settings a run uses: config.json plus this Mac's debug overrides.
    func effective(_ settings: AppSettings) -> AppSettings {
        var s = settings
        if let debugReadMethod { s.defaultReadMethod = debugReadMethod }
        if let debugWriteMethod { s.defaultWriteMethod = debugWriteMethod }
        return s
    }
}
