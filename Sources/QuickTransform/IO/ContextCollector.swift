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
}
