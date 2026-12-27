import QuickTransformCore
import SwiftUI

/// One command (design §3.6): what identifies it at the top, the rest in tabs.
struct CommandEditor: View {
    enum Tab: String, CaseIterable {
        case transformation = "Transformation", behavior = "Behavior"
    }

    @Environment(AppModel.self) private var model
    let commandID: UUID
    @Binding var tab: Tab

    private var command: Binding<Command> {
        Binding(
            get: { model.store.commands.first { $0.id == commandID } ?? Command(name: "", action: .prompt(.init(provider: .appleOnDevice))) },
            set: { model.store.updateCommand($0) })
    }

    /// What the engine says about the script, a moment after typing stops.
    @State private var scriptError: ScriptError?
    /// Its name when the editor opened.
    @State private var nameBefore: String?

    var body: some View {
        let issues = CommandValidator.validate(command.wrappedValue, missingKeys: model.missingKeys,
                                               commandNames: Set(model.store.commands.map(\.name)))
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 16) {
                    TitleField(name: command.name)
                    Toggle("Enabled", isOn: command.enabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden() // VoiceOver still reads it
                        .help(command.wrappedValue.enabled ? "Disable command" : "Enable command")
                }
                IssueList(issues: issues.filter { $0 == .emptyName })
                if let renamed { Label(renamed, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                shortcutRow
                if needsApproval { approvalRow }
                TabPicker(tab: $tab, flagged: flagged(issues))
                    .padding(.top, 12) // reads as one group with the content below
            }
            .padding(.horizontal, 20)

            let shown = issues.filter { $0.tab == tab }
            switch tab {
            case .transformation:
                TransformationTab(action: command.action, issues: shown, scriptError: scriptError, needsApproval: needsApproval)
                    .padding(EdgeInsets(top: 12, leading: 20, bottom: 16, trailing: 20))
            case .behavior:
                BehaviorTab(command: command, issues: shown)
            }
        }
        .onAppear { if nameBefore == nil { nameBefore = command.wrappedValue.name } }
        .task(id: command.wrappedValue.action.script?.script) {
            guard let script = command.wrappedValue.action.script?.script else { return scriptError = nil }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            let error = await ScriptEngine.check(script)
            if !Task.isCancelled { scriptError = error }
        }
    }

    /// Scripts find a command by its name, so a new name can break them.
    private var renamed: String? {
        guard let nameBefore, !model.store.commands.contains(where: { $0.name == nameBefore }) else { return nil }
        let scripts = model.store.commands.filter { command in
            command.action.script.map { ScriptSyntax.commandNames($0.script).contains(nameBefore) } ?? false
        }
        guard !scripts.isEmpty else { return nil }
        return "\(scripts.map { "“\($0.displayName)”" }.formatted()) still \(scripts.count == 1 ? "references" : "reference") “\(nameBefore)”."
    }

    private var needsApproval: Bool {
        !model.store.isApproved(command.wrappedValue)
    }

    private var approvalRow: some View {
        HStack(spacing: 8) {
            Label("This script requires approval to run.", systemImage: "hand.raised.fill").foregroundStyle(.orange)
            Spacer()
            Button("Review…") { model.windows.showReview(commandID) }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 38)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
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
        // An unfinished setup of a provider is explained in the Transformation tab; no dot for it.
        var tabs = Set(issues.filter { if case .missingKey = $0 { false } else { $0 != .missingModel } }.compactMap(\.tab))
        if scriptError != nil { tabs.insert(.transformation) }
        if command.wrappedValue.action.prompt?.provider == .appleOnDevice,
           AppleFMProvider.availabilityReason() != .ready { tabs.insert(.transformation) }
        return tabs
    }
}

