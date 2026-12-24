import CQuickJS
import Foundation

/// A value that crosses between a script and the app. Only plain values do, so
/// the engine could move to another process (docs/adr/0001).
public enum ScriptValue: Sendable, Equatable {
    case undefined
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case bytes(Data)
    case array([ScriptValue])
    case object([String: ScriptValue])

    /// For error messages.
    var kind: String {
        switch self {
        case .undefined: "nothing"
        case .null: "null"
        case .bool: "true or false"
        case .number: "a number"
        case .string: "a string"
        case .bytes: "bytes"
        case .array: "a list"
        case .object: "an object"
        }
    }
}

public struct ScriptError: Error, Sendable, Equatable, LocalizedError {
    public var message: String
    /// Where in the script, from 1.
    public var line: Int?
    /// The script wrote the message or something in it, so it can hold the user's text.
    public var isFromScript = false
    /// What the log can say instead of a message like that, without the script's part.
    public var forLog: String?
    /// The command that has to be approved first.
    public var needsApproval: UUID?

    /// Give `forLog` when the message quotes something from the script.
    public init(_ message: String, line: Int? = nil, forLog: String? = nil) {
        self.message = message
        self.line = line
        self.forLog = forLog
        isFromScript = forLog != nil
    }

    public var errorDescription: String? { withLine(message) }

    private func withLine(_ text: String) -> String { line.map { "\(text) (line \($0))" } ?? text }

    /// The error a script gets when one of its tools fails with this one.
    var insideScript: ScriptError {
        var error = self
        (error.message, error.forLog, error.line) = (withLine(message), forLog.map(withLine), nil)
        return error
    }
}

/// Runs a script in a QuickJS engine of its own, which is gone when it ends.
public struct ScriptEngine: Sendable {
    /// Runs a tool. It throws what the script gets as an exception.
    public typealias Tool = @Sendable ([ScriptValue]) async throws -> ScriptValue

    public var input: [String: ScriptValue]
    public var tools: [String: Tool]
    /// Properties of `input` and `tools` that are off, with the error for using them.
    public var offInputs: [String: String]
    public var offTools: [String: String]
    /// Called with each line of `console.log`, from the script's thread.
    public var log: @Sendable (String) -> Void
    public var memoryLimit = 256 << 20

    public init(input: [String: ScriptValue], tools: [String: Tool] = [:], offInputs: [String: String] = [:],
                offTools: [String: String] = [:], log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.input = input
        self.tools = tools
        self.offInputs = offInputs
        self.offTools = offTools
        self.log = log
    }

    /// Calls the script's default export and waits for what it returns. Cancelling
    /// the task interrupts the script, even in an endless loop, and its tools.
    public func run(_ script: String) async throws -> ScriptValue {
        let mailbox = Mailbox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                // Its own thread: the engine measures the stack from where it starts,
                // and a script can block for a long time.
                let thread = Thread {
                    let session = Session(engine: self, mailbox: mailbox)
                    let result = Result { try session.run(script) }
                    session.close()
                    continuation.resume(with: result)
                }
                thread.name = "Script"
                thread.stackSize = 4 << 20
                thread.start()
            }
        } onCancel: {
            mailbox.cancel()
        }
    }

    /// The error in a script that can't be loaded, or nil. Doesn't run it.
    public static func check(_ script: String) async -> ScriptError? {
        await withCheckedContinuation { continuation in
            let thread = Thread {
                let session = Session(engine: ScriptEngine(input: [:]), mailbox: Mailbox())
                let error = session.check(script)
                session.close()
                continuation.resume(returning: error)
            }
            thread.stackSize = 4 << 20
            thread.start()
        }
    }
}

/// How finished tools reach the script's thread, and how it is told to stop.
private final class Mailbox: @unchecked Sendable {
    private let condition = NSCondition()
    private var finished: [(id: Int32, result: Result<ScriptValue, any Error>)] = []
    private var cancelled = false

    var isCancelled: Bool { condition.withLock { cancelled } }

    func cancel() {
        condition.withLock {
            cancelled = true
            condition.signal()
        }
    }

    func post(_ id: Int32, _ result: Result<ScriptValue, any Error>) {
        condition.withLock {
            finished.append((id, result))
            condition.signal()
        }
    }

    /// Waits for a tool to finish. Nil when cancelled.
    func next() -> (id: Int32, result: Result<ScriptValue, any Error>)? {
        condition.withLock {
            while finished.isEmpty, !cancelled { condition.wait() }
            return cancelled ? nil : finished.removeFirst()
        }
    }
}

