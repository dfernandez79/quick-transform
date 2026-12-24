/// With nothing selected, editors like VS Code copy the whole current line on ⌘C.
public enum LineCopy {
    /// True for text that such a copy could have produced: blank, or one line
    /// that ends in a line break. A selected line looks the same, so use this only
    /// when nothing else says whether there is a selection.
    public static func looksLikeWholeLine(_ text: String) -> Bool {
        // "\r\n" is a single Character, so this also covers Windows line endings.
        if text.allSatisfy(\.isWhitespace) { return true }
        return text.last?.isNewline == true && text.filter(\.isNewline).count == 1
    }
}
