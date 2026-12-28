/// The keys the chooser reserves while it is open (design §6.2).
public enum ChooserKeys {
    static let keyCodes: [UInt32] = KeyCodeNames.digitKeyCodes
        + [KeyCodeNames.upArrow, KeyCodeNames.downArrow, KeyCodeNames.returnKey, KeyCodeNames.escape, KeyCodeNames.keypadEnter]
        + KeyCodeNames.keypadDigitKeyCodes

    /// Every chooser key with every subset of the shortcut's modifiers, which
    /// people release one at a time. A hotkey only matches its exact modifiers.
    /// The likeliest come first: none, then all of them.
    public static func combos(shortcutModifiers held: KeyCombo.Modifiers) -> [KeyCombo] {
        let partial = (1..<16).map(KeyCombo.Modifiers.init(rawValue:)).filter { $0 != held && held.isSuperset(of: $0) }
        let subsets = (held.isEmpty ? [[]] : [[], held]) + partial
        return subsets.flatMap { modifiers in keyCodes.map { KeyCombo(keyCode: $0, modifiers: modifiers) } }
    }

    public static func input(for keyCode: UInt32) -> ChooserInput? {
        if let digit = KeyCodeNames.digit(for: keyCode) { return .digit(digit) }
        switch keyCode {
        case KeyCodeNames.upArrow: return .up
        case KeyCodeNames.downArrow: return .down
        case KeyCodeNames.returnKey, KeyCodeNames.keypadEnter: return .confirm
        case KeyCodeNames.escape: return .escape
        default: return nil
        }
    }
}