/// One engine. Everything here happens on the script's thread.
private final class Session {
    private static let scriptName = "script.js"
    private static let maxDepth = 64
    /// How many values one conversion may give. Results and arguments have a few.
    private static let maxValues = 1 << 20

    private struct Call {
        var resolve: JSValue
        var reject: JSValue
        var task: Task<Void, Never>
        /// What its arguments take while it runs.
        var bytes: Int
    }

    private let engine: ScriptEngine
    private let mailbox: Mailbox
    private let runtime: OpaquePointer
    private let context: OpaquePointer
    private var calls: [Int32: Call] = [:]
    private var lastCall: Int32 = 0
    /// The errors this app made, by message. Any other comes from the script.
    private var ownErrors: [String: ScriptError] = [:]
    /// What is left for the value being copied out of the engine, whose memory limit
    /// doesn't count the copies.
    private var valuesLeft = 0, bytesLeft = 0
    /// What the arguments of unfinished tools take.
    private var pendingBytes = 0

    /// Runs before the script, and builds what it sees. Gives a function that calls
    /// the script's default export. What is off throws when it is read; it isn't
    /// enumerable, so copying `input` works.
    private static let prelude = """
    (function (call, print, decode, input, toolNames, offInputs, offTools) {
      "use strict";
      const off = (object, messages) => {
        for (const name of Object.keys(messages))
          Object.defineProperty(object, name, { get() { throw new Error(messages[name]); } });
      };
      const tools = {};
      for (const name of toolNames) tools[name] = (...args) => call(name, args);
      if (tools.fetch) {
        tools.fetch = async (...args) => {
          const { status, url, headers, body } = await call("fetch", args);
          return {
            status, url, ok: status >= 200 && status < 300,
            headers: { get: (name) => headers[String(name).toLowerCase()] ?? null },
            bytes: async () => body,
            text: async () => decode(body),
            json: async () => JSON.parse(decode(body)),
          };
        };
      }
      off(input, offInputs);
      off(tools, offTools);
      const show = (value) => {
        if (typeof value === "string") return value;
        if (value instanceof Error) return String(value);
        try { return JSON.stringify(value) ?? String(value); } catch { return String(value); }
      };
      const log = (...values) => print(values.map(show).join(" "));
      globalThis.console = { log, info: log, warn: log, error: log, debug: log };
      return async (transform) => await transform(input, tools);
    })
    """

    init(engine: ScriptEngine, mailbox: Mailbox) {
        self.engine = engine
        self.mailbox = mailbox
        runtime = JS_NewRuntime()
        JS_SetMemoryLimit(runtime, engine.memoryLimit)
        JS_SetMaxStackSize(runtime, 1 << 20)
        context = JS_NewContext(runtime)
        JS_SetContextOpaque(context, Unmanaged.passUnretained(self).toOpaque())
        JS_SetInterruptHandler(runtime, { _, opaque in
            Unmanaged<Mailbox>.fromOpaque(opaque!).takeUnretainedValue().isCancelled ? 1 : 0
        }, Unmanaged.passUnretained(mailbox).toOpaque())
        for message in [engine.offInputs, engine.offTools].flatMap(\.values) { ownErrors[message] = ScriptError(message) }
    }

    func close() {
        for call in calls.values {
            call.task.cancel()
            JS_FreeValue(context, call.resolve)
            JS_FreeValue(context, call.reject)
        }
        calls = [:]
        JS_FreeContext(context)
        JS_FreeRuntime(runtime)
    }

    func check(_ script: String) -> ScriptError? {
        let module = compile(script)
        defer { JS_FreeValue(context, module) }
        return JS_IsException(module) ? scriptError() : nil
    }

    func run(_ script: String) throws -> ScriptValue {
        let start = try makeStart()
        defer { JS_FreeValue(context, start) }

        let module = compile(script)
        guard !JS_IsException(module) else { throw failure() }
        let definition = qt_module(module)
        let loaded = JS_EvalFunction(context, module) // frees the module's value
        defer { JS_FreeValue(context, loaded) }
        guard !JS_IsException(loaded) else { throw failure() }
        JS_FreeValue(context, try settle(loaded))

        let namespace = JS_GetModuleNamespace(context, definition)
        defer { JS_FreeValue(context, namespace) }
        var transform = JS_GetPropertyStr(context, namespace, "default")
        defer { JS_FreeValue(context, transform) }
        guard JS_IsFunction(context, transform) else {
            if JS_IsException(transform) { throw failure() }
            throw ScriptError("The script needs “export default” with a function.")
        }
        let promise = JS_Call(context, start, qt_undefined(), 1, &transform)
        defer { JS_FreeValue(context, promise) }
        guard !JS_IsException(promise) else { throw failure() }
        let result = try settle(promise)
        defer { JS_FreeValue(context, result) }
        return try convert(result)
    }

