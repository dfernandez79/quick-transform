import Foundation

/// Reads what a script passes to its tools. A name that isn't known is an error,
/// because a typo would otherwise do something else in silence.
struct ToolOptions {
    private let tool: String
    private var values: [String: ScriptValue]

    init(_ value: ScriptValue?, tool: String, known: Set<String>) throws(ScriptError) {
        self.tool = tool
        switch value {
        case nil, .undefined: values = [:]
        case .object(let object): values = object.filter { $0.value != .undefined }
        case let value?: throw ScriptError("tools.\(tool) needs an object with options, not \(value.kind).")
        }
        if let unknown = values.keys.sorted().first(where: { !known.contains($0) }) {
            throw ScriptError("tools.\(tool) doesn't have an option “\(unknown)”.", forLog: "tools.\(tool) got an option it doesn't have.")
        }
    }

    func string(_ name: String) throws(ScriptError) -> String? {
        switch values[name] {
        case nil: return nil
        case .string(let text): return text
        case let value?: throw wrong(name, "a string", value)
        }
    }

    func number(_ name: String) throws(ScriptError) -> Double? {
        switch values[name] {
        case nil: return nil
        case .number(let number) where number.isFinite: return number
        case let value?: throw wrong(name, "a number", value)
        }
    }

    /// Text or bytes.
    func data(_ name: String) throws(ScriptError) -> Data? {
        switch values[name] {
        case nil: return nil
        case .string(let text): return Data(text.utf8)
        case .bytes(let data): return data
        case let value?: throw wrong(name, "a string or bytes", value)
        }
    }

    func strings(_ name: String) throws(ScriptError) -> [String: String] {
        guard let value = values[name] else { return [:] }
        guard case .object(let object) = value else { throw wrong(name, "an object", value) }
        var strings: [String: String] = [:]
        for (key, value) in object {
            guard case .string(let text) = value else { throw wrong("\(name).\(key)", "a string", value, forLog: "\(name).…") }
            strings[key] = text
        }
        return strings
    }

