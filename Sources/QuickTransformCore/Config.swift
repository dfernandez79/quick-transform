import Foundation

// MARK: - Settings

public enum PillPosition: String, Codable, Sendable, CaseIterable {
    case topCenter, nearCaret, bottomCenter
}

public enum ReadMethod: String, Codable, Sendable, CaseIterable {
    /// AX read, falling back to ⌘C.
    case auto
    /// Always ⌘C.
    case copy
}

public enum WriteMethod: String, Codable, Sendable, CaseIterable {
    case paste
    case axWrite
}

/// Per-app quirks keyed by bundle id (design §5.1).
public struct AppOverride: Codable, Sendable, Equatable {
    public var preferCopy: Bool
    public var writeMethod: WriteMethod?
    public var copyTimeoutMs: Int?
    /// Never replace in this app; always use the clipboard (terminals).
    public var clipboardOnly: Bool

    public init(preferCopy: Bool = false, writeMethod: WriteMethod? = nil, copyTimeoutMs: Int? = nil, clipboardOnly: Bool = false) {
        self.preferCopy = preferCopy
        self.writeMethod = writeMethod
        self.copyTimeoutMs = copyTimeoutMs
        self.clipboardOnly = clipboardOnly
    }

    enum CodingKeys: String, CodingKey { case preferCopy, writeMethod, copyTimeoutMs, clipboardOnly }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preferCopy = try c.decodeIfPresent(Bool.self, forKey: .preferCopy) ?? false
        writeMethod = try c.decodeIfPresent(WriteMethod.self, forKey: .writeMethod)
        copyTimeoutMs = try c.decodeIfPresent(Int.self, forKey: .copyTimeoutMs)
        clipboardOnly = try c.decodeIfPresent(Bool.self, forKey: .clipboardOnly) ?? false
    }
}

public struct AppSettings: Codable, Sendable, Equatable {
    public var pillPosition: PillPosition
    public var defaultReadMethod: ReadMethod
    public var defaultWriteMethod: WriteMethod
    public var copyTimeoutMs: Int
    public var pasteRestoreDelayMs: Int
    public var modifierReleaseTimeoutMs: Int
    /// Built-in overrides merged with the user's. Only entries that differ
    /// from the built-ins are written to config.json.
    public var appOverrides: [String: AppOverride]
    public var saveImagesToDownloads: Bool
    /// Draw ⌃⌥⇧⌘ as ✦, for people whose keyboard has a Hyper key. Display only.
    public var showHyperSymbol: Bool

    public init(pillPosition: PillPosition = .topCenter, defaultReadMethod: ReadMethod = .auto,
                defaultWriteMethod: WriteMethod = .paste, copyTimeoutMs: Int = 400,
                pasteRestoreDelayMs: Int = 300, modifierReleaseTimeoutMs: Int = 500,
                appOverrides: [String: AppOverride] = AppSettings.builtInOverrides,
                saveImagesToDownloads: Bool = false, showHyperSymbol: Bool = false) {
        self.pillPosition = pillPosition
        self.defaultReadMethod = defaultReadMethod
        self.defaultWriteMethod = defaultWriteMethod
        self.copyTimeoutMs = copyTimeoutMs
        self.pasteRestoreDelayMs = pasteRestoreDelayMs
        self.modifierReleaseTimeoutMs = modifierReleaseTimeoutMs
        self.appOverrides = appOverrides
        self.saveImagesToDownloads = saveImagesToDownloads
        self.showHyperSymbol = showHyperSymbol
    }

    /// Terminal emulators are clipboard-only: pasting multi-line output into
    /// them can execute it (design §5.3).
    public static let builtInOverrides: [String: AppOverride] = {
        let terminals = [
            "com.apple.Terminal",
            "com.googlecode.iterm2",
            "com.mitchellh.ghostty",
            "dev.warp.Warp-Stable",
            "net.kovidgoyal.kitty",
            "io.alacritty",
            "org.alacritty",
            "com.github.wez.wezterm",
            "co.zeit.hyper",
        ]
        return Dictionary(uniqueKeysWithValues: terminals.map { ($0, AppOverride(clipboardOnly: true)) })
    }()