    private func compile(_ script: String) -> JSValue {
        evaluate(script, name: Self.scriptName, flags: qt_eval_module())
    }

    private func evaluate(_ code: String, name: String, flags: Int32) -> JSValue {
        // The engine wants a zero after the code, which withCString adds. The code can
        // hold others, so they don't say where it ends.
        code.withCString { JS_Eval(context, $0, code.utf8.count, name, flags) }
    }

    /// The function from the prelude that calls the script.
    private func makeStart() throws -> JSValue {
        let prelude = evaluate(Self.prelude, name: "app", flags: qt_eval_global())
        defer { JS_FreeValue(context, prelude) }
        guard !JS_IsException(prelude) else { throw failure() }
        var arguments = [
            JS_NewCFunctionData(context, { context, _, count, arguments, _, _ in Session.of(context).startTool(count, arguments) }, 0, 0, 0, nil),
            JS_NewCFunctionData(context, { context, _, count, arguments, _, _ in Session.of(context).printLine(count, arguments) }, 0, 0, 0, nil),
            JS_NewCFunctionData(context, { context, _, count, arguments, _, _ in Session.of(context).decodeText(count, arguments) }, 0, 0, 0, nil),
            make(.object(engine.input)),
            make(.array(engine.tools.keys.sorted().map(ScriptValue.string))),
            make(.object(engine.offInputs.mapValues(ScriptValue.string))),
            make(.object(engine.offTools.mapValues(ScriptValue.string))),
        ]
        defer { arguments.forEach { JS_FreeValue(context, $0) } }
        let start = JS_Call(context, prelude, qt_undefined(), Int32(arguments.count), &arguments)
        guard !JS_IsException(start) else { throw failure() }
        return start
    }

    private static func of(_ context: OpaquePointer?) -> Session {
        Unmanaged<Session>.fromOpaque(JS_GetContextOpaque(context)).takeUnretainedValue()
    }

    /// Runs the script until the promise has a value, which the caller frees.
    private func settle(_ promise: JSValue) throws -> JSValue {
        while true {
            var jobContext: OpaquePointer?
            while true {
                let status = JS_ExecutePendingJob(runtime, &jobContext)
                if status == 0 { break }
                if status < 0 { throw failure() }
            }
            switch JS_PromiseState(context, promise) {
            case JS_PROMISE_FULFILLED:
                return JS_PromiseResult(context, promise)
            case JS_PROMISE_REJECTED:
                let reason = JS_PromiseResult(context, promise)
                defer { JS_FreeValue(context, reason) }
                if mailbox.isCancelled { throw CancellationError() }
                throw describe(reason)
            case JS_PROMISE_PENDING:
                break
            default: // the module's value isn't a promise
                return JS_DupValue(context, promise)
            }
            guard !calls.isEmpty else {
                throw ScriptError("The script waits for something that never happens.")
            }
            guard let next = mailbox.next() else { throw CancellationError() }
            finish(next.id, next.result)
        }
    }

    // MARK: Functions the script calls

    private func startTool(_ count: Int32, _ arguments: UnsafeMutablePointer<JSValue>?) -> JSValue {
        guard count == 2, let arguments else { return qt_undefined() }
        let name: String, values: [ScriptValue]
        do {
            guard case .string(let toolName) = try convert(arguments[0]), case .array(let list) = try convert(arguments[1]) else { return qt_undefined() }
            (name, values) = (toolName, list)
        } catch { return throwError(error) }
        let bytes = engine.memoryLimit - pendingBytes - bytesLeft
        guard let tool = engine.tools[name] else { return throwError(ScriptError("There is no tool called “\(name)”.")) }

        var functions = [qt_undefined(), qt_undefined()]
        let promise = JS_NewPromiseCapability(context, &functions)
        guard !JS_IsException(promise) else { return promise }
        lastCall += 1
        let id = lastCall
        let task = Task { [mailbox] in
            do { mailbox.post(id, .success(try await tool(values))) }
            catch { mailbox.post(id, .failure(error)) }
        }
        calls[id] = Call(resolve: functions[0], reject: functions[1], task: task, bytes: bytes)
        pendingBytes += bytes
        return promise
    }