    func choice<T: RawRepresentable & CaseIterable>(_ name: String, _ type: T.Type) throws(ScriptError) -> T? where T.RawValue == String {
        guard let text = try string(name) else { return nil }
        guard let choice = T(rawValue: text) else {
            throw ScriptError("tools.\(tool): “\(name)” can be \(T.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        return choice
    }

    private func wrong(_ name: String, _ needed: String, _ value: ScriptValue, forLog safeName: String? = nil) -> ScriptError {
        func message(_ name: String) -> String { "tools.\(tool): “\(name)” must be \(needed), not \(value.kind)." }
        return ScriptError(message(name), forLog: safeName.map(message))
    }
}

/// The arguments of each tool, checked.
public enum ScriptTools {
    static let modelOptions: Set = ["provider", "model", "prompt", "effort", "temperature", "maxOutputTokens"]
    static let shellOptions: Set = ["stdin", "output"]
    static let fetchOptions: Set = ["method", "headers", "body"]

    public static func modelRequest(_ arguments: [ScriptValue], kind: ResultKind) throws(ScriptError) -> (ProviderID, ModelRequest) {
        let tool = kind == .image ? "generateImage" : "generateText"
        let options = try ToolOptions(arguments.first, tool: tool, known: modelOptions)
        guard let prompt = try options.string("prompt"), !prompt.isEmpty else { throw ScriptError("tools.\(tool) needs a “prompt”.") }
        let model = try options.string("model") ?? ""
        guard let provider = try options.choice("provider", ProviderID.self) else {
            throw ScriptError("tools.\(tool) needs a “provider”: \(ProviderID.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        guard kind == .text || provider != .appleOnDevice else { throw ScriptError("tools.generateImage needs openRouter or openAI as its “provider”.") }
        guard !provider.hasModels || !model.isEmpty else { throw ScriptError("tools.\(tool) needs a “model” for \(provider.label).") }
        let tokens = try options.number("maxOutputTokens")
        if let tokens, tokens < 1 || tokens > 10_000_000 { throw ScriptError("tools.\(tool): “maxOutputTokens” is out of range.") }
        return (provider, ModelRequest(model: model, prompt: prompt, effort: try options.choice("effort", ReasoningEffort.self),
                                       temperature: try options.number("temperature"), maxOutputTokens: tokens.map { Int($0) }, resultKind: kind))
    }

    public static func commandCall(_ arguments: [ScriptValue]) throws(ScriptError) -> (name: String, text: String) {
        guard arguments.count == 2, case .string(let name) = arguments[0], case .string(let text) = arguments[1] else {
            throw ScriptError("tools.runCommand needs the name of a command and the text to give it.")
        }
        return (name, text)
    }

    /// The command to run, by its exact name. `running` are those further up, which
    /// can't run again inside themselves.
    public static func command(_ name: String, in commands: [Command], running: [UUID]) throws(ScriptError) -> Command {
        let found = commands.filter { $0.name == name }
        guard let command = found.first else { throw ScriptError("There is no command called “\(name)”.", forLog: "There is no command with the name the script gave.") }
        guard found.count == 1 else {
            throw ScriptError("There are \(found.count) commands called “\(name)”. Give them different names.",
                              forLog: "There are \(found.count) commands with the name the script gave.")
        }
        guard command.enabled else { throw ScriptError("“\(name)” is turned off.", forLog: "A command the script runs is turned off.") }
        guard !running.contains(command.id) else {
            throw ScriptError("“\(name)” is already running and can’t run recursively.",
                              forLog: "A command the script runs is already running, so it can't run again inside itself.")
        }
        return command
    }

    /// The error of a script this Mac may not run. `nested` when another script runs it.
    public static func needsApproval(_ command: Command, nested: Bool) -> ScriptError {
        var error = ScriptError("“\(command.displayName)” needs your approval to run",
                                forLog: nested ? "A command the script runs needs your approval to run" : nil)
        error.needsApproval = command.id
        return error
    }

    public struct ShellCall: Sendable, Equatable {
        public var command: String
        public var stdin: Data
        public var bytes: Bool
    }

    private enum ShellOutput: String, CaseIterable { case text, bytes }

    public static func shellCall(_ arguments: [ScriptValue]) throws(ScriptError) -> ShellCall {
        guard case .string(let command)? = arguments.first, !command.isEmpty else { throw ScriptError("tools.shell needs a command.") }
        guard !command.contains("\0") else { throw ScriptError("tools.shell commands can’t contain null bytes. Pass text via “stdin”.") }
        let options = try ToolOptions(arguments.dropFirst().first, tool: "shell", known: shellOptions)
        return ShellCall(command: command, stdin: try options.data("stdin") ?? Data(),
                         bytes: try options.choice("output", ShellOutput.self) == .bytes)
    }

    public static func shellValue(_ output: ScriptShell.Output, bytes: Bool) -> ScriptValue {
        .object([
            "stdout": bytes ? .bytes(output.stdout) : .string(String(decoding: output.stdout, as: UTF8.self)),
            "stderr": .string(String(decoding: output.stderr, as: UTF8.self)),
        ])
    }

    public static func fetchRequest(_ arguments: [ScriptValue]) throws(ScriptError) -> ScriptFetch.Request {
        guard case .string(let url)? = arguments.first else { throw ScriptError("tools.fetch needs an address.") }
        let options = try ToolOptions(arguments.dropFirst().first, tool: "fetch", known: fetchOptions)
        var request = ScriptFetch.Request(url: url)
        request.body = try options.data("body")
        request.method = try options.string("method")?.uppercased() ?? "GET"
        request.headers = try options.strings("headers")
        if request.body != nil, ["GET", "HEAD"].contains(request.method) {
            throw ScriptError("tools.fetch can’t send a body with \(request.method). Use a method like POST.")
        }
        return request
    }

    public static func fetchValue(_ response: ScriptFetch.Response) -> ScriptValue {
        .object(["status": .number(Double(response.status)), "url": .string(response.url),
                 "headers": .object(response.headers.mapValues(ScriptValue.string)), "body": .bytes(response.body)])
    }
}
