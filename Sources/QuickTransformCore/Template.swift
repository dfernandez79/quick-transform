import Foundation

/// The values a template can reference. Context values are nil when the
/// command did not opt in to them.
public struct TemplateValues: Sendable, Equatable {
    public var selection: String
    public var app: String?
    public var windowTitle: String?
    public var url: String?
    public var clipboard: String?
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

    public var token: String { "{{\(rawValue)}}" }

    /// Whether the command's context options enable this placeholder.
    public func isEnabled(by context: ContextOptions) -> Bool {
        switch self {
        case .selection: true
        case .app: context.appName
        case .windowTitle: context.windowTitle
        case .url: context.url
        case .clipboard: context.clipboard
        case .before, .after: (context.surroundingText ?? 0) > 0
        case .date: context.dateTime
        }
    }

    public var label: String {
        switch self {
        case .selection: "Selection"
        case .app: "App name"
        case .windowTitle: "Window title"
        case .url: "URL"
        case .clipboard: "Clipboard"
        case .before: "Text before selection"
        case .after: "Text after selection"
        case .date: "Date and time"
        }
    }
}

public enum TemplateRenderer {
    /// `{{ name }}`, allowing spaces inside the braces.
    nonisolated(unsafe) static let pattern = /\{\{\s*([A-Za-z0-9_]+)\s*\}\}/

    /// Every placeholder name used in the template, in order of appearance.
    public static func placeholderNames(in template: String) -> [String] {
        template.matches(of: pattern).map { String($0.output.1) }
    }

    public static func unknownPlaceholders(in template: String) -> [String] {
        var seen = Set<String>()
        return placeholderNames(in: template).filter {
            Placeholder(rawValue: $0) == nil && seen.insert($0).inserted
        }
    }

    /// Renders the template. If it has no `{{selection}}`, the selection is
    /// appended after a blank line. Unknown placeholders are left as written;
    /// validation reports them before a run.
    public static func render(_ template: String, values: TemplateValues) -> String {
        let names = placeholderNames(in: template)
        var rendered = template.replacing(pattern) { match in
            let name = String(match.output.1)
            guard let placeholder = Placeholder(rawValue: name) else { return String(match.output.0) }
            return values.value(for: placeholder)
        }
        if !names.contains(Placeholder.selection.rawValue) {
            if rendered.isEmpty {
                rendered = values.selection
            } else {
                while rendered.hasSuffix("\n") { rendered.removeLast() }
                rendered += "\n\n" + values.selection
            }
        }
        return rendered
    }
}