    private func finish(_ id: Int32, _ result: Result<ScriptValue, any Error>) {
        guard let call = calls.removeValue(forKey: id) else { return }
        pendingBytes -= call.bytes
        defer {
            JS_FreeValue(context, call.resolve)
            JS_FreeValue(context, call.reject)
        }
        var argument: JSValue
        let settle: JSValue
        switch result {
        case .success(let value):
            argument = make(value)
            settle = call.resolve
        case .failure(let error):
            argument = makeError(error)
            settle = call.reject
        }
        let ignored = JS_Call(context, settle, qt_undefined(), 1, &argument)
        JS_FreeValue(context, ignored)
        JS_FreeValue(context, argument)
    }

    private func printLine(_ count: Int32, _ arguments: UnsafeMutablePointer<JSValue>?) -> JSValue {
        if count > 0, let arguments, case .string(let line)? = try? convert(arguments[0]) { engine.log(line) }
        return qt_undefined()
    }

    private func decodeText(_ count: Int32, _ arguments: UnsafeMutablePointer<JSValue>?) -> JSValue {
        guard count > 0, let arguments, case .bytes(let data)? = try? convert(arguments[0]) else { return make(.string("")) }
        return make(.string(String(decoding: data, as: UTF8.self)))
    }

    // MARK: Errors

    private func makeError(_ error: any Error) -> JSValue {
        let object = JS_NewError(context)
        let own = switch error {
        case let error as ScriptError: error.insideScript
        case let error as ProviderError: ScriptError(error.localizedDescription, forLog: error.forLog)
        default: ScriptError(error.localizedDescription, forLog: "A tool of the script failed.")
        }
        // Not one that a script wrote, in a command this one ran.
        if !own.isFromScript || own.forLog != nil { ownErrors[own.message] = own }
        JS_SetPropertyStr(context, object, "message", make(.string(own.message)))
        return object
    }

    private func throwError(_ error: any Error) -> JSValue { JS_Throw(context, makeError(error)) }

    /// The pending exception, or that the run was cancelled, which also ends with one.
    private func failure() -> any Error {
        let error = scriptError()
        return mailbox.isCancelled ? CancellationError() : error
    }

    private func scriptError() -> ScriptError {
        let exception = JS_GetException(context)
        defer { JS_FreeValue(context, exception) }
        return describe(exception)
    }

    private func describe(_ thrown: JSValue) -> ScriptError {
        // With no memory left there may not even be an error object.
        if JS_IsNull(thrown) { return ScriptError(Self.outOfMemory) }
        guard JS_IsError(thrown) else {
            var error = ScriptError(string(thrown) ?? "The script threw something that can't be shown.")
            error.isFromScript = true
            return error
        }
        let name = property("name", of: thrown), message = property("message", of: thrown) ?? ""
        if message == "out of memory" { return ScriptError(Self.outOfMemory) }
        let line = property("stack", of: thrown).flatMap(Self.line)
        // A plain Error is one the script or a tool made, with a message for the user.
        let isPlain = name == nil || name == "Error"
        if isPlain, var own = ownErrors[message] {
            own.line = line
            return own
        }
        let text = isPlain ? message : message.isEmpty ? name! : "\(name!): \(message)"
        var error = ScriptError(text.isEmpty ? "The script failed." : text, line: line)
        error.isFromScript = true
        return error
    }

    private static let outOfMemory = "The script used too much memory."

    /// The first line of the stack that is in the script: "at f (script.js:3:7)".
    private static func line(inStack stack: String) -> Int? {
        guard let match = stack.firstMatch(of: /script\.js:(\d+)/) else { return nil }
        return Int(match.output.1)
    }

    private func property(_ name: String, of object: JSValue) -> String? {
        let value = JS_GetPropertyStr(context, object, name)
        defer { JS_FreeValue(context, value) }
        return JS_IsString(value) ? string(value) : nil
    }

    private func string(_ value: JSValue) -> String? {
        var length = 0
        guard let characters = JS_ToCStringLen(context, &length, value) else {
            JS_FreeValue(context, JS_GetException(context))
            return nil
        }
        defer { JS_FreeCString(context, characters) }
        return String(decoding: UnsafeRawBufferPointer(start: characters, count: length), as: UTF8.self)
    }

    // MARK: Converting values

    /// Copies a value out of the engine. A small script can describe a huge one, so
    /// what the copy takes is limited too.
    private func convert(_ value: JSValue) throws -> ScriptValue {
        (valuesLeft, bytesLeft) = (Self.maxValues, engine.memoryLimit - pendingBytes)
        return try self.value(value, depth: 0)
    }