    public func override(for bundleID: String?) -> AppOverride? {
        guard let bundleID else { return nil }
        return appOverrides[bundleID]
    }

    public func isClipboardOnly(_ bundleID: String?) -> Bool {
        override(for: bundleID)?.clipboardOnly ?? false
    }

    public func readMethod(for bundleID: String?) -> ReadMethod {
        override(for: bundleID)?.preferCopy == true ? .copy : defaultReadMethod
    }

    public func writeMethod(for bundleID: String?) -> WriteMethod {
        override(for: bundleID)?.writeMethod ?? defaultWriteMethod
    }

    public func copyTimeout(for bundleID: String?) -> Int {
        override(for: bundleID)?.copyTimeoutMs ?? copyTimeoutMs
    }

    enum CodingKeys: String, CodingKey {
        case pillPosition, defaultReadMethod, defaultWriteMethod, copyTimeoutMs, pasteRestoreDelayMs,
             modifierReleaseTimeoutMs, appOverrides, saveImagesToDownloads, showHyperSymbol
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        pillPosition = try c.decodeIfPresent(PillPosition.self, forKey: .pillPosition) ?? d.pillPosition
        defaultReadMethod = try c.decodeIfPresent(ReadMethod.self, forKey: .defaultReadMethod) ?? d.defaultReadMethod
        defaultWriteMethod = try c.decodeIfPresent(WriteMethod.self, forKey: .defaultWriteMethod) ?? d.defaultWriteMethod
        copyTimeoutMs = try c.decodeIfPresent(Int.self, forKey: .copyTimeoutMs) ?? d.copyTimeoutMs
        pasteRestoreDelayMs = try c.decodeIfPresent(Int.self, forKey: .pasteRestoreDelayMs) ?? d.pasteRestoreDelayMs
        modifierReleaseTimeoutMs = try c.decodeIfPresent(Int.self, forKey: .modifierReleaseTimeoutMs) ?? d.modifierReleaseTimeoutMs
        let fileOverrides = try c.decodeIfPresent([String: AppOverride].self, forKey: .appOverrides) ?? [:]
        appOverrides = Self.builtInOverrides.merging(fileOverrides) { _, user in user }
        saveImagesToDownloads = try c.decodeIfPresent(Bool.self, forKey: .saveImagesToDownloads) ?? false
        showHyperSymbol = try c.decodeIfPresent(Bool.self, forKey: .showHyperSymbol) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(pillPosition, forKey: .pillPosition)
        try c.encode(defaultReadMethod, forKey: .defaultReadMethod)
        try c.encode(defaultWriteMethod, forKey: .defaultWriteMethod)
        try c.encode(copyTimeoutMs, forKey: .copyTimeoutMs)
        try c.encode(pasteRestoreDelayMs, forKey: .pasteRestoreDelayMs)
        try c.encode(modifierReleaseTimeoutMs, forKey: .modifierReleaseTimeoutMs)
        let userOverrides = userAppOverrides
        if !userOverrides.isEmpty { try c.encode(userOverrides, forKey: .appOverrides) }
        try c.encode(saveImagesToDownloads, forKey: .saveImagesToDownloads)
        try c.encode(showHyperSymbol, forKey: .showHyperSymbol)
    }

    /// The overrides the user added or changed, i.e. what config.json stores.
    public var userAppOverrides: [String: AppOverride] {
        appOverrides.filter { Self.builtInOverrides[$0.key] != $0.value }
    }

    public func isBuiltIn(_ bundleID: String) -> Bool {
        Self.builtInOverrides[bundleID] != nil && appOverrides[bundleID] == Self.builtInOverrides[bundleID]
    }

