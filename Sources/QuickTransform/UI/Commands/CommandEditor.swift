import QuickTransformCore
import SwiftUI

/// One command (design §3.6): what identifies it at the top, the rest in tabs.
struct CommandEditor: View {
    enum Tab: String, CaseIterable {
        case prompt = "Prompt", model = "Model", behavior = "Behavior"
    }

    @Environment(AppModel.self) private var model
    let commandID: UUID
    @Binding var tab: Tab

    private var command: Binding<Command> {
        Binding(
            get: { model.store.commands.first { $0.id == commandID } ?? Command(name: "", action: .prompt(.init(provider: .appleOnDevice))) },
            set: { model.store.updateCommand($0) })
    }

    private var prompt: Binding<PromptAction>? {
        guard command.wrappedValue.action.prompt != nil else { return nil }
        return Binding(
            get: { command.wrappedValue.action.prompt ?? PromptAction(provider: .appleOnDevice) },
            set: { command.wrappedValue.action = .prompt($0) })
    }

    var body: some View {
        let issues = CommandValidator.validate(command.wrappedValue, hasOpenRouterKey: model.hasOpenRouterKey)
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 16) {
                    TitleField(name: command.name)
                    Toggle("Enabled", isOn: command.enabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden() // VoiceOver still reads it
                        .help(command.wrappedValue.enabled ? "Turn off this command" : "Turn on this command")
                }
                IssueList(issues: issues.filter { $0 == .emptyName })
                shortcutRow
                if prompt != nil {
                    TabPicker(tab: $tab, flagged: flagged(issues))
                        .padding(.top, 12) // reads as one group with the content below
                }
            }
            .padding(.horizontal, 20)

            if let prompt {
                let shown = issues.filter { $0.tab == tab }
                switch tab {
                case .prompt: CommandPromptTab(prompt: prompt, issues: shown).padding(EdgeInsets(top: 12, leading: 20, bottom: 16, trailing: 20))
                case .model: CommandModelTab(prompt: prompt, issues: shown)
                case .behavior: CommandBehaviorTab(command: command, prompt: prompt, issues: shown)
                }
            } else {
                ContentUnavailableView("Shell commands are not supported in this version", systemImage: "terminal")
            }
        }
    }

    private var shortcutRow: some View {
        let shortcut = command.wrappedValue.shortcut
        let section = CommandGroups.sections(model.store.commands).first { $0.combo == shortcut }
        return HStack(spacing: 8) {
            Text("Shortcut")
            Spacer()
            if let shortcut, model.hotkeyConflicts.contains(shortcut) {
                Label("In use by another app", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.caption)
            }
            ShortcutRecorder(combo: command.shortcut, digit: section?.digit(for: commandID))
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 38)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }

    private func flagged(_ issues: [ValidationIssue]) -> Set<Tab> {
        // An unfinished OpenRouter setup is explained in the Model tab; no dot for it.
        var tabs = Set(issues.filter { $0 != .missingModel && $0 != .missingOpenRouterKey }.compactMap(\.tab))
        if prompt?.wrappedValue.provider == .appleOnDevice, AppleFMProvider.availabilityReason() != .ready { tabs.insert(.model) }
        return tabs
    }
}

private extension ValidationIssue {
    /// The tab that can fix it. Nil for the ones shown at the top.
    var tab: CommandEditor.Tab? {
        switch self {
        case .unknownPlaceholder: .prompt
        case .imageOnDevice, .missingModel, .missingOpenRouterKey: .model
        case .invalidTimeout: .behavior
        case .emptyName, .shellNotSupported: nil
        }
    }
}

