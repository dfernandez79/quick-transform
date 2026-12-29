import Foundation

/// Which build this is, and where to report a problem with it.
public struct AppInfo: Sendable, Equatable {
    public static let repository = URL(string: "https://github.com/dfernandez79/quick-transform")!

    public var version: String
    public var build: String
    /// The commit a release was built from. Nil in a development build.
    public var commit: String?

    public init(version: String, build: String, commit: String? = nil) {
        self.version = version
        self.build = build
        self.commit = commit
    }

    /// From an Info.plist. `scripts/release.sh` sets the values.
    public init(info: [String: Any]) {
        self.init(version: info["CFBundleShortVersionString"] as? String ?? "0",
                  build: info["CFBundleVersion"] as? String ?? "0",
                  commit: info["QTSourceCommit"] as? String)
    }

    /// Such as "1.0.0 (123, 0a1b2c3)".
    public var description: String {
        "\(version) (\(commit.map { "\(build), \($0.prefix(7))" } ?? "development build"))"
    }

    /// GitHub's form for a new issue, with the versions filled in. The user sees all of
    /// it before sending. Nothing about commands or runs goes in it: issues are public.
    public func newIssueURL(macOS: String) -> URL {
        let body = """
        **What happened?**


        **What did you expect?**


        ---
        Quick Transform \(description)
        macOS \(macOS)
        """
        return Self.repository.appending(path: "issues/new").appending(queryItems: [URLQueryItem(name: "body", value: body)])
    }
}
