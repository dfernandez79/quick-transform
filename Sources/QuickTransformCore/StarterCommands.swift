import Foundation

/// The commands seeded on first launch (design §7.2). The prompts use the
/// on-device model, so they work without an API key, and the scripts work
/// without Apple Intelligence too. Each shortcut has several commands, so the
/// chooser is discoverable.
public enum StarterCommands {
    /// `⌃⌥\` for prompts. Two neighboring modifiers are easy to hold, and
    /// neither macOS nor Rectangle uses these two shortcuts by default.
    public static let textShortcut = KeyCombo(keyCode: 42, modifiers: [.control, .option], key: "\\")
    /// `⌃⌥L` for lists and lines.
    public static let linesShortcut = KeyCombo(keyCode: 37, modifiers: [.control, .option], key: "L")

    /// The text commands come first: the welcome window's practice page uses the
    /// first shortcut, on a text with mistakes to fix.
    public static var all: [Command] {
        group(textShortcut, [
            prompt("Fix Spelling and Grammar", """
            Act as a spelling and grammar corrector. Reply only with the rewritten text and nothing else.

            Strictly follow these rules:
            - Correct spelling, grammar, and punctuation
            - Change as little as possible, and keep the author's voice and formatting
            - ALWAYS detect and maintain the original language of the given text
            - NEVER surround the rewritten text with quotes
            - Don't replace URLs with markdown links
            - Don't change emojis
            - Don't add em dashes (—); keep any that are already in the text

            Text to rewrite:
            {{selection}}

            Rewritten text:
            """),
            prompt("Make Concise", """
            Make the text shorter and clearer without losing meaning. Reply only with the rewritten text and nothing else.

            Strictly follow these rules:
            - ALWAYS detect and maintain the original language of the given text
            - NEVER surround the rewritten text with quotes
            - Don't replace URLs with markdown links
            - Don't add em dashes (—); keep any that are already in the text

            Text to rewrite:
            {{selection}}

            Rewritten text:
            """),
            prompt("Translate to English", """
            Translate the text into natural English. Reply only with the translation and nothing else.

            Text:
            {{selection}}

            English:
            """),
            prompt("Summarize", """
            Summarize the text as a short plain-text list. Reply only with the list and nothing else.

            Strictly follow these rules:
            - Write one main point per line, and merge the ones that repeat
            - ALWAYS write in the original language of the given text

            Example output:
            - First point
            - Second point

            Text to summarize:
            {{selection}}
            """, output: .clipboard),
        ]) + group(linesShortcut, [
            script("Itemize with Dashes", #"""
            // Skips blank lines and keeps the indentation.
            export default function (input) {
              return input.selection.replace(/^([ \t]*)(?=\S)/gm, "$1- ");
            }
            """#),
            script("Itemize with Numbers", #"""
            // Skips blank lines and keeps the indentation.
            export default function (input) {
              let number = 0;
              return input.selection.replace(/^[ \t]*(?=\S)/gm, (indent) => `${indent}${++number}. `);
            }
            """#),
            script("Itemize with Checkboxes", #"""
            // Skips blank lines and keeps the indentation.
            export default function (input) {
              return input.selection.replace(/^([ \t]*)(?=\S)/gm, "$1- [ ] ");
            }
            """#),
            script("Sort Lines Ascending", #"""
            // Ignores case and accents.
            export default function (input) {
              const key = (line) => line.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase();
              const compare = (a, b) => (a < b ? -1 : a > b ? 1 : 0);
              const end = input.selection.match(/(\r?\n)*$/)[0]; // stays at the end
              const lines = input.selection.slice(0, input.selection.length - end.length).split(/\r?\n/);
              return lines.sort((a, b) => compare(key(a), key(b)) || compare(a, b)).join("\n") + end;
            }
            """#),
        ])
    }

    private static func prompt(_ name: String, _ text: String, output: OutputMode = .replace) -> Command {
        Command(name: name, action: .prompt(PromptAction(provider: .appleOnDevice, prompt: text)), output: output)
    }

    /// Without permissions: the app approves these when it seeds them.
    private static func script(_ name: String, _ code: String) -> Command {
        Command(name: name, action: .script(ScriptAction(script: code)))
    }

    private static func group(_ shortcut: KeyCombo, _ commands: [Command]) -> [Command] {
        commands.enumerated().map { order, command in
            var command = command
            command.shortcut = shortcut
            command.order = order
            return command
        }
    }
}
