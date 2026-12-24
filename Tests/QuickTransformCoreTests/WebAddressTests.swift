import Testing
@testable import QuickTransformCore

@Suite struct WebAddressTests {
    @Test(arguments: ["https://example.com/a?b=c#d", "http://localhost:3000/", "HTTPS://Example.com"])
    func keepsWebAddresses(_ address: String) {
        #expect(WebAddress.only(address) == address)
    }

    @Test(arguments: ["file:///Users/me/notes.txt", "/Users/me/notes.txt", "vscode-file://vscode-app/index.html",
                      "about:blank", "chrome-extension://abc/page.html", "https://", ""])
    func dropsEverythingElse(_ address: String) {
        #expect(WebAddress.only(address) == nil)
    }

    @Test func dropsMissing() { #expect(WebAddress.only(nil) == nil) }
}
