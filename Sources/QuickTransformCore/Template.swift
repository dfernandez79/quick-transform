import Foundation

/// The values a prompt can reference. Everything but the selection is nil
/// unless the prompt uses its placeholder.
public struct TemplateValues: Sendable, Equatable {
    public var selection: String
    public var app: String?
    public var windowTitle: String?
    public var url: String?
    public var clipboard: String?
    /// Up to `surroundingLimit` characters; the placeholder picks its lines from them.
    public var before: String?
    public var after: String?
    public var date: String?

    public init(selection: String, app: String? = nil, windowTitle: String? = nil, url: String? = nil,
                clipboard: String? = nil, before: String? = nil, after: String? = nil, date: String? = nil) {
        self.selection = selection
        self.app = app
        self.windowTitle = windowTitle
        self.url = url
        self.clipboard = clipboard
        self.before = before
        self.after = after
        self.date = date
    }

    /// Most characters read on each side of the selection. In many apps a
    /// paragraph is a single line, so a line count alone doesn't bound it.
    public static let surroundingLimit = 4000

    func value(for placeholder: Placeholder) -> String {
        switch placeholder {
        case .selection: selection
        case .app: app ?? ""
        case .windowTitle: windowTitle ?? ""
        case .url: url ?? ""
        case .clipboard: clipboard ?? ""
        case .before: before ?? ""
        case .after: after ?? ""
        case .date: date ?? ""
        }
    }
}

public enum Placeholder: String, CaseIterable, Sendable {
    case selection
    case app
    case windowTitle = "window_title"
    case url
    case clipboard
    case before
    case after
    case date

    /// `{{before}}` and `{{after}}` take a number of lines: `{{before:10}}`.
    public var takesLines: Bool { self == .before || self == .after }

    /// What "Insert Placeholder" adds to the prompt.
    public var token: String {
        takesLines ? "{{\(rawValue):\(TemplateRenderer.defaultLines)}}" : "{{\(rawValue)}}"
    }

    public var label: String {
        switch self {
        case .selection: "Selection"
        case .app: "App name"
        case .windowTitle: "Window title"
        case .url: "Page URL"
        case .clipboard: "Clipboard"
        case .before: "10 lines before the selection"
        case .after: "10 lines after the selection"
        case .date: "Date and time"
        }
    }
}

public enum TemplateRenderer {
    /// Lines sent by `{{before}}` and `{{after}}` when no number is given.
    public static let defaultLines = 10

    /// `{{ name }}` or `{{ name:10 }}`, allowing spaces inside the braces.
    nonisolated(unsafe) static let pattern = /\{\{\s*([A-Za-z0-9_]+)\s*(?::\s*([A-Za-z0-9_]*)\s*)?\}\}/

    private struct Use {
        /// As written, without the braces: `before:10`.
        var name: String
        /// Nil when the name is unknown or its parameter makes no sense.
        var placeholder: Placeholder?
        var lines = TemplateRenderer.defaultLines

        init(_ match: Regex<(Substring, Substring, Substring?)>.Match) {
            name = String(match.output.1) + (match.output.2.map { ":" + $0 } ?? "")
            guard let known = Placeholder(rawValue: String(match.output.1)) else { return }
            if let parameter = match.output.2 {
                guard known.takesLines, let count = Int(parameter), count > 0 else { return }
                lines = count
            }
            placeholder = known
        }
    }

    /// The placeholders a prompt uses. They decide what a command sends.
    public static func placeholders(in template: String) -> Set<Placeholder> {
        Set(template.matches(of: pattern).compactMap { Use($0).placeholder })
    }

    public static func unknownPlaceholders(in template: String) -> [String] {
        var seen = Set<String>()
        return template.matches(of: pattern).map { Use($0) }
            .filter { $0.placeholder == nil && seen.insert($0.name).inserted }
            .map(\.name)
    }

    /// Where the placeholders are, for the editor's colors.
    public static func tokens(in template: String) -> [(range: NSRange, isKnown: Bool)] {
        template.matches(of: pattern).map { (NSRange($0.range, in: template), Use($0).placeholder != nil) }
    }

    /// Renders the prompt. If it has no `{{selection}}`, the selection is
    /// appended after a blank line. Unknown placeholders are left as written;
    /// the editor reports them.
    public static func render(_ template: String, values: TemplateValues) -> String {
        var rendered = template.replacing(pattern) { match in
            let use = Use(match)
            guard let placeholder = use.placeholder else { return String(match.output.0) }
            let value = values.value(for: placeholder)
            switch placeholder {
            case .before: return lastLines(use.lines, of: value)
            case .after: return firstLines(use.lines, of: value)
            default: return value
            }
        }
        if !placeholders(in: template).contains(.selection) {
            if rendered.isEmpty {
                rendered = values.selection
            } else {
                while rendered.hasSuffix("\n") { rendered.removeLast() }
                rendered += "\n\n" + values.selection
            }
        }
        return rendered
    }

    // The line break next to the selection doesn't count as a line of its own.

    private static func lastLines(_ count: Int, of text: String) -> String {
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if lines.count > 1, lines.last?.isEmpty == true { lines.removeLast() }
        return lines.suffix(count).joined(separator: "\n")
    }

    private static func firstLines(_ count: Int, of text: String) -> String {
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if lines.count > 1, lines.first?.isEmpty == true { lines.removeFirst() }
        return lines.prefix(count).joined(separator: "\n")
    }
}
