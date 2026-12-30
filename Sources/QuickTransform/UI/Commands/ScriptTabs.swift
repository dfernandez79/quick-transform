import QuickTransformCore
import SwiftUI

/// The code of a script, in the Transformation tab (design §3.6).
struct ScriptEditor: View {
    @Binding var script: ScriptAction
    /// Why the engine can't load the script, if it can't.
    let error: ScriptError?
    @State private var showingReference = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PlainTextView(text: $script.script, kind: .code)
                .editorBox()
            if let error {
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).textSelection(.enabled)
            }
            HStack(spacing: 12) {
                Text("Can use: \(available)")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                HelpLink { showingReference.toggle() }
                    .help("JavaScript quick reference")
                    .accessibilityLabel("JavaScript quick reference")
                    .popover(isPresented: $showingReference, arrowEdge: .bottom) {
                        ScriptReferenceView(permissions: script.permissions)
                    }
            }
        }
    }

    private var available: String {
        (["input.selection", "input.date"] + script.sortedPermissions.flatMap(\.names)).joined(separator: ", ")
    }
}

/// The signatures of what a script can use, behind the help button of the editor.
private struct ScriptReferenceView: View {
    let permissions: Set<Permission>

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("JavaScript quick reference").font(.headline)
                ForEach(ScriptReference.sections, id: \.title) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(section.title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                            Spacer()
                            if let permission = section.permission, !permissions.contains(permission) {
                                Text("Off. Turn it on in Behavior.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        ForEach(section.entries, id: \.signature) { entry in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(colored(entry.signature)).font(.system(size: 12, design: .monospaced))
                                if let note = entry.note { Text(note).font(.callout).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
                Text(ScriptReference.footer).font(.callout).foregroundStyle(.secondary)
            }
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .frame(width: 500, height: 440)
    }

    /// With the colors of the editor.
    private func colored(_ code: String) -> AttributedString {
        let text = NSMutableAttributedString(string: code)
        for token in ScriptSyntax.tokens(code) {
            text.addAttribute(.foregroundColor, value: token.kind.color, range: token.range)
        }
        return (try? AttributedString(text, including: \.appKit)) ?? AttributedString(code)
    }
}

/// The switches of a script, in the Behavior tab.
struct ScriptPermissions: View {
    @Binding var script: ScriptAction
    /// As typed. The list only has what can be read from it.
    @State private var hosts = ""

    var body: some View {
        Section {
            ForEach(Permission.allCases, id: \.self) { permission in
                Toggle(isOn: Binding(
                    get: { script.permissions.contains(permission) },
                    set: { if $0 { script.permissions.insert(permission) } else { script.permissions.remove(permission) } })) {
                    Text(permission.label)
                    Text(permission.names.joined(separator: ", ")).font(.caption.monospaced())
                }
                if permission == .network, script.permissions.contains(.network) {
                    TextField("Allowed hosts", text: $hosts, prompt: Text("Any host"))
                        .help("Comma-separated host names")
                        .onChange(of: hosts) { if ScriptHosts.parse(hosts) != script.hosts { script.hosts = ScriptHosts.parse(hosts) } }
                }
            }
        } header: {
            Text("Script permissions")
        } footer: {
            Text("Selection and date are always available.")
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: script.hosts, initial: true) {
            // Changed in config.json, not by typing here.
            if ScriptHosts.parse(hosts) != script.hosts { hosts = script.hosts.joined(separator: ", ") }
        }
    }
}

/// Shows a script that arrived or changed outside the app, before it can run
/// (docs/adr/0002). It keeps the version it was opened with, so what gets
/// approved is what was on screen.
struct ScriptReviewView: View {
    let name: String
    let script: ScriptAction
    /// What it didn't have when it was last approved. Nil if it never was.
    let new: Set<Permission>?
    let emptySelection: EmptySelectionPolicy
    let emptySelectionIsNew: Bool
    let allow: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Allow “\(name)” to run on this Mac?").font(.title3.weight(.semibold))
                Text(new == nil
                    ? "This script was created outside Quick Transform. Review it before allowing."
                    : "This script was modified outside Quick Transform since you approved it. Review the changes before allowing.")
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text(script.permissions.isEmpty ? "Accesses only the selected text and date." : "Can access:")
                ForEach(script.sortedPermissions, id: \.self) { permission in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: permission.symbol).frame(width: 18).foregroundStyle(.secondary)
                        Text(permission.label)
                        if permission == .network {
                            Text(script.hosts.isEmpty ? "(any host)" : "(\(script.hosts.joined(separator: ", ")))").foregroundStyle(.secondary)
                        }
                        if new?.contains(permission) == true { newBadge }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if emptySelection == .useClipboard {
                    Image(systemName: Permission.clipboard.symbol).frame(width: 18).foregroundStyle(.orange)
                }
                Text(whenNothingIsSelected)
                if emptySelectionIsNew { newBadge }
            }
            .accessibilityElement(children: .combine)
            if ScriptSyntax.hasHiddenCharacters(script.script) {
                Label("Contains hidden characters or unusual line breaks that can disguise code.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            PlainTextView(text: .constant(script.script), kind: .code, isEditable: false)
                .editorBox()
            HStack {
                Spacer()
                Button("Don't Allow", action: close).keyboardShortcut(.cancelAction)
                Button("Allow") {
                    allow()
                    close()
                }
            }
        }
        .padding(20)
        .frame(minWidth: 480, minHeight: 420)
    }

    private var whenNothingIsSelected: String {
        switch emptySelection {
        case .abort: "If nothing is selected: doesn’t run."
        case .useClipboard: "If nothing is selected: uses clipboard."
        case .selectAll: "If nothing is selected: selects all text."
        case .insert: "If nothing is selected: runs without input."
        }
    }

    private var newBadge: some View {
        Text("New").font(.caption.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 1).background(.orange, in: Capsule())
    }
}

extension View {
    /// The box around a text editor.
    func editorBox() -> some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        return background(Color(nsColor: .textBackgroundColor), in: shape)
            .clipShape(shape)
            .overlay { shape.strokeBorder(.separator) }
    }
}

private extension Permission {
    var symbol: String {
        switch self {
        case .app: "macwindow"
        case .url: "link"
        case .clipboard: "clipboard"
        case .surroundingText: "text.alignleft"
        case .models: "sparkles"
        case .commands: "command"
        case .network: "network"
        case .shell: "terminal"
        }
    }
}
