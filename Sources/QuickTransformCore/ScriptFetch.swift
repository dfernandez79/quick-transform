import Foundation

/// `tools.fetch`: one request, only to the hosts the script may reach (design §7.3).
public struct ScriptFetch: Sendable {
    public struct Request: Sendable, Equatable {
        public var url: String
        public var method = "GET"
        public var headers: [String: String] = [:]
        public var body: Data?

        public init(url: String) { self.url = url }
    }

    public struct Response: Sendable, Equatable {
        public var status: Int
        public var url: String
        /// With names in lowercase.
        public var headers: [String: String]
        public var body: Data
    }

    static let bodyLimit = 64 << 20

    public var hosts: [String]
    /// For tests.
    var protocols: [AnyClass]?

    public init(hosts: [String]) { self.hosts = hosts }

    /// Why a script may not go to an address, or nil.
    func refusal(_ url: URL?) -> ScriptError? {
        guard let url, let host = url.host(), !host.isEmpty else { return ScriptError("tools.fetch needs a full address, like https://example.com.") }
        guard url.scheme?.lowercased() == "https" else { return ScriptError("tools.fetch only opens https addresses.") }
        guard ScriptHosts.allows(host, in: hosts) else {
            return ScriptError("This script can't reach \(host). Add it to the hosts in Behavior.",
                               forLog: "This script can't reach a host that isn't in its list. Add it to the hosts in Behavior.")
        }
        return nil
    }

    public func run(_ request: Request) async throws -> Response {
        let url = URL(string: request.url)
        if let refusal = refusal(url) { throw refusal }
        var urlRequest = URLRequest(url: url!)
        urlRequest.httpMethod = request.method
        urlRequest.httpBody = request.body
        urlRequest.timeoutInterval = 600 // the run's own time limit comes first
        for (name, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField: name) }

        // Nothing is shared with other requests: no cookies, cache or saved passwords.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        if let protocols { configuration.protocolClasses = protocols }
        let transfer = Transfer(fetch: self)
        let session = URLSession(configuration: configuration, delegate: transfer, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: urlRequest)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                transfer.start(task, continuation)
            }
        } onCancel: {
            task.cancel()
        }
    }

    private final class Transfer: NSObject, URLSessionDataDelegate {
        private struct State {
            var continuation: CheckedContinuation<Response, any Error>?
            var body = Data()
            var error: ScriptError?
        }

        private let fetch: ScriptFetch
        private let state = Locked(State())

        init(fetch: ScriptFetch) { self.fetch = fetch }

        func start(_ task: URLSessionDataTask, _ continuation: CheckedContinuation<Response, any Error>) {
            state.withLock { $0.continuation = continuation }
            task.resume()
        }

        /// A redirect is a new address, so the same rules apply.
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            if let refusal = fetch.refusal(newRequest.url) {
                state.withLock { $0.error = refusal }
                task.cancel()
                return completionHandler(nil)
            }
            var request = newRequest
            if newRequest.url?.host() != task.currentRequest?.url?.host() {
                for name in ["Authorization", "Cookie", "Proxy-Authorization"] { request.setValue(nil, forHTTPHeaderField: name) }
            }
            completionHandler(request)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            let tooMuch = state.withLock { state in
                state.body.append(data)
                guard state.body.count > ScriptFetch.bodyLimit else { return false }
                state.error = ScriptError("The answer is larger than \(ScriptFetch.bodyLimit >> 20) MB.")
                return true
            }
            if tooMuch { dataTask.cancel() }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            let done = state.withLock { state in
                defer { state.continuation = nil }
                return state
            }
            if let refusal = done.error {
                done.continuation?.resume(throwing: refusal)
            } else if let error {
                let cancelled = (error as? URLError)?.code == .cancelled
                // Some name the host.
                let failure = ScriptError(error.localizedDescription, forLog: "tools.fetch failed with network error \((error as NSError).code).")
                done.continuation?.resume(throwing: cancelled ? CancellationError() : failure)
            } else if let response = task.response as? HTTPURLResponse {
                var headers: [String: String] = [:]
                for (name, value) in response.allHeaderFields { headers["\(name)".lowercased()] = "\(value)" }
                done.continuation?.resume(returning: Response(status: response.statusCode, url: response.url?.absoluteString ?? "",
                                                              headers: headers, body: done.body))
            } else {
                done.continuation?.resume(throwing: ScriptError("The server's answer can't be read."))
            }
        }
    }
}
