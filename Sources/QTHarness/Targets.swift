import AppKit
import CoreGraphics
import CoreText
import Foundation

/// An app under test, and how to put the keyboard focus where the test types.
struct Target {
    enum Kind { case editable, readOnly }

    var name: String
    var bundleID: String
    var kind: Kind
    /// Opens the app and focuses the field (editable) or the content (read-only).
    /// Returns nil on success, or why setup failed.
    var prepare: (Fixtures) -> String?
    /// Read-only targets: selects the content and returns what should be selected.
    var selectContent: () -> String? = { nil }

    var installed: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }
}

/// Files the targets open, written to a scratch folder in the guest.
struct Fixtures {
    let dir: URL

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("qt-harness", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // RTFD: in an RTF document, TextEdit asks to convert it when a picture is pasted.
        try FileManager.default.createDirectory(at: richFile, withIntermediateDirectories: true)
        try #"{\rtf1\ansi }"#.write(to: richFile.appendingPathComponent("TXT.rtf"), atomically: true, encoding: .utf8)
        try "".write(to: textFile, atomically: true, encoding: .utf8)
        try """
        <!doctype html><html><head><meta charset="utf-8"><title>QT harness</title></head>
        <body style="font: 18px -apple-system; padding: 30px">
        <p id="ro">Read only paragraph for the harness</p>
        <textarea id="ta" rows="4" cols="50" spellcheck="false" autocomplete="off"></textarea>
        <div id="ce" contenteditable="true" spellcheck="false" style="border:1px solid #888; min-height:60px; margin-top:20px"></div>
        </body></html>
        """.write(to: htmlFile, atomically: true, encoding: .utf8)
        try writePDF(to: pdfFile, text: "Read only PDF text for the harness")
    }

    var textFile: URL { dir.appendingPathComponent("plain.txt") }
    var richFile: URL { dir.appendingPathComponent("rich.rtfd", isDirectory: true) }
    var htmlFile: URL { dir.appendingPathComponent("page.html") }
    var pdfFile: URL { dir.appendingPathComponent("doc.pdf") }

    private func writePDF(to url: URL, text: String) throws {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { throw CocoaError(.fileWriteUnknown) }
        ctx.beginPDFPage(nil)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 24)]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        ctx.textPosition = CGPoint(x: 72, y: 700)
        CTLineDraw(line, ctx)
        ctx.endPDFPage()
        ctx.closePDF()
    }
}

enum Targets {
    static func focusWeb(_ bundleID: String, app: String, domID: String, fixtures: Fixtures) -> String? {
        guard Driver.open(fixtures.htmlFile, app: app) else { return "could not open \(app)" }
        guard Driver.wait(10, { Driver.frontmostBundleID == bundleID }) else { return "\(app) did not come to the front" }
        Driver.pause(ms: 1500)
        guard let appEl = Driver.appElement(bundleID) else { return "no AX element for \(app)" }
        var field: CGPoint?
        Driver.wait(8) {
            field = Driver.element(domID: domID, in: appEl).flatMap(Driver.center)
            return field != nil
        }
        guard let field else { return "could not find #\(domID) in the page (is the AX tree exposed?)" }
        Driver.click(field)
        return nil
    }

