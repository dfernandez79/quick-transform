import Foundation

/// Text output post-processing (design §10). Each step can be turned off per command.
/// Only whitespace: what the answer says is up to the prompt.
public enum PostProcessor {
    public static func apply(_ options: PostProcess, to output: String, originalSelection: String) -> String {
        var text = output
        if options.trim {
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if options.matchTrailingNewline {
            let wantsNewline = originalSelection.hasSuffix("\n")
            while text.hasSuffix("\n") { text.removeLast() }
            if wantsNewline { text += "\n" }
        }
        return text
    }
}
