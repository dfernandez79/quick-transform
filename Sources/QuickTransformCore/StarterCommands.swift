import Foundation

/// The commands seeded on first launch (design §7.2). They use the on-device
/// model so they work without an API key, and share one shortcut so the
/// chooser is discoverable.
public enum StarterCommands {
    static let rewriteRules = "Return only the rewritten text, with no preamble, quotes, or explanation. Keep the original language unless asked otherwise."

    public static var all: [Command] {
        let combo = KeyCombo.defaultHyperBackslash
        return [
            Command(
                name: "Fix grammar", shortcut: combo, order: 0,
                action: .prompt(PromptAction(
                    provider: .appleOnDevice,
                    instructions: "You fix spelling, grammar and punctuation. Change as little as possible and keep the author's voice and formatting. " + rewriteRules,
                    template: "Fix the grammar:\n\n{{selection}}")),
                output: .replace),
            Command(
                name: "Summarize", shortcut: combo, order: 1,
                action: .prompt(PromptAction(
                    provider: .appleOnDevice,
                    instructions: "You write short, faithful summaries. Return only the summary.",
                    template: "Summarize the following text in a few sentences:\n\n{{selection}}")),
                output: .clipboard),
            Command(
                name: "Make concise", shortcut: combo, order: 2,
                action: .prompt(PromptAction(
                    provider: .appleOnDevice,
                    instructions: "You make text shorter and clearer without losing meaning. " + rewriteRules,
                    template: "Make this more concise:\n\n{{selection}}")),
                output: .replace),
            Command(
                name: "Translate to English", shortcut: combo, order: 3,
                action: .prompt(PromptAction(
                    provider: .appleOnDevice,
                    instructions: "You are a translator. Translate into natural English. Return only the translation.",
                    template: "Translate to English:\n\n{{selection}}")),
                output: .replace),
        ]
    }
}
