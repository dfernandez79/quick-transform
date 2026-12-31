import Foundation

/// A global shortcut: a physical key code plus modifiers.
///
/// Matching is by key code (design §6.1), so `\` works in the same physical
/// position on every layout. `key` is only a display hint captured by the
/// recorder; it never affects matching.
public struct KeyCombo: Hashable, Sendable, Codable {
    public struct Modifiers: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let control = Modifiers(rawValue: 1 << 0)
        public static let option = Modifiers(rawValue: 1 << 1)
        public static let shift = Modifiers(rawValue: 1 << 2)
        public static let command = Modifiers(rawValue: 1 << 3)

        public static let hyper: Modifiers = [.control, .option, .shift, .command]

        /// Stable names used in config.json, in display order.
        static let named: [(Modifiers, String, String)] = [
            (.control, "control", "⌃"),
            (.option, "option", "⌥"),
            (.shift, "shift", "⇧"),
            (.command, "command", "⌘"),
        ]

        public var symbols: String {
            Self.named.filter { contains($0.0) }.map(\.2).joined()
        }
    }

    public var keyCode: UInt32
    public var modifiers: Modifiers
    /// Layout-specific character shown in the UI (e.g. "\\").
    public var key: String?

    public init(keyCode: UInt32, modifiers: Modifiers, key: String? = nil) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.key = key
    }

    /// `⌃⌥⇧⌘\`. The starter commands have their own shortcuts. 42 is kVK_ANSI_Backslash.
    public static let defaultHyperBackslash = KeyCombo(keyCode: 42, modifiers: .hyper, key: "\\")

    public var displayString: String {
        modifiers.symbols + (key ?? KeyCodeNames.name(for: keyCode))
    }

    /// The keys to draw as keycaps. With `hyperSymbol`, all four modifiers together
    /// are one Hyper key (✦). This is display only: config.json still stores the modifiers.
    public func keycaps(hyperSymbol: Bool) -> [Keycap] {
        let modifierCaps: [Keycap] = hyperSymbol && modifiers == .hyper
            ? [.hyper]
            : Modifiers.named.filter { modifiers.contains($0.0) }.map { .key($0.2) }
        return modifierCaps + [.key(key ?? KeyCodeNames.name(for: keyCode))]
    }

    /// The shortcut in words, for VoiceOver.
    public var spokenDescription: String {
        let names = Modifiers.named.filter { modifiers.contains($0.0) }.map { $0.1.capitalized }
        let key = key ?? KeyCodeNames.name(for: keyCode)
        return (names + [KeyCodeNames.spoken[key] ?? key]).joined(separator: " ")
    }

    // Equality and hashing ignore the display hint.
    public static func == (lhs: KeyCombo, rhs: KeyCombo) -> Bool {
        lhs.keyCode == rhs.keyCode && lhs.modifiers == rhs.modifiers
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(keyCode)
        hasher.combine(modifiers.rawValue)
    }

    enum CodingKeys: String, CodingKey { case keyCode, modifiers, key }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        keyCode = try c.decode(UInt32.self, forKey: .keyCode)
        let names = try c.decodeIfPresent([String].self, forKey: .modifiers) ?? []
        var mods: Modifiers = []
        for name in names {
            guard let match = Modifiers.named.first(where: { $0.1 == name.lowercased() }) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .modifiers, in: c,
                    debugDescription: "Unknown modifier “\(name)”. Use control, option, shift, or command.")
            }
            mods.insert(match.0)
        }
        modifiers = mods
        key = try c.decodeIfPresent(String.self, forKey: .key)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(keyCode, forKey: .keyCode)
        try c.encode(Modifiers.named.filter { modifiers.contains($0.0) }.map(\.1), forKey: .modifiers)
        try c.encodeIfPresent(key, forKey: .key)
    }
}

/// One drawn key of a shortcut.
public enum Keycap: Hashable, Sendable {
    /// ⌃⌥⇧⌘ held together, drawn as ✦ when the user chose so.
    case hyper
    case key(String)
}

/// Fallback names for key codes when no display character was recorded.
public enum KeyCodeNames {
    static let table: [UInt32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2",
        20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8",
        29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "↩", 37: "L",
        38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N", 46: "M",
        47: ".", 48: "⇥", 49: "Space", 50: "`", 51: "⌫", 53: "⎋",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
        123: "←", 124: "→", 125: "↓", 126: "↑",
    ]

    /// Words for keys whose symbol VoiceOver may skip or misread.
    static let spoken: [String: String] = [
        "\\": "Backslash", "/": "Slash", "`": "Grave accent", "-": "Minus", "=": "Equals",
        "[": "Left bracket", "]": "Right bracket", ";": "Semicolon", "'": "Quote", ",": "Comma", ".": "Period",
        "↩": "Return", "⇥": "Tab", "⌫": "Delete", "⎋": "Escape",
        "←": "Left arrow", "→": "Right arrow", "↓": "Down arrow", "↑": "Up arrow",
    ]

    public static func name(for keyCode: UInt32) -> String {
        table[keyCode] ?? "Key \(keyCode)"
    }

    /// ANSI key codes for the digits 1–9, in order (kVK_ANSI_1 … kVK_ANSI_9).
    public static let digitKeyCodes: [UInt32] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
    /// Keypad digits 1–9.
    public static let keypadDigitKeyCodes: [UInt32] = [83, 84, 85, 86, 87, 88, 89, 91, 92]

    /// Returns 1–9 for a digit key (main row or keypad), else nil.
    public static func digit(for keyCode: UInt32) -> Int? {
        if let i = digitKeyCodes.firstIndex(of: keyCode) { return i + 1 }
        if let i = keypadDigitKeyCodes.firstIndex(of: keyCode) { return i + 1 }
        return nil
    }

    public static let upArrow: UInt32 = 126
    public static let downArrow: UInt32 = 125
    public static let returnKey: UInt32 = 36
    public static let keypadEnter: UInt32 = 76
    public static let escape: UInt32 = 53
}
