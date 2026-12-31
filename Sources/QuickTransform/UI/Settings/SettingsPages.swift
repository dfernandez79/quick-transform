import AppKit
import QuickTransformCore
import SwiftUI

/// Secondary text under a control.
private struct Hint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// The line between two groups of settings. The form would only draw it under the
/// controls, so it extends to the left, and the page clips it at the margin.
private struct GroupDivider: View {
    var body: some View {
        Divider()
            .padding(.leading, -SettingsTabController.width)
            .padding(.vertical, 8)
    }
}

struct ProvidersPage: View {
    @Environment(AppModel.self) private var model
    @State private var keyDraft = ""
    @State private var verifying = false
    @State private var keyInfo: OpenRouterKeyInfo?
    @State private var verifyError: String?

    var body: some View {
        Form {
            LabeledContent("OpenRouter key:") {
                VStack(alignment: .leading) {
                    if model.hasOpenRouterKey {
                        Text("Saved in Keychain")
                        HStack {
                            Button("Verify Key") { verify() }.disabled(verifying)
                            Button("Remove Key", role: .destructive) {
                                model.saveOpenRouterKey("")
                                keyInfo = nil
                            }
                            if verifying { ProgressView().controlSize(.small) }
                        }
                    } else {
                        SecureField("OpenRouter key", text: $keyDraft, prompt: Text("sk-or-…")).labelsHidden()
                        Button("Save to Keychain") {
                            model.saveOpenRouterKey(keyDraft)
                            keyDraft = ""
                            verify()
                        }
                        .disabled(keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if let verifyError { Label(verifyError, systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
                    Hint("Text is sent to OpenRouter. The key is read from Keychain only during requests.")
                }
            }
            .padding(.bottom, 8)
            if let info = keyInfo {
                if let label = info.label { LabeledContent("Key name:", value: label) }
                if let remaining = info.limit_remaining {
                    LabeledContent("Credit remaining:", value: remaining.formatted(.currency(code: "USD")))
                } else if let usage = info.usage {
                    LabeledContent("Usage:", value: usage.formatted(.currency(code: "USD")))
                }
            }
            GroupDivider()
            OpenAISettings()
            GroupDivider()
            LabeledContent("Apple Intelligence:") {
                VStack(alignment: .leading) {
                    switch AppleFMProvider.availabilityReason() {
                    case .ready:
                        Label { Text("Available") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    case .unavailable(let reason):
                        Label { Text(reason) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    }
                    Hint("Runs on this Mac. Long selections may exceed its context window.")
                }
            }
        }
    }

    private func verify() {
        guard let key = Keychain.read() else { return }
        verifying = true
        verifyError = nil
        Task {
            defer { verifying = false }
            do { keyInfo = try await OpenRouterProvider.verifyKey(key) }
            catch { verifyError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription }
        }
    }
}

/// The base URL and its key (design §9.3).
private struct OpenAISettings: View {
    @Environment(AppModel.self) private var model
    @State private var address = ""
    @State private var keyDraft = ""
    @State private var busy = false
    @State private var addressError: String?
    @State private var verified: String?
    @State private var verifyError: String?

    private var server: OpenAIServer { model.openAIServer }

    var body: some View {
        LabeledContent("OpenAI base URL:") {
            VStack(alignment: .leading) {
                TextField("OpenAI base URL", text: $address, prompt: Text(OpenAIServer.openAI.url.absoluteString))
                    .labelsHidden()
                    .onSubmit { save(address) }
                    .onChange(of: address) { addressError = nil }
                HStack {
                    Button("Save") { save(address) }.disabled(busy || address == server.url.absoluteString)
                    if server != .openAI {
                        Button("Reset to OpenAI") { save(OpenAIServer.openAI.url.absoluteString) }.disabled(busy)
                    }
                    if busy { ProgressView().controlSize(.small) }
                }
                if let addressError { Label(addressError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                Hint("Also works with servers compatible with OpenAI, such as LiteLLM, Ollama, and LM Studio. Saved only on this Mac.")
            }
        }
        .onAppear { address = server.url.absoluteString }
        LabeledContent("OpenAI key:") {
            VStack(alignment: .leading) {
                if model.hasOpenAIKey {
                    Text("Saved in Keychain")
                } else {
                    SecureField("OpenAI key", text: $keyDraft, prompt: Text(server.isOpenAI ? "sk-…" : "Optional")).labelsHidden()
                }
                HStack {
                    if !model.hasOpenAIKey {
                        Button("Save to Keychain") {
                            model.saveOpenAIKey(keyDraft)
                            guard model.hasOpenAIKey else { return verifyError = "Couldn’t save the key to Keychain." }
                            keyDraft = ""
                            verify()
                        }
                        .disabled(keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if !model.missingKeys.contains(.openAI) { Button("Verify") { verify() } }
                    if model.hasOpenAIKey {
                        Button("Remove Key", role: .destructive) {
                            model.saveOpenAIKey("")
                            forgetResult()
                        }
                    }
                }
                .disabled(busy)
                if let verified {
                    Label { Text(verified) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                }
                if let verifyError { Label(verifyError, systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
                Hint("Text is sent to \(server.destination). Each base URL has its own key.")
            }
        }
    }

    private func forgetResult() {
        verified = nil
        verifyError = nil
    }

    private func save(_ text: String) {
        guard !busy else { return }
        do {
            let typed = try OpenAIServer(text)
            busy = true
            Task {
                let problem = await model.setOpenAIServer(typed)
                address = server.url.absoluteString
                busy = false
                keyDraft = "" // it was for the address before
                forgetResult()
                await Task.yield() // the new text clears the error first
                addressError = problem.map { "Saved, but not checked. \($0)" }
            }
        } catch {
            addressError = error.localizedDescription
        }
    }

    private func verify() {
        busy = true
        forgetResult()
        let server = server
        Task {
            defer { busy = false }
            do {
                _ = try await OpenAIProvider(saved: server).models()
                verified = "Connected to \(server.destination)"
            } catch { verifyError = error.localizedDescription }
        }
    }
}

struct BehaviorPage: View {
    @Environment(AppModel.self) private var model

    private var settings: Binding<AppSettings> {
        Binding(get: { model.store.fileSettings }, set: { s in model.store.update { $0.settings = s } })
    }

    var body: some View {
        Form {
            Picker("Read selection with:", selection: settings.defaultReadMethod) {
                Text("Accessibility, then ⌘C").tag(ReadMethod.auto)
                Text("Always ⌘C").tag(ReadMethod.copy)
            }
            .fixedSize()
            Picker("Replace selection with:", selection: settings.defaultWriteMethod) {
                Text("Paste (⌘V, undoable)").tag(WriteMethod.paste)
                Text("Accessibility write").tag(WriteMethod.axWrite)
            }
            .fixedSize()
            GroupDivider()
            milliseconds("Copy timeout:", settings.copyTimeoutMs)
            milliseconds("Restore clipboard after:", settings.pasteRestoreDelayMs)
            milliseconds("Wait for modifier keys:", settings.modifierReleaseTimeoutMs)
            GroupDivider()
            LabeledContent("Results:") {
                VStack(alignment: .leading) {
                    Toggle("Save images to ~/Downloads/QuickTransform", isOn: settings.saveImagesToDownloads)
                    Toggle("Keep full text in the run log", isOn: Binding(
                        get: { model.local.keepFullTextInLog }, set: { model.local.keepFullTextInLog = $0 }))
                }
            }
        }
    }

    private func milliseconds(_ label: String, _ value: Binding<Int>) -> some View {
        LabeledContent(label) {
            HStack(spacing: 6) {
                Text("\(value.wrappedValue) ms").monospacedDigit().frame(width: 60, alignment: .trailing)
                Stepper(label, value: value, in: 100...3000, step: 50).labelsHidden()
            }
        }
    }
}

struct AppsPage: View {
    @Environment(AppModel.self) private var model
    @State private var showBuiltIn = false

    private var shown: [String] { model.store.fileSettings.overriddenApps(includingBuiltIn: showBuiltIn) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Change how Quick Transform reads and writes text in specific apps.")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(shown, id: \.self) { bundleID in
                        OverrideRow(bundleID: bundleID, builtIn: model.store.fileSettings.isBuiltIn(bundleID), override: Binding(
                            get: { model.store.fileSettings.appOverrides[bundleID] ?? AppOverride() },
                            set: { o in model.store.update { $0.settings.appOverrides[bundleID] = o } }),
                            // For a built-in app, "remove" restores the built-in default.
                            remove: { model.store.update { $0.settings.appOverrides[bundleID] = AppSettings.builtInOverrides[bundleID] } })
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                        Divider()
                    }
                }
            }
            .frame(height: 300)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
            .overlay { if shown.isEmpty { Text("No apps added").foregroundStyle(.secondary) } }
            HStack {
                Button("Add App…") { addApp() }
                Spacer()
                Toggle("Show built-in overrides", isOn: $showBuiltIn).toggleStyle(.checkbox)
            }
            Hint("Results for clipboard-only apps are never pasted. Terminals default to clipboard-only mode because pasting can execute commands.")
        }
    }

    private func addApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add"
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        model.store.update { $0.settings.appOverrides[id] = $0.settings.appOverrides[id] ?? AppOverride() }
        // Or adding a terminal would seem to do nothing.
        if model.store.fileSettings.isBuiltIn(id) { showBuiltIn = true }
    }
}

private struct OverrideRow: View {
    let bundleID: String
    let builtIn: Bool
    @Binding var override: AppOverride
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(appName).fontWeight(.medium)
                Text(bundleID).font(.caption).foregroundStyle(.secondary)
                Spacer()
                // Built-in entries can't be removed; a changed one can be restored.
                if builtIn {
                    Text("Built-in").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button(role: .destructive, action: remove) {
                        Image(systemName: AppSettings.builtInOverrides[bundleID] == nil ? "trash" : "arrow.uturn.backward")
                    }
                    .buttonStyle(.borderless)
                    .help(AppSettings.builtInOverrides[bundleID] == nil ? "Remove" : "Restore default")
                    .accessibilityLabel(AppSettings.builtInOverrides[bundleID] == nil ? "Remove override for \(appName)" : "Restore default for \(appName)")
                }
            }
            HStack(spacing: 16) {
                Toggle("Clipboard only", isOn: $override.clipboardOnly)
                Toggle("Read with ⌘C", isOn: $override.preferCopy)
                Picker("Write", selection: $override.writeMethod) {
                    Text("Default").tag(WriteMethod?.none)
                    Text("Paste").tag(WriteMethod?.some(.paste))
                    Text("Accessibility write").tag(WriteMethod?.some(.axWrite))
                }
                .fixedSize()
            }
            .toggleStyle(.checkbox)
            .controlSize(.small)
        }
    }

    private var appName: String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? bundleID
    }
}

struct GeneralPage: View {
    @Environment(AppModel.self) private var model
    @State private var launchAtLogin = false

    var body: some View {
        Form {
            LabeledContent("Startup:") {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        if on != model.launchAtLogin { model.launchAtLogin = on }
                    }
            }
            GroupDivider()
            LabeledContent("Feedback position:") {
                PillPositionPicker(selection: Binding(
                    get: { model.store.fileSettings.pillPosition },
                    set: { position in model.store.update { $0.settings.pillPosition = position } }))
            }
            GroupDivider()
            LabeledContent("Hyper key:") {
                VStack(alignment: .leading) {
                    Toggle("Show ⌃⌥⇧⌘ as ✦", isOn: Binding(
                        get: { model.store.fileSettings.showHyperSymbol },
                        set: { on in model.store.update { $0.settings.showHyperSymbol = on } }))
                    Hint("Changes how shortcuts appear in the app. Use another app to map those modifier keys to one key, often called Hyper, Meta, or Super.")
                }
            }
            GroupDivider()
            AccessRow(access: model.access)
            GroupDivider()
            LabeledContent("Config file:") {
                VStack(alignment: .leading) {
                    Text((model.store.file.url.path(percentEncoded: false) as NSString).abbreviatingWithTildeInPath)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.store.file.url]) }
                        Button("Open in Editor") { NSWorkspace.shared.open(model.store.file.url) }
                        Button("Reload") { model.store.reloadFromDisk() }
                    }
                    if let err = model.store.loadError {
                        Label(err, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    }
                    Hint("To sync via dotfiles, move or symlink this file to ~/.config/quick-transform/config.json, then relaunch. API keys and local state aren’t stored in this file.")
                }
            }
        }
        .onAppear { launchAtLogin = model.launchAtLogin }
    }
}

private struct AccessRow: View {
    let access: Permissions.Access

    var body: some View {
        LabeledContent("Accessibility:") {
            VStack(alignment: .leading) {
                Label { Text(status) } icon: {
                    Image(systemName: access == .none ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(access == .none ? .orange : .green)
                }
                switch access {
                case .none: Button("Open System Settings") { Permissions.request() }
                case .someApps: Button("Open System Settings", action: Permissions.openSettings)
                case .allApps: EmptyView()
                }
                Hint(access == .someApps
                    ? "To use Quick Transform in another app, press a shortcut there and click Allow."
                    : "Reads and replaces selected text using ⌘C/⌘V.")
            }
        }
    }

    private var status: String {
        switch access {
        case .none: "Not granted"
        case .someApps: "Only the apps you chose"
        case .allApps: Permissions.canChooseApps ? "All apps" : "Granted"
        }
    }
}
