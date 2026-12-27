import Foundation
import Network
import Synchronization

/// A small HTTP server on this machine, so tests need no real server or key.
public final class FakeServer: Sendable {
    public struct Request: Sendable {
        public var method: String
        public var path: String
        /// The names are in lowercase.
        public var headers: [String: String]
        public var body: Data

        public var json: [String: Any] { (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:] }
    }

    public struct Response: Sendable {
        var status: Int
        var body: Data
        var headers: [String: String]

        public init(_ body: String) { self.init(200, body) }

        public init(_ status: Int, _ body: String, headers: [String: String] = [:]) {
            self.status = status
            self.body = Data(body.utf8)
            self.headers = headers
        }
    }

    private let listener: NWListener
    private let received = Mutex<[Request]>([])
    private let respond: @Sendable (Request) -> Response

    public var requests: [Request] { received.withLock { $0 } }
    public var port: UInt16 { listener.port?.rawValue ?? 0 }

    public init(_ respond: @escaping @Sendable (Request) -> Response) async throws {
        self.respond = respond
        listener = try NWListener(using: .tcp)
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global())
            self?.read(connection, Data())
        }
        let (states, continuation) = AsyncStream.makeStream(of: NWListener.State.self)
        listener.stateUpdateHandler = { continuation.yield($0) }
        listener.start(queue: .global())
        for await state in states {
            if case .ready = state { break }
            if case .failed(let error) = state { throw error }
        }
        listener.stateUpdateHandler = nil
    }

    deinit { listener.cancel() }

    private func read(_ connection: NWConnection, _ data: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] chunk, _, isComplete, error in
            guard let self else { return connection.cancel() }
            let data = data + (chunk ?? Data())
            if let request = Self.parse(data) {
                received.withLock { $0.append(request) }
                send(respond(request), to: connection)
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                read(connection, data)
            }
        }
    }

    private func send(_ response: Response, to connection: NWConnection) {
        var head = "HTTP/1.1 \(response.status) Fake\r\nContent-Type: application/json\r\nConnection: close\r\nContent-Length: \(response.body.count)\r\n"
        for (name, value) in response.headers { head += "\(name): \(value)\r\n" }
        connection.send(content: Data((head + "\r\n").utf8) + response.body, completion: .contentProcessed { _ in connection.cancel() })
    }

    /// Nil until all of it has arrived.
    private static func parse(_ data: Data) -> Request? {
        guard let end = data.firstRange(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        guard start.count == 3 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let body = data[end.upperBound...]
        guard body.count >= Int(headers["content-length"] ?? "") ?? 0 else { return nil }
        return Request(method: String(start[0]), path: String(start[1]), headers: headers, body: Data(body))
    }
}
