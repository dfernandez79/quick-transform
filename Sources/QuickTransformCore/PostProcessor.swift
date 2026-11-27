import Foundation

/// Text output post-processing (design §10). Each step can be turned off per command.
public enum PostProcessor {
    public static func apply(_ options: PostProcess, to output: String, originalSelection: String) -> String {
        var text = output
        if options.trim {
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Preamble first, so "Here is the code:\n```…```" loses both.
        if options.stripPreamble {
            text = stripPreamble(text)
        }
        if options.stripCodeFence {
            text = stripWrappingFence(text)
        }
        if options.matchTrailingNewline {
            let wantsNewline = originalSelection.hasSuffix("\n")
            while text.hasSuffix("\n") { text.removeLast() }
            if wantsNewline { text += "\n" }
        }
        return text
    }

    /// Removes a code fence only when it wraps the whole response.
    static func stripWrappingFence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```"), trimmed.hasSuffix("```"), trimmed.count >= 6 else { return text }
        var lines = trimmed.components(separatedBy: "\n")
        guard lines.count >= 2 else { return text }
        let opening = lines.removeFirst()
        // The opening line may carry a language tag, but nothing after it.
        guard opening.dropFirst(3).allSatisfy({ $0.isLetter || $0.isNumber || "+-_#.".contains($0) }) else { return text }
        guard lines.last?.trimmingCharacters(in: .whitespaces) == "```" else { return text }
        lines.removeLast()
        // A second fence inside means the response holds several blocks; leave it.
        if lines.contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }) { return text }
        return lines.joined(separator: "\n")
    }

    /// Drops a single chatty lead-in line such as "Here is the corrected text:".
    static func stripPreamble(_ text: String) -> String {
        guard let newline = text.firstIndex(of: "\n") else { return text }
        let first = text[..<newline].trimmingCharacters(in: .whitespaces)
        let lower = first.lowercased()
        let starters = ["here is", "here's", "here are", "sure", "certainly", "of course"]
        guard first.hasSuffix(":"), first.count <= 100, starters.contains(where: { lower.hasPrefix($0) }) else { return text }
        let rest = text[text.index(after: newline)...].drop(while: { $0 == "\n" })
        return rest.isEmpty ? text : String(rest)
    }
}
