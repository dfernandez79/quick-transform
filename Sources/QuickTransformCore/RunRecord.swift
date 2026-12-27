import Foundation

public enum CaptureMethod: String, Codable, Sendable {
    case accessibility
    case copy
    case clipboard      // empty-selection policy: useClipboard
    case selectAllCopy  // empty-selection policy: selectAll
    case nothing        // empty-selection policy: insert
    case drop           // text dragged onto a command
    case retry          // re-run with previously captured input
    case test           // Settings "Test" button

    /// Its name in the run log.
    public var label: String {
        switch self {
        case .accessibility: "Accessibility"
        case .copy: "Copy (⌘C)"
        case .clipboard: "Clipboard"
        case .selectAllCopy: "Select All & Copy"
        case .nothing: "None"
        case .drop: "Drag & Drop"
        case .retry: "Retry"
        case .test: "Test"
        }
    }
}

public enum WriteOutcomeMethod: String, Codable, Sendable {
    case paste
    case axWrite
    case clipboard

    /// Its name in the run log.
    public var label: String {
        switch self {
        case .paste: "Paste (⌘V)"
        case .axWrite: "Accessibility write"
        case .clipboard: "Clipboard"
        }
    }
}

/// One run, end to end (design §4.2).
public struct RunRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: UUID
    public var commandID: UUID
    public var commandName: String
    public var targetBundleID: String?
    public var targetPID: Int32?
    public var captureMethod: CaptureMethod?
    public var inputLength: Int
    public var startedAt: Date
    public var capturedAt: Date?
    public var finishedAt: Date?
    public var provider: ProviderID?
    public var model: String?
    public var effort: ReasoningEffort?
    public var outputLength: Int?
    public var outputMethod: WriteOutcomeMethod?
    public var outcome: OutputOutcome?
    public var errorMessage: String?
    public var errorDetail: String?
    public var cancelled: Bool
    /// What a script printed with console.log. On disk only when "Keep full text
    /// in log" is on, since it can hold the text.
    public var console: [String]?
    /// A script or a model wrote the error message or part of it, so it can hold the
    /// text too.
    public var errorIsPrivate: Bool?
    /// What to keep instead of that message.
    public var errorForLog: String?
    /// The line of the script with the error.
    public var errorLine: Int?
    /// The tools a script used, in the order of their first use.
    public var tools: [String]?
    /// Whether "Keep full text in log" was on when it ran. Nil in older records.
    public var fullText: Bool?
    /// Present only when `fullText` is on.
    public var inputText: String?
    public var outputText: String?

    public init(id: UUID = UUID(), commandID: UUID, commandName: String, startedAt: Date = Date(), fullText: Bool = false) {
        self.id = id
        self.commandID = commandID
        self.commandName = commandName
        self.inputLength = 0
        self.startedAt = startedAt
        self.cancelled = false
        self.fullText = fullText
    }

    public mutating func fail(_ error: any Error) {
        errorMessage = error.localizedDescription
        errorDetail = String(describing: error)
        let script = error as? ScriptError
        errorLine = script?.line
        errorForLog = script?.forLog ?? (error as? ProviderError)?.forLog
        errorIsPrivate = script?.isFromScript == true || errorForLog != nil ? true : nil
    }

    public var succeeded: Bool { errorMessage == nil && !cancelled && outcome != nil }

    public var duration: TimeInterval? {
        finishedAt.map { $0.timeIntervalSince(startedAt) }
    }

    /// The copy written to disk. It has the text only if the setting is on now and
    /// was when the command ran: turning it on must not write what ran before.
    public func persisted(keepText: Bool) -> RunRecord {
        var r = self
        if !keepText || fullText == false {
            r.inputText = nil
            r.outputText = nil
            r.console = nil
            if r.errorIsPrivate == true {
                r.errorMessage = r.errorForLog.map { "\($0)\(r.errorLine.map { " (line \($0))" } ?? "")" }
                    ?? "The script failed\(r.errorLine.map { " on line \($0)" } ?? ""). Its message isn't kept in the log."
                r.errorDetail = nil
            }
        }
        return r
    }
}

/// The last N run records, in memory and as JSON lines on disk (design §11).
public struct RunLogStore: Sendable {
    public let url: URL
    public let limit: Int

    public init(url: URL, limit: Int = 200) {
        self.url = url
        self.limit = limit
    }

    public static var `default`: RunLogStore {
        RunLogStore(url: ConfigFile.stateDirectory.appendingPathComponent("runs.jsonl"))
    }

    public func load() -> [RunRecord] {
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let records = text.split(separator: "\n").compactMap { line in
            try? decoder.decode(RunRecord.self, from: Data(line.utf8))
        }
        return Array(records.suffix(limit))
    }

    /// Rewrites the file with the newest `limit` records.
    public func save(_ records: [RunRecord], keepText: Bool) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        var out = Data()
        for record in records.suffix(limit) {
            out.append(try encoder.encode(record.persisted(keepText: keepText)))
            out.append(0x0A)
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try out.write(to: url, options: .atomic)
    }
}