    /// The apps to list in Settings: the user's first, then the built-in ones.
    /// A built-in override that was changed is the user's.
    public func overriddenApps(includingBuiltIn: Bool) -> [String] {
        let ids = appOverrides.keys.sorted()
        return ids.filter { !isBuiltIn($0) } + (includingBuiltIn ? ids.filter(isBuiltIn) : [])
    }
}

// MARK: - Config file

public struct Config: Codable, Sendable, Equatable {
    public var commands: [Command]
    public var settings: AppSettings

    public init(commands: [Command], settings: AppSettings = AppSettings()) {
        self.commands = commands
        self.settings = settings
    }

    enum CodingKeys: String, CodingKey { case commands, settings }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        commands = try c.decodeIfPresent([Command].self, forKey: .commands) ?? []
        // A command copied by hand has the id of the first. Edits and approvals need one each.
        var seen: Set<UUID> = []
        for i in commands.indices where !seen.insert(commands[i].id).inserted { commands[i].id = UUID() }
        settings = try c.decodeIfPresent(AppSettings.self, forKey: .settings) ?? AppSettings()
    }

    /// Commands that share each shortcut, enabled only, in digit order.
    public var groups: [KeyCombo: [Command]] {
        CommandGroups.build(commands)
    }

    public static let starter = Config(commands: StarterCommands.all)
}

public enum CommandGroups {
    public static func build(_ commands: [Command]) -> [KeyCombo: [Command]] {
        var result: [KeyCombo: [Command]] = [:]
        for command in commands where command.enabled {
            guard let combo = command.shortcut else { continue }
            result[combo, default: []].append(command)
        }
        for key in result.keys {
            result[key] = result[key]!.enumerated()
                .sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }
                .map(\.element)
        }
        return result
    }

    /// Commands under one shortcut, or under none, as the lists show them.
    public struct Section: Identifiable, Equatable, Sendable {
        public var combo: KeyCombo?
        public var commands: [Command]
        public var id: KeyCombo? { combo }

        /// The digit that picks a command in the chooser. Nil when the shortcut
        /// runs it directly, when it is disabled or has no shortcut, and past 9.
        public func digit(for id: UUID) -> Int? {
            let active = commands.filter(\.enabled)
            guard combo != nil, active.count > 1,
                  let index = active.firstIndex(where: { $0.id == id }), index < 9 else { return nil }
            return index + 1
        }
    }

    /// Every command, grouped by shortcut in the order the shortcuts first
    /// appear. Commands without a shortcut come last.
    public static func sections(_ commands: [Command]) -> [Section] {
        var combos: [KeyCombo] = []
        for case let combo? in commands.map(\.shortcut) where !combos.contains(combo) { combos.append(combo) }
        let keys: [KeyCombo?] = combos + [nil]
        return keys.compactMap { key in
            let members = members(of: key, in: commands)
            return members.isEmpty ? nil : Section(combo: key, commands: members)
        }
    }

    /// Moves a command into a group, before another command or to the end. It
    /// takes the group's shortcut, and its place sets its digit.
    public static func move(_ id: UUID, to combo: KeyCombo?, before: UUID?, in commands: inout [Command]) {
        guard id != before, let index = commands.firstIndex(where: { $0.id == id }) else { return }
        if commands[index].shortcut != combo { commands[index].shortcut = combo }
        var ids = members(of: combo, in: commands).map(\.id).filter { $0 != id }
        ids.insert(id, at: before.flatMap { ids.firstIndex(of: $0) } ?? ids.count)
        for (order, member) in ids.enumerated() {
            if let i = commands.firstIndex(where: { $0.id == member }) { commands[i].order = order }
        }
    }

    private static func members(of combo: KeyCombo?, in commands: [Command]) -> [Command] {
        commands.enumerated().filter { $0.element.shortcut == combo }
            .sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }
            .map(\.element)
    }

    /// Rewrites `order` so the commands in each group are numbered 0…n-1 in
    /// the given sequence. Used after a drag-to-reorder.
    public static func renumber(_ commands: inout [Command]) {
        var next: [KeyCombo?: Int] = [:]
        for i in commands.indices {
            let key = commands[i].shortcut
            commands[i].order = next[key, default: 0]
            next[key, default: 0] += 1
        }
    }
}