    static func all() -> [Target] {
        [
            Target(name: "TextEdit", bundleID: "com.apple.TextEdit", kind: .editable) { f in
                guard Driver.open(f.textFile, app: "TextEdit") else { return "could not open TextEdit" }
                guard Driver.wait(10, { Driver.frontmostBundleID == "com.apple.TextEdit" }) else {
                    let running = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == "com.apple.TextEdit" }
                    return "TextEdit did not come to the front (frontmost: \(Driver.frontmostBundleID ?? "nil"); TextEdit running: \(running.map { "\($0.processIdentifier) active=\($0.isActive) name=\($0.localizedName ?? "?")" }))"
                }
                guard Driver.wait(5, { Driver.focusedRole() == "AXTextArea" }) else {
                    let appFocus = Driver.appElement("com.apple.TextEdit").flatMap { Driver.attr($0, kAXFocusedUIElementAttribute) }.map { Driver.string($0 as! AXUIElement, kAXRoleAttribute) ?? "?" }
                    return "no text area focused (system-wide focus role: \(Driver.focusedRole() ?? "nil"); TextEdit focus role: \(appFocus ?? "nil"))"
                }
                return nil
            },
            Target(name: "Notes", bundleID: "com.apple.Notes", kind: .editable) { _ in
                guard Driver.openApp("Notes") else { return "could not open Notes" }
                guard Driver.wait(10, { Driver.frontmostBundleID == "com.apple.Notes" }) else { return "Notes did not come to the front (first-run dialog?)" }
                Driver.pause(ms: 1000)
                // Without an Apple Account, Notes shows "Welcome to Notes" on every launch.
                if Driver.focusedRole() == "AXSheet", let sheet = Driver.focused(),
                   let button = Driver.find(in: sheet, { Driver.string($0, kAXRoleAttribute) == "AXButton" && Driver.string($0, kAXTitleAttribute) == "Continue" }) {
                    AXUIElementPerformAction(button, kAXPressAction as CFString)
                    Driver.pause(ms: 1000)
                }
                // Left over from an earlier run: the "moved to Recently Deleted" alert.
                if let window = Driver.focusedWindow(),
                   let ok = Driver.find(in: window, { Driver.string($0, kAXRoleAttribute) == "AXButton" && Driver.string($0, kAXTitleAttribute) == "OK" }) {
                    AXUIElementPerformAction(ok, kAXPressAction as CFString)
                    Driver.pause(ms: 500)
                }
                Driver.cmd(.n)
                // ⌘A + Delete in the notes list would delete notes, so insist on the note body.
                guard Driver.wait(5, { Driver.focusedRole() == "AXTextArea" }) else {
                    return "the new note's body did not get focus (focused: \(Driver.focusedRole() ?? "nil"))"
                }
                return nil
            },
            Target(name: "Safari <textarea>", bundleID: "com.apple.Safari", kind: .editable) {
                focusWeb("com.apple.Safari", app: "Safari", domID: "ta", fixtures: $0)
            },
            Target(name: "Safari contenteditable", bundleID: "com.apple.Safari", kind: .editable) {
                focusWeb("com.apple.Safari", app: "Safari", domID: "ce", fixtures: $0)
            },
            Target(name: "Chrome <textarea>", bundleID: "com.google.Chrome", kind: .editable) {
                focusWeb("com.google.Chrome", app: "Google Chrome", domID: "ta", fixtures: $0)
            },
            Target(name: "Chrome contenteditable", bundleID: "com.google.Chrome", kind: .editable) {
                focusWeb("com.google.Chrome", app: "Google Chrome", domID: "ce", fixtures: $0)
            },
            Target(name: "VS Code", bundleID: "com.microsoft.VSCode", kind: .editable) { f in
                guard Driver.open(f.textFile, app: "Visual Studio Code") else { return "could not open VS Code" }
                guard Driver.wait(20, { Driver.frontmostBundleID == "com.microsoft.VSCode" }) else { return "VS Code did not come to the front" }
                _ = Driver.appElement("com.microsoft.VSCode")
                Driver.pause(ms: 3000)
                return nil
            },
            Target(name: "Safari page text", bundleID: "com.apple.Safari", kind: .readOnly, prepare: { f in
                guard Driver.open(f.htmlFile, app: "Safari") else { return "could not open Safari" }
                guard Driver.wait(10, { Driver.frontmostBundleID == "com.apple.Safari" }) else { return "Safari did not come to the front" }
                Driver.pause(ms: 1500)
                guard let appEl = Driver.appElement("com.apple.Safari") else { return "no AX element for Safari" }
                var p: CGPoint?
                Driver.wait(8) {
                    p = Driver.element(domID: "ro", in: appEl).flatMap(Driver.center)
                    return p != nil
                }
                guard let p else { return "could not find the paragraph" }
                Driver.click(p, count: 3) // triple-click selects the paragraph
                return nil
            }, selectContent: { Driver.copySelection() }),
            Target(name: "Preview (PDF)", bundleID: "com.apple.Preview", kind: .readOnly, prepare: { f in
                guard Driver.open(f.pdfFile, app: "Preview") else { return "could not open Preview" }
                guard Driver.wait(10, { Driver.frontmostBundleID == "com.apple.Preview" }) else { return "Preview did not come to the front" }
                Driver.pause(ms: 1500)
                return nil
            }, selectContent: { Driver.readAll() }),
            Target(name: "Terminal", bundleID: "com.apple.Terminal", kind: .readOnly, prepare: { _ in
                guard Driver.openApp("Terminal") else { return "could not open Terminal" }
                guard Driver.wait(10, { Driver.frontmostBundleID == "com.apple.Terminal" }) else { return "Terminal did not come to the front" }
                Driver.pause(ms: 1500)
                Driver.type("clear; echo alpha beta gamma\n")
                Driver.pause(ms: 800)
                return nil
            }, selectContent: { Driver.readAll() }),
        ]
    }
}
