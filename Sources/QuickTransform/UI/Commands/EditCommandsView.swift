import QuickTransformCore
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A command dragged inside Edit Commands. Declared in Info.plist.
    static let quickTransformCommand = UTType(exportedAs: "com.diegoux.quicktransform.command")
}

/// The Edit Commands window (design §3.6): the list grouped by shortcut, and an editor.
struct EditCommandsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var selection: UUID?
    @State private var filter = ""
    /// Kept while moving between commands, to compare the same tab.
    @State private var tab = CommandEditor.Tab.transformation
    @FocusState private var listFocused: Bool

    var body: some View {
        NavigationSplitView {
            sidebar.navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 340)
        } detail: {
            Group {
                if let id = selection, model.store.commands.contains(where: { $0.id == id }) {
                    CommandEditor(commandID: id, tab: $tab).id(id)
                } else {
                    ContentUnavailableView("Select a command", systemImage: "text.cursor",
                                           description: Text("Commands that share a shortcut appear in a numbered chooser. Drag to reorder or move between shortcut groups."))
                }
            }
            .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 760, minHeight: 480)
        .environment(\.mutedKeycaps, true)
        .onChange(of: selectedPermissions, initial: true) { _, new in model.windows.scriptReferenceState.permissions = new }
        // The arrow keys work right away. defaultFocus has no effect on a list
        // inside NavigationSplitView.
        .task { listFocused = true }
        .onAppear { if selection == nil { selection = CommandGroups.sections(model.store.commands).first?.commands.first?.id } }
    }

    /// For the quick reference. Nil if the command isn't a script.
    private var selectedPermissions: Set<Permission>? {
        model.store.commands.first { $0.id == selection }?.action.script?.permissions
    }

    private var sidebar: some View {
        let sections = CommandGroups.sections(model.store.commands)
        return List(selection: $selection) {
            ForEach(sections) { section in
                let matches = section.commands.filter { $0.matches(filter: filter) }
                if !matches.isEmpty {
                    Section {
                        ForEach(matches) { command in
                            CommandRow(command: command, digit: section.digit(for: command.id))
                                .tag(command.id)
                                .itemProvider { Self.itemProvider(for: command.id) }
                                .contextMenu {
                                    Button("Duplicate") { duplicate(command.id) }
                                    Button("Delete", role: .destructive) { delete(command.id) }
                                }
                        }
                        .onInsert(of: [.quickTransformCommand]) { index, providers in
                            insert(providers, into: section.combo,
                                   before: matches.indices.contains(index) ? matches[index].id : nil)
                        }
                    } header: {
                        ShortcutDivider(combo: section.combo)
                            .padding(.trailing, 14) // line up with the digits below
                            .padding(.bottom, 2) // keep the keycaps off the selected row
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .focused($listFocused)
        .background(SidebarCollapseFix())
        .onDeleteCommand { if let selection { delete(selection) } }
        .overlay {
            if !filter.isEmpty, !model.store.commands.contains(where: { $0.matches(filter: filter) }) {
                Text("No matching commands").foregroundStyle(.secondary)
            }
        }
        .searchable(text: $filter, placement: .sidebar, prompt: "Search")
        .toolbar {
            ToolbarItem {
                Button("Add Command", systemImage: "plus", action: add).help("Add command")
            }
        }
    }

    // MARK: Drag

    private static func itemProvider(for id: UUID) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.quickTransformCommand.identifier, visibility: .ownProcess) { done in
            done(Data(id.uuidString.utf8), nil)
            return nil
        }
        return provider
    }

    private func insert(_ providers: [NSItemProvider], into combo: KeyCombo?, before: UUID?) {
        guard let provider = providers.first else { return }
        let store = model.store
        let undoManager = undoManager
        _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.quickTransformCommand.identifier) { data, _ in
            guard let data, let id = UUID(uuidString: String(decoding: data, as: UTF8.self)) else { return }
            Task { @MainActor in store.moveCommand(id, to: combo, before: before, undoManager: undoManager) }
        }
    }

    // MARK: Add, duplicate, delete

    /// A new command joins the selected command's group.
    private func add() {
        let commands = model.store.commands
        let combo = commands.first { $0.id == selection }?.shortcut ?? commands.compactMap(\.shortcut).first
        let command = Command(name: "New Command", shortcut: combo, order: nextOrder(combo),
                              action: .prompt(PromptAction(provider: .appleOnDevice)))
        filter = ""
        model.store.update { $0.commands.append(command) }
        selection = command.id
    }

    private func duplicate(_ id: UUID) {
        guard var copy = model.store.commands.first(where: { $0.id == id }) else { return }
        copy.id = UUID()
        copy.name += " copy"
        copy.order = nextOrder(copy.shortcut)
        model.store.update { $0.commands.append(copy) }
        selection = copy.id
    }

    private func delete(_ id: UUID) {
        model.store.deleteCommand(id, undoManager: undoManager)
        if selection == id { selection = CommandGroups.sections(model.store.commands).first?.commands.first?.id }
    }

    private func nextOrder(_ combo: KeyCombo?) -> Int {
        (model.store.commands.filter { $0.shortcut == combo }.map(\.order).max() ?? -1) + 1
    }
}

/// Animates the sidebar with constraints. With the default behavior, its part of
/// the toolbar is too narrow for a moment while it expands, and the toolbar
/// flashes its overflow button (») on the right.
private struct SidebarCollapseFix: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { FinderView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class FinderView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            var view = superview
            while let current = view {
                if let controller = (current as? NSSplitView)?.delegate as? NSSplitViewController {
                    controller.splitViewItems.first?.collapseBehavior = .useConstraints
                    return
                }
                view = current.superview
            }
        }
    }
}

private struct CommandRow: View {
    let command: Command
    let digit: Int?

    var body: some View {
        HStack(spacing: 6) {
            Text(command.displayName).lineLimit(1).foregroundStyle(command.enabled ? .primary : .secondary)
            Spacer(minLength: 0)
            DigitLabel(digit: digit).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
