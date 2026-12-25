import Foundation
import UniformTypeIdentifiers

/// What a run produces, from a prompt or a script (design §7.3, §10).
public enum RunResult: Sendable, Equatable {
    case text(String)
    /// The same content in one or more formats, for the clipboard.
    case formats([ResultFormat])

    public init(_ result: ModelResult) {
        self = switch result {
        case .text(let text): .text(text)
        case .image(let data, let mediaType): .formats([ResultFormat(type: mediaType, data: data)])
        }
    }
}

public struct ResultFormat: Sendable, Equatable {
    /// A MIME type, such as `image/svg+xml`.
    public var type: String
    public var data: Data

    public init(type: String, data: Data) {
        self.type = type
        self.data = data
    }

    /// The type macOS has for the MIME type, or nil if it doesn't know it.
    public var contentType: UTType? {
        guard let type = UTType(mimeType: type.lowercased()), !type.isDynamic else { return nil }
        return type
    }
}

extension ScriptError {
    static func unknownType(_ type: String) -> ScriptError {
        ScriptError("macOS doesn't know the type “\(type)”.", forLog: "macOS doesn't know the type of the result.")
    }
}

extension RunResult {
    static let help = "Return a string, or an object like { type: \"image/png\", data: bytes }."

    /// Checks what a script returned.
    public init(script value: ScriptValue) throws(ScriptError) {
        switch value {
        case .string(let text):
            self = .text(text)
        case .object:
            let format = try Self.format(value)
            // Plain text is plain text, however it was returned.
            self = format.type == "text/plain" ? .text(String(decoding: format.data, as: UTF8.self)) : .formats([format])
        case .array(let values):
            guard !values.isEmpty else { throw ScriptError("The script returned an empty list. \(Self.help)") }
            var formats: [ResultFormat] = []
            for value in values {
                let format = try Self.format(value)
                guard !formats.contains(where: { $0.type == format.type }) else {
                    throw ScriptError("The script returned “\(format.type)” twice.", forLog: "The script returned a type twice.")
                }
                formats.append(format)
            }
            if formats.count == 1, formats[0].type == "text/plain" {
                self = .text(String(decoding: formats[0].data, as: UTF8.self))
            } else {
                self = .formats(formats)
            }
        case .undefined:
            throw ScriptError("The script returned nothing. \(Self.help)")
        case .null, .bool, .number, .bytes:
            throw ScriptError("The script returned \(value.kind). \(Self.help)")
        }
    }

    private static func format(_ value: ScriptValue) throws(ScriptError) -> ResultFormat {
        guard case .object(let object) = value, case .string(let type)? = object["type"], let content = object["data"] else {
            throw ScriptError("The script returned \(value.kind) without “type” and “data”. \(help)")
        }
        let data: Data
        switch content {
        case .string(let text): data = Data(text.utf8)
        case .bytes(let bytes): data = bytes
        default: throw ScriptError("“data” must be a string or bytes, not \(content.kind).")
        }
        // "text/html; charset=utf-8" is the same type as "text/html".
        let name = type.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces).lowercased()
        let format = ResultFormat(type: name, data: data)
        guard format.contentType != nil else { throw .unknownType(type) }
        return format
    }

    /// The value `tools.runCommand` and `tools.generateImage` return, which a
    /// script can return as it is.
    public var scriptValue: ScriptValue {
        switch self {
        case .text(let text): return .string(text)
        case .formats(let formats):
            let values = formats.map { ScriptValue.object(["type": .string($0.type), "data": .bytes($0.data)]) }
            return values.count == 1 ? values[0] : .array(values)
        }
    }
}