/// The window's only visible title. Clicking it shows a text field in place, as
/// in Contacts. Its box has the same edges as the shortcut row's.
private struct TitleField: View {
    @Binding var name: String
    /// The text field exists only while editing. Otherwise AppKit focuses it by
    /// itself, for example when the sidebar with the focused list collapses.
    @State private var editing = false
    @FocusState private var focused: Bool
    @State private var hovering = false
    @State private var original = ""

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        Group {
            if editing {
                TextField("Command name", text: $name)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onAppear { focused = true }
                    .onChange(of: focused) { _, isFocused in if !isFocused { editing = false } }
                    .onSubmit { editing = false }
                    .onExitCommand {
                        name = original
                        editing = false
                    }
                    .titleBox()
                    .background(Color(nsColor: .textBackgroundColor), in: shape)
                    .overlay { shape.strokeBorder(Color.accentColor) }
            } else {
                Button {
                    original = name
                    editing = true
                } label: {
                    Text(name.isEmpty ? "Command name" : name)
                        .foregroundStyle(name.isEmpty ? .secondary : .primary)
                        .lineLimit(1)
                        .titleBox()
                        .background { if hovering { shape.fill(.quaternary.opacity(0.5)) } }
                        .contentShape(shape)
                }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .onDisappear { hovering = false }
                .help("Click to rename")
                .accessibilityHint("Renames the command")
            }
        }
        .font(.title2.weight(.semibold))
    }
}

private extension View {
    func titleBox() -> some View {
        padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 38, maxHeight: 38, alignment: .leading)
    }
}

/// The tabs. One with a problem gets an orange dot, since it may be hidden.
private struct TabPicker: View {
    @Binding var tab: CommandEditor.Tab
    let flagged: Set<CommandEditor.Tab>

