import AppKit
import QuickTransformCore

/// Collects only the context each command opted into (design §7.1, §11).
@MainActor
enum ContextCollector {
    /// `clipboard` is the pasteboard text as it was when the shortcut fired.
    static func values(selection: String, options: QuickTransformCore.ContextOptions,
                       target: TargetSnapshot?, clipboard: String?) -> TemplateValues {
        var v = TemplateValues(selection: selection)
        if options.appName { v.app = target?.appName }
        if options.windowTitle { v.windowTitle = target?.windowTitle }
        if options.url { v.url = target?.webURL() }
        if options.clipboard { v.clipboard = clipboard }
        if let n = options.surroundingText, n > 0, let target {
            let around = target.surroundingText(n)
            v.before = around.before
            v.after = around.after
        }
        if options.dateTime {
            v.date = Date().formatted(date: .complete, time: .shortened)
        }
        return v
    }
}
