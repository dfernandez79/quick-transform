import QuickTransformCore
import SwiftUI

struct CommandsTab: View {
    @Environment(AppModel.self) private var model
    @State private var selection: UUID?

    private struct Section_: Identifiable {
        let combo: KeyCombo?
        let commands: [Command]
        var id: String { combo.map { "\($0.keyCode)-\($0.modifiers.rawValue)" } ?? "none" }
        var title: String { combo?.displayString ?? "No shortcut" }
    }

    private var sections: [Section_] {
        let all = model.store.commands
        var byCombo: [KeyCombo?: [Command]] = [:]
        var orderSeen: [KeyCombo?] = []
        for c in all {
            if byCombo[c.shortcut] == nil { orderSeen.append(c.shortcut) }
            byCombo[c.shortcut, default: []].append(c)
        }
        return orderSeen
            .sorted { a, b in
                switch (a, b) {
                case (nil, _): false
                case (_, nil): true
                case let (a?, b?): a.displayString < b.displayString
                }
            }
            .map { combo in
                Section_(combo: combo, commands: byCombo[combo]!.enumerated()
                    .sorted { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }.map(\.element))
            }
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(sections) { section in
                        Section(section.title) {
                            ForEach(Array(section.commands.enumerated()), id: \.element.id) { index, command in
                                CommandRow(command: command, digit: section.combo != nil && command.enabled ? index + 1 : nil)
                                    .tag(command.id)
                            }
                            .onMove { from, to in move(in: section.commands, from: from, to: to) }
                        }
                    }
                }
                .listStyle(.sidebar)
                Divider()
                HStack(spacing: 2) {
                    Button { addCommand() } label: { Image(systemName: "plus") }
                        .help("Add a command")
                    Button { deleteSelected() } label: { Image(systemName: "minus") }
                        .disabled(selection == nil)
                        .help("Delete the selected command")
                    Button { duplicateSelected() } label: { Image(systemName: "plus.square.on.square") }
                        .disabled(selection == nil)
                        .help("Duplicate")
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(6)
            }
            .frame(minWidth: 230, idealWidth: 260, maxWidth: 340)

            Group {
                if let id = selection, model.store.commands.contains(where: { $0.id == id }) {
                    CommandEditor(commandID: id).id(id)
                } else {
                    ContentUnavailableView("Select a command", systemImage: "text.cursor",
                                           description: Text("Commands that share a shortcut appear in a numbered chooser. Drag to reorder; the order sets the digit."))
                }
            }
            .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { if selection == nil { selection = model.store.commands.first?.id } }
    }

    private func move(in commands: [Command], from: IndexSet, to: Int) {
        var reordered = commands
        reordered.move(fromOffsets: from, toOffset: to)
        model.store.update { config in
            for (newOrder, cmd) in reordered.enumerated() {
                if let i = config.commands.firstIndex(where: { $0.id == cmd.id }) { config.commands[i].order = newOrder }
            }
        }
    }

    private func addCommand() {
        let combo = model.store.commands.compactMap(\.shortcut).first
        let order = (model.store.commands.filter { $0.shortcut == combo }.map(\.order).max() ?? -1) + 1
        let command = Command(name: "New command", shortcut: combo, order: order,
                              action: .prompt(PromptAction(provider: .appleOnDevice, instructions: "",
                                                           template: "{{selection}}")))
        model.store.update { $0.commands.append(command) }
        selection = command.id
    }

    private func deleteSelected() {
        guard let id = selection else { return }
        model.store.update { $0.commands.removeAll { $0.id == id } }
        selection = model.store.commands.first?.id
    }

    private func duplicateSelected() {
        guard let id = selection, var copy = model.store.commands.first(where: { $0.id == id }) else { return }
        copy.id = UUID()
        copy.name += " copy"
        copy.order += 1
        model.store.update { $0.commands.append(copy) }
        selection = copy.id
    }
}

private struct CommandRow: View {
    let command: Command
    let digit: Int?

    var body: some View {
        HStack(spacing: 8) {
            Text(digit.map { $0 <= 9 ? "\($0)" : "·" } ?? " ")
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 12)
            VStack(alignment: .leading, spacing: 1) {
                Text(command.name).foregroundStyle(command.enabled ? .primary : .secondary)
                if command.action.prompt?.provider == .openRouter {
                    Text("OpenRouter").font(.caption2).foregroundStyle(.orange)
                } else {
                    Text("On device").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