// MARK: - Encoding and decoding

public enum ConfigError: Error, Equatable, LocalizedError {
    case invalidJSON(String)

    public var errorDescription: String? {
        switch self {
        case .invalidJSON(let message):
            "Couldn’t read config.json: \(message)"
        }
    }
}

public struct ConfigCodec: Sendable {
    public static let standard = ConfigCodec()

    public func decode(_ data: Data) throws -> Config {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ConfigError.invalidJSON(error.localizedDescription)
        }
        guard object is [String: Any] else {
            throw ConfigError.invalidJSON("The top level must be an object.")
        }
        do {
            return try JSONDecoder().decode(Config.self, from: data)
        } catch let error as DecodingError {
            throw ConfigError.invalidJSON(Self.describe(error))
        }
    }

    public func encode(_ config: Config) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(config)
        data.append(0x0A)
        return data
    }

    static func describe(_ error: DecodingError) -> String {
        func path(_ ctx: DecodingError.Context) -> String {
            ctx.codingPath.map { $0.intValue.map { "[\($0)]" } ?? ".\($0.stringValue)" }.joined()
        }
        switch error {
        case .keyNotFound(let key, let ctx): return "Missing “\(key.stringValue)” at \(path(ctx).isEmpty ? "top level" : path(ctx))."
        case .typeMismatch(_, let ctx), .valueNotFound(_, let ctx), .dataCorrupted(let ctx):
            return "\(ctx.debugDescription) (at \(path(ctx)))"
        @unknown default: return "\(error)"
        }
    }
}

/// Reads and writes config.json. Watching for external edits lives in the app.
public struct ConfigFile: Sendable {
    /// Where the config is read from. May be a symlink (e.g. into a dotfiles repo).
    public let url: URL
    public var codec: ConfigCodec

    public init(url: URL, codec: ConfigCodec = .standard) {
        self.url = url
        self.codec = codec
    }

    /// Run log and model cache: machine state, never shared.
    public static var stateDirectory: URL { stateDirectory(home: FileManager.default.homeDirectoryForCurrentUser) }

    static func stateDirectory(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/QuickTransform", isDirectory: true)
    }

    /// `~/.config/quick-transform/config.json`, for configs kept in dotfiles.
    static func dotConfigURL(home: URL) -> URL {
        home.appendingPathComponent(".config/quick-transform/config.json")
    }

    /// Uses `~/.config/quick-transform/config.json` when it exists (a file or
    /// a symlink to one), otherwise `~/Library/Application Support/QuickTransform/config.json`.
    public static func locate(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> ConfigFile {
        let dot = dotConfigURL(home: home)
        if FileManager.default.fileExists(atPath: dot.path) {
            return ConfigFile(url: dot)
        }
        return ConfigFile(url: stateDirectory(home: home).appendingPathComponent("config.json"))
    }

    public static var `default`: ConfigFile { locate() }

    /// The file actually written: symlinks resolved, so a link into a
    /// dotfiles repo stays a link and the repo's file gets the change.
    public var writeURL: URL { url.resolvingSymlinksInPath() }

    /// Loads the config, seeding the starter commands when the file does not exist.
    public func loadOrSeed() throws -> Config {
        if FileManager.default.fileExists(atPath: url.path) {
            return try codec.decode(Data(contentsOf: url))
        }
        let config = Config.starter
        try save(config)
        return config
    }

    public func save(_ config: Config) throws {
        try write(codec.encode(config))
    }

    /// Atomic write to the resolved target. Writing atomically to the link
    /// itself would replace the link with a regular file.
    public func write(_ data: Data) throws {
        let target = writeURL
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target, options: .atomic)
    }
}
