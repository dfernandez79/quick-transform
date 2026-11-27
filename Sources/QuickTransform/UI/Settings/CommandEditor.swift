import QuickTransformCore
import SwiftUI

struct CommandEditor: View {
    @Environment(AppModel.self) private var model
    let commandID: UUID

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
        Form {
            Section {
                TextField("Name", text: command.name)
                Toggle("Enabled", isOn: command.enabled)
                LabeledContent("Shortcut") {
                    HStack {
                        ShortcutRecorder(combo: command.shortcut)
                        if let combo = command.wrappedValue.shortcut, model.hotkeyConflicts.contains(combo) {
                            Label("In use by another app", systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange).font(.caption)
                        }
                    }
                }
                PrivacyBadge(command: command.wrappedValue).font(.callout)
            }

            if let prompt {
                PromptSection(prompt: prompt, output: command.output)
            } else {
                Text("Shell commands are not supported in this version.").foregroundStyle(.secondary)
            }

            Section("Behavior") {
                Picker("Output", selection: command.output) {
                    Text("Replace selection").tag(OutputMode.replace)
                    Text("Copy to clipboard").tag(OutputMode.clipboard)
                }
                .disabled(command.wrappedValue.action.prompt?.resultKind == .image)
                Picker("When nothing is selected", selection: command.emptySelection) {
                    Text("Show an error").tag(EmptySelectionPolicy.abort)
                    Text("Use the clipboard").tag(EmptySelectionPolicy.useClipboard)
                    Text("Select all, then run").tag(EmptySelectionPolicy.selectAll)
                }
                Stepper(value: Binding(
                    get: { Int(command.wrappedValue.timeoutSeconds) },
                    set: { command.wrappedValue.timeout = .seconds($0) }), in: 1...600, step: 5) {
                    LabeledContent("Timeout", value: "\(Int(command.wrappedValue.timeoutSeconds)) s")
                }
            }

            ValidationSection(command: command.wrappedValue)
            TestSection(command: command.wrappedValue)
        }
        .formStyle(.grouped)
    }
}

private struct PromptSection: View {
    @Environment(AppModel.self) private var model
    @Binding var prompt: PromptAction
    @Binding var output: OutputMode
    @State private var showingModels = false

