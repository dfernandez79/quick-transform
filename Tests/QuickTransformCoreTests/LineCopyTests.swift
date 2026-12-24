import Testing
@testable import QuickTransformCore

struct LineCopyTests {
    @Test(arguments: ["let a = 1\n", "let a = 1\r\n", "\n", "", "  "])
    func wholeLines(_ text: String) { #expect(LineCopy.looksLikeWholeLine(text)) }

    @Test(arguments: ["gamma", "let a = 1", "one\ntwo", "one\ntwo\n", "one\r\ntwo\r\n"])
    func selections(_ text: String) { #expect(!LineCopy.looksLikeWholeLine(text)) }
}
