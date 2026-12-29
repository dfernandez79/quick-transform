import Foundation
import Testing
@testable import QuickTransformCore

@Suite struct AppInfoTests {
    @Test func aReleaseShowsItsCommit() {
        let info = AppInfo(info: ["CFBundleShortVersionString": "1.2.3", "CFBundleVersion": "45",
                                  "QTSourceCommit": "0a1b2c3d4e5f60718293a4b5c6d7e8f901234567"])
        #expect(info.description == "1.2.3 (45, 0a1b2c3)")
    }

    @Test func aBuildWithoutCommitIsADevelopmentBuild() {
        #expect(AppInfo(info: ["CFBundleShortVersionString": "0.1.0", "CFBundleVersion": "1"]).description == "0.1.0 (development build)")
    }

    @Test func theIssueHasTheVersions() throws {
        let url = AppInfo(version: "1.2.3", build: "45", commit: "0a1b2c3d").newIssueURL(macOS: "27.3.1 (26C91)")
        let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(parts.host == "github.com")
        #expect(parts.path == "/dfernandez79/quick-transform/issues/new")
        #expect(parts.queryItems?.map(\.name) == ["body"])
        let body = try #require(parts.queryItems?.first?.value)
        #expect(body.hasSuffix("---\nQuick Transform 1.2.3 (45, 0a1b2c3)\nmacOS 27.3.1 (26C91)"))
    }
}