    var body: some View {
        Section("Model") {
            Picker("Provider", selection: $prompt.provider) {
                Text("Apple (on device)").tag(ProviderID.appleOnDevice)
                Text("OpenRouter").tag(ProviderID.openRouter)
            }
            if prompt.provider == .appleOnDevice {
                if case .unavailable(let reason) = AppleFMProvider.availabilityReason() {
                    Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
            } else {
                LabeledContent("Model") {
                    HStack {
                        TextField("Model slug", text: $prompt.model, prompt: Text("vendor/model"))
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
                    ForEach(ReasoningEffort.allCases, id: \.self) { Text($0.rawValue).tag(ReasoningEffort?.some($0)) }
                }
            }
            Picker("Result", selection: $prompt.resultKind) {
                Text("Text").tag(ResultKind.text)
                Text("Image").tag(ResultKind.image)
            }
            .onChange(of: prompt.resultKind) { _, kind in if kind == .image { output = .clipboard } }
            OptionalNumberField(title: "Temperature", value: $prompt.temperature, placeholder: "default")
            OptionalIntField(title: "Max output tokens", value: $prompt.maxOutputTokens, placeholder: "default")
        }

        Section("Prompt") {
            VStack(alignment: .leading, spacing: 4) {
                Text("Instructions (system prompt)").font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $prompt.instructions)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 60)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Template").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Menu("Insert placeholder") {
                        ForEach(Placeholder.allCases, id: \.self) { p in
                            Button("\(p.label)  \(p.token)") { insert(p) }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
                TextEditor(text: $prompt.template)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 70)
                Text("If the template has no {{selection}}, the selection is added after a blank line.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }

        Section("Context sent with the prompt") {
            Toggle("App name  {{app}}", isOn: $prompt.context.appName)
            Toggle("Window title  {{window_title}}", isOn: $prompt.context.windowTitle)
            Toggle("Page URL (browsers)  {{url}}", isOn: $prompt.context.url)
            Toggle("Clipboard  {{clipboard}}", isOn: $prompt.context.clipboard)
            Toggle("Date and time  {{date}}", isOn: $prompt.context.dateTime)
            Stepper(value: Binding(
                get: { prompt.context.surroundingText ?? 0 },
                set: { prompt.context.surroundingText = $0 == 0 ? nil : $0 }), in: 0...4000, step: 100) {
                LabeledContent("Surrounding text  {{before}} {{after}}",
                               value: (prompt.context.surroundingText ?? 0) == 0 ? "Off" : "\(prompt.context.surroundingText!) chars")
            }
        }

        Section("Clean-up") {
            Toggle("Trim whitespace", isOn: $prompt.postProcess.trim)
            Toggle("Remove a code fence around the whole answer", isOn: $prompt.postProcess.stripCodeFence)
            Toggle("Remove a \"Here is…:\" lead-in line", isOn: $prompt.postProcess.stripPreamble)
            Toggle("Match the selection's trailing newline", isOn: $prompt.postProcess.matchTrailingNewline)
        }
    }

    private func insert(_ p: Placeholder) {
        prompt.template += p.token
        switch p {
        case .app: prompt.context.appName = true
        case .windowTitle: prompt.context.windowTitle = true
        case .url: prompt.context.url = true
        case .clipboard: prompt.context.clipboard = true
        case .date: prompt.context.dateTime = true
        case .before, .after: if (prompt.context.surroundingText ?? 0) == 0 { prompt.context.surroundingText = 500 }
        case .selection: break
        }
    }
}

private struct ValidationSection: View {
    @Environment(AppModel.self) private var model
    let command: Command

    var body: some View {
        let issues = CommandValidator.validate(command, hasOpenRouterKey: model.hasOpenRouterKey)
        if !issues.isEmpty {
            Section {
                ForEach(issues, id: \.description) { issue in
                    Label(issue.description, systemImage: issue.isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(issue.isError ? .red : .orange)
                }
            }
        }
    }
}

private struct TestSection: View {
    @Environment(AppModel.self) private var model
    let command: Command
    @State private var sample = "Their going to the libary tomorow, and they will brings they're books."
    @State private var result: String?
    @State private var image: NSImage?
    @State private var error: String?
    @State private var running = false
    @State private var task: Task<Void, Never>?

    var body: some View {
        Section("Test") {
            TextEditor(text: $sample).frame(minHeight: 50).font(.body)
            HStack {
                Button(running ? "Cancel" : "Test") { running ? task?.cancel() : runTest() }
                    .keyboardShortcut(.return, modifiers: .command)
                if running { ProgressView().controlSize(.small) }
                Spacer()
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            }
            if let result {
                Text(result).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            }
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: 200)
            }
        }
    }

    private func runTest() {
        error = nil
        result = nil
        image = nil
        running = true
        let command = command
        let sample = sample
        task = Task {
            defer { running = false }
            do {
                switch try await model.coordinator.test(command, sample: sample) {
                case .text(let s): result = s
                case .image(let data, _): image = NSImage(data: data)
                }
            } catch is CancellationError {
            } catch {
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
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
        .task { await model.catalog.refreshIfStale() }
    }
}

struct OptionalNumberField: View {
    let title: String
    @Binding var value: Double?
    let placeholder: String

    var body: some View {
        TextField(title, value: $value, format: .number, prompt: Text(placeholder))
    }
}

struct OptionalIntField: View {
    let title: String
    @Binding var value: Int?
    let placeholder: String

    var body: some View {
        TextField(title, value: $value, format: .number, prompt: Text(placeholder))
    }
}
