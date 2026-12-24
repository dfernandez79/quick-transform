import Foundation

/// Just enough JavaScript to color a script and to see which names it uses.
/// The engine is what decides if a script is right.
public enum ScriptSyntax {
    public enum Kind: Sendable, Equatable { case keyword, string, number, comment, regex }

    public struct Token: Sendable, Equatable {
        public var kind: Kind
        /// In UTF-16 units, as text views count.
        public var range: NSRange
    }

    private static let keywords: Set<String> = [
        "async", "await", "break", "case", "catch", "class", "const", "continue", "default", "delete", "do", "else", "export",
        "extends", "false", "finally", "for", "function", "if", "import", "in", "instanceof", "let", "new", "null", "of",
        "return", "static", "super", "switch", "this", "throw", "true", "try", "typeof", "undefined", "var", "void", "while", "yield",
    ]

    public static func tokens(_ script: String) -> [Token] {
        var scanner = Scanner(Array(script.utf16))
        scanner.scanCode(untilBrace: false)
        return scanner.tokens
    }

    /// The names of `input` and `tools` the script uses: "input.url", "tools.shell".
    /// It follows the names the default function gives its parameters, and
    /// destructuring. A script can hide a name from this, but not from the engine.
    public static func usedNames(_ script: String) -> Set<String> {
        let code = codeOnly(script)
        var names: Set<String> = []
        var objects = [("input", "input"), ("tools", "tools")]

        func addDestructured(_ pattern: Substring, of object: String) {
            for part in pattern.dropFirst().dropLast().split(separator: ",") {
                let name = part.prefix { $0 != ":" && $0 != "=" }.trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty, !name.hasPrefix(".") { names.insert("\(object).\(name)") }
            }
        }

        let parameters = /export\s+default\s+(?:async\s*)?(?:function\s*[\w$]*\s*)?\(?\s*(\{[^{}]*\}|[\w$]+)(?:\s*,\s*(\{[^{}]*\}|[\w$]+))?/
        if let match = code.firstMatch(of: parameters) {
            for (parameter, object) in [(match.output.1, "input"), (match.output.2 ?? "", "tools")] where !parameter.isEmpty {
                if parameter.hasPrefix("{") { addDestructured(parameter, of: object) } else { objects.append((String(parameter), object)) }
            }
        }
        for match in code.matches(of: /(\{[^{}]*\})\s*=\s*([\w$]+)/) {
            for (name, object) in objects where match.output.2 == name { addDestructured(match.output.1, of: object) }
        }
        for match in code.matches(of: /([\w$]+)\s*\??\.\s*([\w$]+)/) {
            for (name, object) in objects where match.output.1 == name { names.insert("\(object).\(match.output.2)") }
        }
        return names
    }

    /// The permissions behind the names the script uses.
    public static func usedPermissions(_ script: String) -> Set<Permission> {
        let names = usedNames(script)
        return Set(Permission.allCases.filter { !names.isDisjoint(with: $0.names) })
    }

    /// The names the script passes to `runCommand` as plain strings, in order.
    public static func commandNames(_ script: String) -> [String] {
        let code = Array(codeOnly(script).utf16), units = Array(script.utf16)
        var names: [String] = []
        for token in tokens(script) where token.kind == .string && token.range.length >= 2 {
            let before = String(decoding: code[..<token.range.location], as: UTF16.self)
            guard before.firstMatch(of: /runCommand\s*\(\s*$/) != nil else { continue }
            let text = String(decoding: units[(token.range.location + 1)..<(NSMaxRange(token.range) - 1)], as: UTF16.self)
            if !text.contains("\\"), !text.contains("$"), !names.contains(text) { names.append(text) }
        }
        return names
    }

    /// Characters that can make code look different from what it does: invisible ones,
    /// and line ends that may not look like one. A person who reviews a script must
    /// know about them.
    public static func hasHiddenCharacters(_ script: String) -> Bool {
        let scalars = Array(script.unicodeScalars)
        func isEmoji(_ i: Int) -> Bool { scalars.indices.contains(i) && !scalars[i].isASCII && scalars[i].properties.isEmoji }
        return scalars.indices.contains { i in
            switch scalars[i].value {
            case 0x0D: i + 1 == scalars.count || scalars[i + 1] != "\n"
            case 0x2028, 0x2029: true
            // Part of many emoji: ❤️, 1️⃣, 👩‍👧.
            case 0xFE0F: !isEmoji(i - 1) && !(i + 1 < scalars.count && scalars[i + 1].value == 0x20E3)
            case 0x200D: !(isEmoji(i + 1) && (isEmoji(i - 1) || i > 1 && scalars[i - 1].value == 0xFE0F && isEmoji(i - 2)))
            default: scalars[i].properties.isDefaultIgnorableCodePoint
            }
        }
    }

    /// The script with blanks in place of its strings and comments.
    private static func codeOnly(_ script: String) -> String {
        var units = Array(script.utf16)
        for token in tokens(script) where token.kind != .keyword && token.kind != .number {
            for i in token.range.location..<NSMaxRange(token.range) { units[i] = 0x20 }
        }
        return String(decoding: units, as: UTF16.self)
    }

    private struct Scanner {
        let text: [UInt16]
        var i = 0
        var tokens: [Token] = []
        /// Whether a slash here starts a regular expression instead of dividing.
        var regexAllowed = true
        /// Templates inside templates call back into the scanner.
        var depth = 0

        init(_ text: [UInt16]) { self.text = text }

        static func unit(_ c: Unicode.Scalar) -> UInt16 { UInt16(c.value) }
        func at(_ index: Int, _ c: Unicode.Scalar) -> Bool { index < text.count && text[index] == Self.unit(c) }
        /// JavaScript has four characters that end a line.
        static let lineEnds: Set<UInt16> = [10, 13, 0x2028, 0x2029]
        func atLineEnd(_ index: Int) -> Bool { index < text.count && Self.lineEnds.contains(text[index]) }
        static func isDigit(_ c: UInt16) -> Bool { (48...57).contains(c) }
        static func isWord(_ c: UInt16) -> Bool {
            isDigit(c) || (65...90).contains(c) || (97...122).contains(c) || c == 95 || c == 36 || (c > 127 && !lineEnds.contains(c))
        }

        mutating func add(_ kind: Kind, from start: Int) {
            i = min(i, text.count)
            tokens.append(Token(kind: kind, range: NSRange(location: start, length: i - start)))
        }

        /// Stops after the closing brace of a `${…}` when asked to.
        mutating func scanCode(untilBrace: Bool) {
            var braces = 0
            while i < text.count {
                let c = text[i], start = i
                if at(i, "/"), at(i + 1, "/") {
                    while i < text.count, !atLineEnd(i) { i += 1 }
                    add(.comment, from: start)
                } else if at(i, "/"), at(i + 1, "*") {
                    i += 2
                    while i < text.count, !(at(i, "*") && at(i + 1, "/")) { i += 1 }
                    i += 2
                    add(.comment, from: start)
                } else if at(i, "/"), regexAllowed {
                    scanRegex()
                } else if at(i, "\"") || at(i, "'") {
                    i += 1
                    // The other two line ends can be in a string.
                    while i < text.count, text[i] != c, text[i] != 10, text[i] != 13 {
                        // A backslash continues the string on the next line, also after CRLF.
                        i += !at(i, "\\") ? 1 : at(i + 1, "\r") && at(i + 2, "\n") ? 3 : 2
                    }
                    i += at(i, "\n") || at(i, "\r") ? 0 : 1
                    add(.string, from: start)
                    regexAllowed = false
                } else if at(i, "`") {
                    scanTemplate()
                } else if Self.isDigit(c) {
                    while i < text.count, Self.isWord(text[i]) || at(i, ".") { i += 1 }
                    add(.number, from: start)
                    regexAllowed = false
                } else if Self.isWord(c) {
                    while i < text.count, Self.isWord(text[i]) { i += 1 }
                    let word = String(decoding: text[start..<i], as: UTF16.self)
                    let isProperty = start > 0 && text[start - 1] == Self.unit(".")
                    let isKeyword = !isProperty && ScriptSyntax.keywords.contains(word)
                    if isKeyword { add(.keyword, from: start) }
                    regexAllowed = isKeyword && !["this", "null", "true", "false", "undefined", "super"].contains(word)
                } else {
                    if at(i, "{") { braces += 1 }
                    if at(i, "}") {
                        if untilBrace, braces == 0 { i += 1; return }
                        braces -= 1
                    }
                    if c != 9, c != 32, !atLineEnd(i) { regexAllowed = !(at(i, ")") || at(i, "]") || at(i, "}")) }
                    i += 1
                }
            }
        }

        mutating func scanRegex() {
            let start = i
            var inClass = false
            i += 1
            while i < text.count, !atLineEnd(i) {
                if at(i, "\\"), !atLineEnd(i + 1) { i += 2; continue }
                if at(i, "[") { inClass = true }
                if at(i, "]") { inClass = false }
                i += 1
                if !inClass, text[i - 1] == Self.unit("/") {
                    while i < text.count, Self.isWord(text[i]) { i += 1 }
                    break
                }
            }
            add(.regex, from: start)
            regexAllowed = false
        }

        /// The code inside `${…}` is code, and the rest is a string.
        mutating func scanTemplate() {
            var start = i
            i += 1
            while i < text.count, !at(i, "`") {
                if at(i, "\\") { i += 2; continue }
                if at(i, "$"), at(i + 1, "{"), depth < 50 {
                    i += 2
                    add(.string, from: start)
                    regexAllowed = true
                    depth += 1
                    scanCode(untilBrace: true)
                    depth -= 1
                    start = max(start, min(i, text.count) - 1)
                    continue
                }
                i += 1
            }
            i += 1
            add(.string, from: start)
            regexAllowed = false
        }
    }
}

/// The hosts a script may fetch from.
public enum ScriptHosts {
    /// What the user typed, one host per comma, space or line.
    public static func parse(_ text: String) -> [String] {
        var seen: Set<String> = []
        return text.lowercased().split { $0 == "," || $0.isWhitespace }.map(String.init).filter { seen.insert($0).inserted }
    }

    /// A plain host name: no scheme, port, path or wildcard.
    public static func isValid(_ host: String) -> Bool {
        host.wholeMatch(of: /[A-Za-z0-9]([A-Za-z0-9\-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9\-]*[A-Za-z0-9])?)*/) != nil
    }

    /// Exact matches only: a subdomain can belong to someone else.
    public static func allows(_ host: String, in hosts: [String]) -> Bool {
        hosts.isEmpty || hosts.contains { $0.caseInsensitiveCompare(host) == .orderedSame }
    }
}
