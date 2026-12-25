import QuickTransformCore
import SwiftUI

/// The code of a script, in the Transformation tab (design §3.6).
struct ScriptEditor: View {
    @Binding var script: ScriptAction
    /// Why the engine can't load the script, if it can't.
    let error: ScriptError?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PlainTextView(text: $script.script, kind: .code)
                .editorBox()
            if let error {
                Label(error.localizedDescription, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).textSelection(.enabled)
            }
            Text("Can use: \(available)")
                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var available: String {
        (["input.selection", "input.date"] + script.sortedPermissions.flatMap(\.names)).joined(separator: ", ")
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
                    TextField("Only these hosts", text: $hosts, prompt: Text("Any host"))
                        .help("Host names, separated by commas")
                        .onChange(of: hosts) { if ScriptHosts.parse(hosts) != script.hosts { script.hosts = ScriptHosts.parse(hosts) } }
                }
            }
        } header: {
            Text("The script can use")
        } footer: {
            Text("The selection and the date are always available.")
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
                    ? "This script didn't come from this app on this Mac. Read it before you allow it."
                    : "This script changed outside the app since you allowed it. Read it before you allow it again.")
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Text(script.permissions.isEmpty ? "It only gets the text to work on and the date." : "It can use:")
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
                Label("It has invisible characters or unusual line breaks, which can make code look like something else.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            PlainTextView(text: .constant(script.script), kind: .code, isEditable: false)
                .editorBox()
            HStack {
                Spacer()
                Button("Don't Allow", action: close).keyboardShortcut(.cancelAction)
                Button("Allow on This Mac") {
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
        case .abort: "When nothing is selected, it doesn't run."
        case .useClipboard: "When nothing is selected, it gets what is on the clipboard."
        case .selectAll: "When nothing is selected, it gets all the text."
        case .insert: "When nothing is selected, it runs without any text."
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
