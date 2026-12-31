/// What the editor's quick reference says a script can use (design §3.6). The tests
/// compare it with the permissions and the options of the tools.
public enum ScriptReference {
    /// The texts are Markdown, for the names in `code` and what is **important**.
    public struct Entry: Sendable, Equatable {
        /// In TypeScript's notation, "input.url: string", or the name of a tool.
        public var signature: String
        /// What must be on to use it. Nil for what every script has.
        public var permission: Permission?
        public var summary: String
        /// Only tools have one.
        public var example: String?
        public var notes: [String] = []
    }

    public struct Section: Sendable, Equatable {
        public var title: String
        public var intro: String?
        public var example: String?
        public var entries: [Entry] = []
        public var footer: String?
    }

    public static let sections: [Section] = [
        Section(title: "Script", intro: "Export a default function whose return value serves as the command result.", example: """
            export default async function (input, tools) {
              const text = input.selection.trim();
              return text.toUpperCase();
            }
            """),
        Section(title: "Input", entries: [
            Entry(signature: "input.selection: string", summary: "The selected text. Empty if nothing is selected."),
            Entry(signature: "input.date: string", summary: "The current date and time, in ISO 8601."),
        ] + Permission.allCases.filter { !$0.isTool }.flatMap(entries)),
        Section(title: "Tools",
                intro: "Tools return promises, so use await. A failure will throw an error that stops the script unless you catch it.",
                entries: Permission.allCases.filter(\.isTool).flatMap(entries)),
        Section(title: "Return", entries: [
            Entry(signature: "string", summary: "Plain text, used exactly as returned. Only this can replace the selection."),
            Entry(signature: "{ type: string, data: string | Uint8Array }",
                  summary: "Content with a MIME type, such as \"image/png\". Goes to the clipboard."),
            Entry(signature: "[{ type, data }, …]", summary: "The same content in several formats. Goes to the clipboard."),
        ]),
        Section(title: "Good to know", entries: [
            Entry(signature: "console.log(...values)",
                  summary: "Writes to the run’s log entry. To view the log, Option-click the app icon, then choose “Run Log…”."),
        ], footer: "Imports, timers and Intl are not available."),
    ]

    private static func entries(for permission: Permission) -> [Entry] {
        func input(_ name: String, _ summary: String) -> Entry {
            Entry(signature: "input.\(name): string", permission: permission, summary: summary)
        }
        func tool(_ name: String, _ summary: String, example: String, notes: [String]) -> Entry {
            Entry(signature: "tools.\(name)", permission: permission, summary: summary, example: example, notes: notes)
        }
        switch permission {
        case .app: return [input("app", "The name of the app you are in."), input("windowTitle", "The title of its window.")]
        case .url: return [input("url", "The address of the web page, or an empty string.")]
        case .clipboard: return [input("clipboard", "The text on the clipboard.")]
        case .surroundingText: return [
            input("before", "Up to 4,000 characters before the selection."),
            input("after", "Up to 4,000 characters after the selection."),
        ]
        case .models: return [
            tool("generateText", "Sends a prompt to a model and gives its answer as a string.", example: #"""
                const answer = await tools.generateText({
                  provider: "openRouter",
                  model: "vendor/model",
                  prompt: "Summarize this:\n\n" + input.selection,
                });
                """#, notes: [
                "`provider` is \(choices(ProviderID.allCases)).",
                "`model` is required, except with \"appleOnDevice\", which takes none.",
                "`effort` (optional) is \(choices(ReasoningEffort.allCases)).",
                "`temperature` and `maxOutputTokens` (optional) are numbers.",
            ]),
            tool("generateImage", "Makes an image that the script can return as it is.", example: """
                return await tools.generateImage({
                  provider: "openAI",
                  model: "model",
                  prompt: input.selection,
                });
                """, notes: ["Takes the same options as generateText, but not \"appleOnDevice\"."]),
        ]
        case .commands: return [
            tool("runCommand", "Runs another command on some text and gives its result.",
                 example: "const fixed = await tools.runCommand(\"Fix grammar\", input.selection);",
                 notes: ["Use the command’s exact name. It must be turned on, and it can’t run itself again."]),
        ]
        case .network: return [
            tool("fetch", "Makes a web request. Only https, and only the allowed hosts if there are any.", example: """
                const response = await tools.fetch("https://example.com/api", {
                  method: "POST",
                  headers: { "Content-Type": "application/json" },
                  body: JSON.stringify({ text: input.selection }),
                });
                const result = await response.json();
                """, notes: [
                "All options can be left out. The method is then GET, which can’t have a body.",
                "The response has `ok`, `status`, `url` and `headers.get(name)`.",
                "Read its body with `await` and `text()`, `json()` or `bytes()`.",
            ]),
        ]
        case .shell: return [
            tool("shell", "Runs a command in your login shell and home folder.", example: """
                const { stdout, stderr } = await tools.shell("sort -u", {
                  stdin: input.selection,
                });
                """, notes: [
                "**Pass text through `stdin`.** Inside the command, it could run as code.",
                "Add `output: \"bytes\"` to get `stdout` as a Uint8Array.",
                "An exit status other than 0 is an error.",
            ]),
        ]
        }
    }

    /// "a", "b" or "c".
    private static func choices<T: RawRepresentable>(_ values: [T]) -> String where T.RawValue == String {
        let quoted = values.map { "\"\($0.rawValue)\"" }
        return quoted.dropLast().joined(separator: ", ") + " or " + (quoted.last ?? "")
    }
}