private extension ValidationIssue {
    /// The tab that can fix it. Nil for the ones shown at the top.
    var tab: CommandEditor.Tab? {
        switch self {
        case .unknownPlaceholder, .imageOnDevice, .missingModel, .missingKey, .permissionOff, .unknownCommand: .transformation
        case .invalidTimeout, .invalidHost: .behavior
        case .emptyName: nil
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

/// What does the work, and its settings.
private struct TransformationTab: View {
    @Environment(AppModel.self) private var model
    @Binding var action: Action
    let issues: [ValidationIssue]
    let scriptError: ScriptError?
    let needsApproval: Bool
    /// What the menu switched away from, so trying the other kind loses nothing.
    @State private var lastPrompt: PromptAction?
    @State private var lastScript: ScriptAction?
    /// The model of each provider, because another one doesn't have it.
    @State private var lastModels: [ProviderID: String] = [:]
    @State private var showingModels = false
    @State private var inserter = PromptInserter()

    private enum Engine: Hashable { case model(ProviderID), javaScript }

    private var engine: Binding<Engine> {
        Binding {
            switch action {
            case .prompt(let prompt): .model(prompt.provider)
            case .script: .javaScript
            }
        } set: { engine in
            switch (engine, action) {
            case (.model(let provider), .prompt(var prompt)):
                switchProvider(of: &prompt, to: provider)
                action = .prompt(prompt)
            case (.model(let provider), .script(let script)):
                lastScript = script
                var prompt = lastPrompt ?? PromptAction(provider: provider)
                switchProvider(of: &prompt, to: provider)
                action = .prompt(prompt)
            case (.javaScript, .prompt(let prompt)):
                lastPrompt = prompt
                action = .script(lastScript ?? ScriptAction())
            case (.javaScript, .script):
                break
            }
        }
    }

    private func switchProvider(of prompt: inout PromptAction, to provider: ProviderID) {
        guard provider != prompt.provider else { return }
        if prompt.provider.hasModels { lastModels[prompt.provider] = prompt.model }
        if provider.hasModels { prompt.model = lastModels[provider] ?? "" }
        prompt.provider = provider
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                row("Transform with") {
                    Picker("Transform with", selection: engine) {
                        Section("AI model") {
                            Text("Apple Intelligence (On-Device)").tag(Engine.model(.appleOnDevice))
                            Text("OpenRouter").tag(Engine.model(.openRouter))
                            Text("OpenAI").tag(Engine.model(.openAI))
                        }
                        Section("Code") {
                            Text("JavaScript").tag(Engine.javaScript)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    // Switching away and back must not count as writing the script here.
                    .disabled(needsApproval)
                }
                if let prompt, prompt.wrappedValue.provider.hasModels { modelRows(prompt) }
            }
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))

            if let prompt {
                if prompt.wrappedValue.provider == .appleOnDevice, case .unavailable(let reason) = AppleFMProvider.availabilityReason() {
                    Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                IssueList(issues: issues.filter { $0 != .missingModel }) // that one is beside the model
                PlainTextView(text: prompt.prompt, kind: .prompt, inserter: inserter)
                    .editorBox()
                promptFooter(prompt.wrappedValue)
            } else if let script {
                IssueList(issues: issues)
                ScriptEditor(script: script, error: scriptError)
            }
        }
    }

    private var prompt: Binding<PromptAction>? {
        guard let current = action.prompt else { return nil }
        return Binding(get: { action.prompt ?? current }, set: { action = .prompt($0) })
    }

    private var script: Binding<ScriptAction>? {
        guard let current = action.script else { return nil }
        return Binding(get: { action.script ?? current }, set: { action = .script($0) })
    }

    private func row(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer()
            content()
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 38)
    }

    @ViewBuilder private func modelRows(_ prompt: Binding<PromptAction>) -> some View {
        Divider().padding(.horizontal, 12)
        row("Model") {
            if issues.contains(.missingModel) {
                let message = ValidationIssue.missingModel.description
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .help(message)
                    .accessibilityLabel(message)
            }
            TextField("Model", text: prompt.model, prompt: Text(prompt.wrappedValue.provider == .openAI ? "model" : "vendor/model"))
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .frame(maxWidth: 280)
            Button("Browse…") { showingModels = true }
                .popover(isPresented: $showingModels, arrowEdge: .bottom) {
                    ModelPicker(catalog: model.catalog(of: prompt.wrappedValue.provider), kind: prompt.wrappedValue.resultKind, selection: prompt.model, isPresented: $showingModels)
                }
        }
        Divider().padding(.horizontal, 12)
        row("Reasoning effort") {
            Picker("Reasoning effort", selection: prompt.effort) {
                Text("Model default").tag(ReasoningEffort?.none)
                ForEach(ReasoningEffort.allCases, id: \.self) { Text($0.label).tag(ReasoningEffort?.some($0)) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    private func promptFooter(_ prompt: PromptAction) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                switch prompt.provider {
                case .appleOnDevice: Label("Text stays on this Mac.", systemImage: "lock.laptopcomputer")
                case .openRouter: Label("Text is sent to OpenRouter.", systemImage: "network")
                case .openAI: Label("Text is sent to \(model.openAIServer.destination).", systemImage: "network")
                }
                if !TemplateRenderer.placeholders(in: prompt.prompt).contains(.selection) {
                    Text("Selected text is appended automatically.")
                }
            }
            .foregroundStyle(.secondary)
            Spacer()
            Menu("Insert Placeholder") {
                ForEach(Placeholder.allCases, id: \.self) { p in
                    Button("\(p.label)  \(p.token)") { inserter.insert(p.token) }
                }
            }
            .fixedSize()
        }
    }
}

private struct BehaviorTab: View {
    @Binding var command: Command
    let issues: [ValidationIssue]

    private var prompt: Binding<PromptAction>? {
        guard let current = command.action.prompt else { return nil }
        return Binding(get: { command.action.prompt ?? current }, set: { command.action = .prompt($0) })
    }

    private var script: Binding<ScriptAction>? {
        guard let current = command.action.script else { return nil }
        return Binding(get: { command.action.script ?? current }, set: { command.action = .script($0) })
    }

    var body: some View {
        Form {
            Section {
                if let prompt {
                    Picker("Result", selection: prompt.resultKind) {
                        Text("Text").tag(ResultKind.text)
                        Text("Image").tag(ResultKind.image)
                    }
                }
                if prompt?.wrappedValue.resultKind == .image {
                    LabeledContent("Send result to", value: "Clipboard (always for images)")
                } else {
                    Picker(selection: $command.output) {
                        Text("Replace selection").tag(OutputMode.replace)
                        Text("Copy to clipboard").tag(OutputMode.clipboard)
                    } label: {
                        Text(prompt == nil ? "Send text to" : "Send result to")
                        if prompt == nil { Text("Other formats go to the clipboard.") }
                    }
                }
                Picker("When nothing is selected", selection: $command.emptySelection) {
                    ForEach(EmptySelectionPolicy.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                LabeledContent("Timeout") {
                    HStack {
                        Text("\(Int(command.timeoutSeconds)) seconds")
                        Stepper("Timeout", value: Binding(
                            get: { Int(command.timeoutSeconds) },
                            set: { command.timeout = .seconds($0) }), in: 1...600, step: 5)
                            .labelsHidden()
                    }
                }
                IssueList(issues: issues)
            }
            if let prompt, prompt.wrappedValue.resultKind == .text {
                Section("Output cleanup") {
                    Toggle("Trim whitespace", isOn: prompt.postProcess.trim)
                    Toggle("Preserve trailing line break", isOn: prompt.postProcess.matchTrailingNewline)
                }
            }
            if let script { ScriptPermissions(script: script) }
        }
        .formStyle(.grouped)
    }
}

struct ModelPicker: View {
    let catalog: ModelCatalog
    let kind: ResultKind
    @Binding var selection: String
    @Binding var isPresented: Bool
    @State private var query = ""

    var body: some View {
        let all = catalog.models(for: kind)
        let models = all.filter {
            query.isEmpty || $0.id.localizedCaseInsensitiveContains(query) || $0.displayName.localizedCaseInsensitiveContains(query)
        }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SearchField(prompt: "Search \(kindName) models", text: $query)
                Button {
                    Task { await catalog.refreshIfStale(force: true) }
                } label: {
                    // The hidden icon keeps the button's size.
                    Image(systemName: "arrow.clockwise")
                        .opacity(catalog.isLoading ? 0 : 1)
                        .overlay { if catalog.isLoading { ProgressView().controlSize(.mini) } }
                }
                .help("Refresh the model list")
                .accessibilityLabel(catalog.isLoading ? "Loading the model list" : "Refresh the model list")
                .disabled(catalog.isLoading)
            }
            status(count: all.count)
                .font(.caption)
                .lineLimit(1)
                .padding(.horizontal, 4)
            List(models) { m in
                Button {
                    selection = m.id
                    isPresented = false
                } label: {
                    VStack(alignment: .leading) {
                        Text(m.displayName)
                        if m.displayName != m.id { Text(m.id).font(.caption).foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .scrollContentBackground(.hidden) // only the popover's own glass
            .overlay {
                if models.isEmpty, !catalog.isLoading {
                    Text(catalog.catalog == nil ? "Press ↻ to load the model list." : "No matching models")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .frame(width: 380, height: 420)
        // The form row that opens this popover aligns its fields to the right.
        .multilineTextAlignment(.leading)
        .onAppear { catalog.load() }
        .task { await catalog.refreshIfStale() }
    }

    private var kindName: String { kind == .image ? "image" : "text" }

    /// Always one line, so nothing moves while the list loads.
    @ViewBuilder private func status(count: Int) -> some View {
        if let error = catalog.lastError, !catalog.isLoading {
            Text(error).foregroundStyle(.red).help(error)
        } else if let list = catalog.catalog {
            Text("\(count) \(kindName) models, updated \(list.fetchedAt.formatted(.relative(presentation: .named)))")
                .foregroundStyle(.secondary)
        } else {
            Text(catalog.isLoading ? "Loading the model list…" : "No model list yet").foregroundStyle(.secondary)
        }
    }
}