    var body: some View {
        Picker("Settings", selection: $tab) {
            ForEach(CommandEditor.Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .buttonSizing(.flexible)
        .labelsHidden()
        .overlay {
            HStack(spacing: 0) {
                ForEach(CommandEditor.Tab.allCases, id: \.self) { item in
                    Color.clear.overlay(alignment: .trailing) {
                        if flagged.contains(item) {
                            Circle().fill(.orange).frame(width: 7, height: 7).padding(.trailing, 14)
                                .accessibilityLabel("\(item.rawValue) needs attention")
                        }
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }
}

private struct IssueList: View {
    let issues: [ValidationIssue]

    var body: some View {
        ForEach(issues, id: \.description) { issue in
            Label(issue.description, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}

private struct CommandPromptTab: View {
    @Binding var prompt: PromptAction
    let issues: [ValidationIssue]
    @State private var inserter = PromptInserter()

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        VStack(alignment: .leading, spacing: 10) {
            PromptTextView(text: $prompt.prompt, inserter: inserter)
                .background(Color(nsColor: .textBackgroundColor), in: shape)
                .clipShape(shape)
                .overlay { shape.strokeBorder(.separator) }
            IssueList(issues: issues)
            HStack(alignment: .firstTextBaseline) {
                if !TemplateRenderer.placeholders(in: prompt.prompt).contains(.selection) {
                    Text("The selected text is added at the end.").foregroundStyle(.secondary)
                }
                Spacer()
                Menu("Insert Placeholder…") {
                    ForEach(Placeholder.allCases, id: \.self) { p in
                        Button("\(p.label)  \(p.token)") { inserter.insert(p.token) }
                    }
                }
                .fixedSize()
            }
        }
    }
}

private struct CommandModelTab: View {
    @Environment(AppModel.self) private var model
    @Binding var prompt: PromptAction
    let issues: [ValidationIssue]
    @State private var showingModels = false

    var body: some View {
        Form {
            Section {
                Picker("Provider", selection: $prompt.provider) {
                    Text("Apple, on device").tag(ProviderID.appleOnDevice)
                    Text("OpenRouter").tag(ProviderID.openRouter)
                }
                if prompt.provider == .openRouter {
                    LabeledContent("Model") {
                        HStack {
                            TextField("Model", text: $prompt.model, prompt: Text("vendor/model"))
                                .labelsHidden()
                            Button("Browse…") { showingModels = true }
                                .popover(isPresented: $showingModels, arrowEdge: .bottom) {
                                    ModelPicker(kind: prompt.resultKind, selection: $prompt.model, isPresented: $showingModels)
                                        .environment(model)
                                }
                        }
                    }
                    Picker("Reasoning effort", selection: $prompt.effort) {
                        Text("Model default").tag(ReasoningEffort?.none)
                        ForEach(ReasoningEffort.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(ReasoningEffort?.some($0)) }
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if prompt.provider == .openRouter {
                        Label("Text is sent to OpenRouter.", systemImage: "network")
                    } else if case .unavailable(let reason) = AppleFMProvider.availabilityReason() {
                        Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    } else {
                        Label("Text stays on this Mac.", systemImage: "lock.laptopcomputer")
                    }
                    IssueList(issues: issues)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .formStyle(.grouped)
    }
}

private struct CommandBehaviorTab: View {
    @Binding var command: Command
    @Binding var prompt: PromptAction
    let issues: [ValidationIssue]

    var body: some View {
        Form {
            Section {
                Picker("Result", selection: $prompt.resultKind) {
                    Text("Text").tag(ResultKind.text)
                    Text("Image").tag(ResultKind.image)
                }
                if prompt.resultKind == .image {
                    LabeledContent("Send it to", value: "Clipboard, always for images")
                } else {
                    Picker("Send it to", selection: $command.output) {
                        Text("Replace selection").tag(OutputMode.replace)
                        Text("Copy to clipboard").tag(OutputMode.clipboard)
                    }
                }
                Picker("When nothing is selected", selection: $command.emptySelection) {
                    Text("Show an error").tag(EmptySelectionPolicy.abort)
                    Text("Use the clipboard").tag(EmptySelectionPolicy.useClipboard)
                    Text("Select all, then run").tag(EmptySelectionPolicy.selectAll)
                }
                LabeledContent("Stop after") {
                    HStack {
                        Text("\(Int(command.timeoutSeconds)) seconds")
                        Stepper("Stop after", value: Binding(
                            get: { Int(command.timeoutSeconds) },
                            set: { command.timeout = .seconds($0) }), in: 1...600, step: 5)
                            .labelsHidden()
                    }
                }
                IssueList(issues: issues)
            }
            if prompt.resultKind == .text {
                Section("Clean up the answer") {
                    Toggle("Trim whitespace", isOn: $prompt.postProcess.trim)
                    Toggle("Match the selection’s last line break", isOn: $prompt.postProcess.matchTrailingNewline)
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct ModelPicker: View {
    @Environment(AppModel.self) private var model
    let kind: ResultKind
    @Binding var selection: String
    @Binding var isPresented: Bool
    @State private var query = ""

    var body: some View {
        let models = model.catalog.models(for: kind).filter {
            query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) || $0.displayName.localizedCaseInsensitiveContains(query)
        }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Search \(kind == .image ? "image" : "text") models", text: $query)
                    .textFieldStyle(.roundedBorder)
                Button {
                    Task { await model.catalog.refreshIfStale(force: true) }
                } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh the model list")
                    .disabled(model.catalog.isLoading)
            }
            if model.catalog.isLoading { ProgressView().controlSize(.small) }
            if let err = model.catalog.lastError { Text(err).font(.caption).foregroundStyle(.red) }
            List(models) { m in
                Button {
                    selection = m.id
                    isPresented = false
                } label: {
                    VStack(alignment: .leading) {
                        Text(m.displayName)
                        Text(m.id).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .overlay {
                if models.isEmpty, !model.catalog.isLoading {
                    Text(model.catalog.catalog == nil ? "Press ↻ to load the model list." : "No matching models.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .frame(width: 380, height: 420)
        // The form row that opens this popover aligns its fields to the right.
        .multilineTextAlignment(.leading)
        .onAppear { model.catalog.load() }
        .task { await model.catalog.refreshIfStale() }
    }
}
