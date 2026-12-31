import AppKit
import QuickTransformCore
import SwiftUI

/// What the quick reference follows in Edit Commands.
@MainActor
@Observable
final class ScriptReferenceState {
    /// Of the selected command. Nil if it isn't a script.
    var permissions: Set<Permission>?
}

/// Floats over the app's windows, so it can stay open while writing a script, and
/// hides while another app is active.
final class ScriptReferencePanel: NSPanel {
    init(state: ScriptReferenceState) {
        let size = NSSize(width: 500, height: 440)
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: true)
        title = "JavaScript Quick Reference"
        isFloatingPanel = true
        hidesOnDeactivate = true
        becomesKeyOnlyIfNeeded = true // the editor keeps the keyboard
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        standardWindowButton(.miniaturizeButton)?.isHidden = true
        standardWindowButton(.zoomButton)?.isHidden = true
        contentViewController = NSHostingController(rootView: ScriptReferenceView(state: state))
        setContentSize(size)
    }

    /// To the right of the window, or over its right edge if there is no room.
    func place(beside window: NSWindow) {
        setFrameTopLeftPoint(NSPoint(x: window.frame.maxX + 12, y: window.frame.maxY))
        if let screen = window.screen { setFrame(ScreenPlacement.clamp(frame, to: screen), display: false) }
    }
}

/// What a script can use, with examples. The help button of the script editor opens
/// it in a tool window (design §3.6).
struct ScriptReferenceView: View {
    let state: ScriptReferenceState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(ScriptReference.sections, id: \.title) { section in
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(section.title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                            if let intro = section.intro { ReferenceNote(intro) }
                        }
                        if let example = section.example { ReferenceExample(code: example) }
                        if !section.entries.isEmpty { entries(of: section) }
                        if let footer = section.footer { ReferenceNote(footer) }
                    }
                }
            }
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(EdgeInsets(top: 16, leading: 16, bottom: 20, trailing: 16))
        }
        .frame(minWidth: 380, maxWidth: .infinity, minHeight: 200, maxHeight: .infinity)
    }

    private func entries(of section: ScriptReference.Section) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(section.entries, id: \.signature) { entry in
                // Tools are long, so the first one gets a line too.
                if entry.example != nil || entry != section.entries.first { Divider() }
                ReferenceEntry(entry: entry, isOff: isOff(entry.permission))
            }
        }
    }

    private func isOff(_ permission: Permission?) -> Bool {
        guard let permission, let on = state.permissions else { return false }
        return !on.contains(permission)
    }
}

private struct ReferenceEntry: View {
    let entry: ScriptReference.Entry
    let isOff: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    if entry.example != nil {
                        Text(entry.signature).font(.system(size: 13, weight: .semibold, design: .monospaced))
                            .accessibilityAddTraits(.isHeader)
                    } else {
                        Text(entry.signature).font(.system(size: 12, design: .monospaced))
                    }
                    Spacer(minLength: 0)
                    if let permission = entry.permission { PermissionLabel(permission: permission, isOff: isOff) }
                }
                ReferenceNote(entry.summary)
            }
            if let example = entry.example { ReferenceExample(code: example) }
            if !entry.notes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(entry.notes, id: \.self) { ReferenceNote($0) }
                }
            }
        }
        .padding(.top, entry.example == nil ? 7 : 10)
        .padding(.bottom, entry.example == nil ? 7 : 14)
    }
}

/// The switch in Behavior that an entry needs. It stands out while it is off.
private struct PermissionLabel: View {
    let permission: Permission
    let isOff: Bool

    var body: some View {
        if isOff {
            Text("Off: \(permission.label)").font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color(nsColor: Self.offText))
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                .fixedSize()
                .help("Turn it on in Behavior")
        } else {
            Text(permission.label).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize()
        }
    }

    /// Orange text is too light to read on a light background.
    private static let offText = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? .systemOrange : NSColor(srgbRed: 0.54, green: 0.29, blue: 0, alpha: 1)
    }
}

/// Text with the Markdown of ScriptReference. Its code and bold parts are darker.
private struct ReferenceNote: View {
    private let text: AttributedString

    init(_ markdown: String) {
        var text = (try? AttributedString(markdown: markdown)) ?? AttributedString(markdown)
        for run in text.runs {
            guard let intent = run.inlinePresentationIntent else { continue }
            if !intent.isDisjoint(with: [.code, .stronglyEmphasized]) { text[run.range].foregroundColor = .primary }
        }
        self.text = text
    }

    var body: some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
    }
}

/// Code with the colors of the editor.
private struct ReferenceExample: View {
    let code: String

    var body: some View {
        Text(colored).font(.system(size: 12, design: .monospaced))
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
    }

    private var colored: AttributedString {
        let text = NSMutableAttributedString(string: code)
        for token in ScriptSyntax.tokens(code) {
            text.addAttribute(.foregroundColor, value: token.kind.color, range: token.range)
        }
        return (try? AttributedString(text, including: \.appKit)) ?? AttributedString(code)
    }
}
