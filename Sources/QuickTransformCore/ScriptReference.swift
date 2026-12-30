/// What the editor's quick reference says a script can use (design §3.6). The tests
/// compare it with the permissions and the options of the tools.
public enum ScriptReference {
    public struct Entry: Sendable, Equatable {
        /// In TypeScript's notation: "input.url: string".
        public var signature: String
        public var note: String?

        init(_ signature: String, _ note: String? = nil) {
            self.signature = signature
            self.note = note
        }
    }

    public struct Section: Sendable, Equatable {
        public var title: String
        /// What must be on to use it. Nil for what every script has.
        public var permission: Permission?
        public var entries: [Entry]
    }

    public static let sections: [Section] = [
        Section(title: "Script", entries: [
            Entry("export default async function (input, tools) { … }",
                  "Returns the result. Tools return promises, so use await. If a tool fails, it throws an error."),
        ]),
        Section(title: "Result", entries: [
            Entry("string", "Plain text, used exactly as returned."),
            Entry("{ type: string, data: string | Uint8Array }", "Content with a MIME type, such as \"image/png\". Goes to the clipboard."),
            Entry("[{ type, data }, …]", "The same content in several formats. Goes to the clipboard."),
        ]),
        Section(title: "Always available", entries: [
            Entry("input.selection: string"),
            Entry("input.date: string", "The current date and time, in ISO 8601."),
            Entry("console.log(...values)", "Writes to the run’s log entry."),
        ]),
    ] + Permission.allCases.map { Section(title: $0.label, permission: $0, entries: entries(for: $0)) }

    public static let footer = "Imports, timers and Intl are not available."

    private static func entries(for permission: Permission) -> [Entry] {
        switch permission {
        case .app: [Entry("input.app: string"), Entry("input.windowTitle: string")]
        case .url: [Entry("input.url: string", "The address of the web page, or an empty string.")]
        case .clipboard: [Entry("input.clipboard: string")]
        case .surroundingText: [
            Entry("input.before: string"),
            Entry("input.after: string", "The text around the selection, up to 4,000 characters on each side."),
        ]
        case .models: [
            Entry("""
            tools.generateText({
              provider: \(choices(ProviderID.allCases)),
              model: string,
              prompt: string,
              effort?: \(choices(ReasoningEffort.allCases.prefix(4))) |
                \(choices(ReasoningEffort.allCases.dropFirst(4))),
              temperature?: number,
              maxOutputTokens?: number,
            }): Promise<string>
            """, "Leave out “model” with \"appleOnDevice\"."),
            Entry("tools.generateImage(options): Promise<{ type, data }>",
                  "Takes the same options, except \"appleOnDevice\". A script can return the image as it is."),
        ]
        case .commands: [
            Entry("tools.runCommand(name: string, text: string): Promise<result>",
                  "Runs a command by its exact name and gives its result: a string, { type, data }, or a list of them."),
        ]
        case .network: [
            Entry("""
            tools.fetch(url: string, {
              method?: string,
              headers?: { [name]: string },
              body?: string | Uint8Array,
            }): Promise<response>
            """, "Only https, and only the allowed hosts if there are any."),
            Entry("""
            response: {
              ok: boolean,
              status: number,
              url: string,
              headers: { get(name): string | null },
              text(): Promise<string>,
              json(): Promise<any>,
              bytes(): Promise<Uint8Array>,
            }
            """),
        ]
        case .shell: [
            Entry("""
            tools.shell(command: string, {
              stdin?: string | Uint8Array,
              output?: "text" | "bytes",
            }): Promise<{ stdout, stderr }>
            """, "Runs in your login shell and home folder. Pass text through “stdin”: inside the command, it could run as code. With \"bytes\", “stdout” is a Uint8Array."),
        ]
        }
    }

    private static func choices<T: RawRepresentable>(_ values: some Sequence<T>) -> String where T.RawValue == String {
        values.map { "\"\($0.rawValue)\"" }.joined(separator: " | ")
    }
}
