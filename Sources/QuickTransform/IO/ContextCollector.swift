import AppKit
import QuickTransformCore

/// Collects only the context the prompt has placeholders for (design §7.1, §11).
@MainActor
enum ContextCollector {
    /// `clipboard` is the pasteboard text as it was when the shortcut fired.
    static func values(selection: String, prompt: String, target: TargetSnapshot?, clipboard: String?) -> TemplateValues {
        let used = TemplateRenderer.placeholders(in: prompt)
        var v = TemplateValues(selection: selection)
        if used.contains(.app) { v.app = target?.appName }
        if used.contains(.windowTitle) { v.windowTitle = target?.windowTitle }
        if used.contains(.url) { v.url = target?.webURL() }
        if used.contains(.clipboard) { v.clipboard = clipboard }
        if used.contains(.before) || used.contains(.after), let target {
            let around = target.surroundingText(TemplateValues.surroundingLimit)
            if used.contains(.before) { v.before = around.before }
            if used.contains(.after) { v.after = around.after }
        }
        if used.contains(.date) { v.date = Date().formatted(date: .complete, time: .shortened) }
        return v
    }

    /// What a script gets, from the same places. Something allowed that isn't there,
    /// such as the address outside a browser, is an empty string.
    static func input(selection: String, permissions: Set<Permission>, target: TargetSnapshot?, clipboard: String?) -> [String: ScriptValue] {
        var input: [String: ScriptValue] = ["selection": .string(selection), "date": .string(Date().ISO8601Format())]
        if permissions.contains(.app) {
            input["app"] = .string(target?.appName ?? "")
            input["windowTitle"] = .string(target?.windowTitle ?? "")
        }
        if permissions.contains(.url) { input["url"] = .string(target?.webURL() ?? "") }
        if permissions.contains(.clipboard) { input["clipboard"] = .string(clipboard ?? "") }
        if permissions.contains(.surroundingText) {
            let around = target?.surroundingText(TemplateValues.surroundingLimit)
            input["before"] = .string(around?.before ?? "")
            input["after"] = .string(around?.after ?? "")
        }
        return input
    }
}