    private func spend(values: Int = 0, bytes: Int = 0) throws {
        valuesLeft -= values
        bytesLeft -= bytes
        guard valuesLeft >= 0, bytesLeft >= 0 else { throw ScriptError(Self.outOfMemory) }
    }

    private func value(_ value: JSValue, depth: Int) throws -> ScriptValue {
        if mailbox.isCancelled { throw CancellationError() }
        try spend(values: 1)
        if JS_IsException(value) { throw failure() }
        if JS_IsUndefined(value) { return .undefined }
        if JS_IsNull(value) { return .null }
        if JS_IsBool(value) { return .bool(JS_ToBool(context, value) == 1) }
        if JS_IsNumber(value) {
            var number = 0.0
            JS_ToFloat64(context, &number, value)
            return .number(number)
        }
        if JS_IsString(value) {
            var length = 0
            guard let characters = JS_ToCStringLen(context, &length, value) else { throw failure() }
            defer { JS_FreeCString(context, characters) }
            try spend(bytes: length)
            return .string(String(decoding: UnsafeRawBufferPointer(start: characters, count: length), as: UTF8.self))
        }
        guard JS_IsObject(value) else { throw ScriptError("A script can only pass text, numbers, bytes, lists and objects.") }
        guard depth < Self.maxDepth else { throw ScriptError("An object is nested too deeply, or contains itself.") }

        if JS_GetTypedArrayType(value) == JS_TYPED_ARRAY_UINT8.rawValue {
            var length = 0
            guard let bytes = JS_GetUint8Array(context, &length, value) else {
                // Null for an empty array, which isn't an error.
                JS_FreeValue(context, JS_GetException(context))
                return .bytes(Data())
            }
            try spend(bytes: length)
            return .bytes(Data(bytes: bytes, count: length))
        }
        if JS_IsArrayBuffer(value) {
            var length = 0
            guard let bytes = JS_GetArrayBuffer(context, &length, value) else {
                JS_FreeValue(context, JS_GetException(context))
                return .bytes(Data())
            }
            try spend(bytes: length)
            return .bytes(Data(bytes: bytes, count: length))
        }
        guard !JS_IsFunction(context, value) else { throw ScriptError("A script can't pass a function here.") }
        if JS_IsArray(value) {
            var length: Int64 = 0
            guard JS_GetLength(context, value, &length) == 0 else { throw failure() }
            // A list can be huge and empty.
            guard length <= valuesLeft else { throw ScriptError(Self.outOfMemory) }
            var list: [ScriptValue] = []
            for index in 0..<UInt32(length) {
                let item = JS_GetPropertyUint32(context, value, index)
                defer { JS_FreeValue(context, item) }
                list.append(try self.value(item, depth: depth + 1))
            }
            return .array(list)
        }
        var properties: UnsafeMutablePointer<JSPropertyEnum>?
        var count: UInt32 = 0
        guard JS_GetOwnPropertyNames(context, &properties, &count, value, JS_GPN_STRING_MASK | JS_GPN_ENUM_ONLY) == 0 else { throw failure() }
        defer { JS_FreePropertyEnum(context, properties, count) }
        var object: [String: ScriptValue] = [:]
        for index in 0..<Int(count) {
            guard let atom = properties?[index].atom, let name = JS_AtomToCString(context, atom) else { throw failure() }
            defer { JS_FreeCString(context, name) }
            let item = JS_GetProperty(context, value, atom)
            defer { JS_FreeValue(context, item) }
            try spend(bytes: strlen(name))
            object[String(cString: name)] = try self.value(item, depth: depth + 1)
        }
        return .object(object)
    }

    private func make(_ value: ScriptValue) -> JSValue {
        switch value {
        case .undefined: return qt_undefined()
        case .null: return qt_null()
        case .bool(let bool): return qt_bool(bool)
        case .number(let number): return JS_NewNumber(context, number)
        case .string(var text):
            return text.withUTF8 { bytes in
                bytes.withMemoryRebound(to: CChar.self) { JS_NewStringLen(context, $0.baseAddress ?? UnsafePointer(bitPattern: 1), $0.count) }
            }
        case .bytes(let data):
            return data.withUnsafeBytes { JS_NewUint8ArrayCopy(context, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        case .array(let list):
            let array = JS_NewArray(context)
            for (index, item) in list.enumerated() { JS_SetPropertyUint32(context, array, UInt32(index), make(item)) }
            return array
        case .object(let properties):
            let object = JS_NewObject(context)
            for (name, item) in properties { JS_SetPropertyStr(context, object, name, make(item)) }
            return object
        }
    }
}
