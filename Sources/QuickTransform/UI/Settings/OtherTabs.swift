import AppKit
import QuickTransformCore
import SwiftUI

struct ProvidersTab: View {
    @Environment(AppModel.self) private var model
    @State private var keyDraft = ""
    @State private var verifying = false
    @State private var keyInfo: OpenRouterKeyInfo?
    @State private var verifyError: String?

    var body: some View {
        Form {
            Section("OpenRouter") {
                if model.hasOpenRouterKey {
                    LabeledContent("API key", value: "Saved in the Keychain")
                    HStack {
                        Button("Verify key") { verify() }.disabled(verifying)
                        Button("Remove key", role: .destructive) {
                            model.saveOpenRouterKey("")
                            keyInfo = nil
                        }
                        if verifying { ProgressView().controlSize(.small) }
                    }
                } else {
                    SecureField("API key", text: $keyDraft, prompt: Text("sk-or-…"))
                    Button("Save to Keychain") {
                        model.saveOpenRouterKey(keyDraft)
                        keyDraft = ""
                        verify()
                    }
                    .disabled(keyDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if let info = keyInfo {
                    if let label = info.label { LabeledContent("Key", value: label) }
                    if let remaining = info.limit_remaining {
                        LabeledContent("Credit remaining", value: remaining.formatted(.currency(code: "USD")))
                    } else if let usage = info.usage {
                        LabeledContent("Usage", value: usage.formatted(.currency(code: "USD")))
                    }
                }
                if let verifyError { Label(verifyError, systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
                Text("Text sent to OpenRouter leaves this Mac. The key is read from the Keychain only when a request is made.")
                    .font(.caption).foregroundStyle(.secondary)
                LabeledContent("Model list") {
                    HStack {
                        if let c = model.catalog.catalog {
                            Text("\(c.textModels.count) text, \(c.imageModels.count) image models · \(c.fetchedAt.formatted(.relative(presentation: .named)))")
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Not loaded").foregroundStyle(.secondary)
                        }
                        Button("Refresh") { Task { await model.catalog.refreshIfStale(force: true) } }
                            .disabled(model.catalog.isLoading)
                    }
                }
            }
            Section("Apple Intelligence (on device)") {
                switch AppleFMProvider.availabilityReason() {
                case .ready:
                    Label("Available", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                case .unavailable(let reason):
                    Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Text("Runs on this Mac. The context window is small, so long selections need an OpenRouter model.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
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

struct BehaviorTab: View {
    @Environment(AppModel.self) private var model
    @State private var newBundleID = ""

    private var settings: Binding<AppSettings> {
        Binding(get: { model.store.fileSettings }, set: { s in model.store.update { $0.settings = s } })
    }

    var body: some View {
        Form {
            Section("Feedback") {
                Picker("Pill position", selection: settings.pillPosition) {
                    Text("Top center").tag(PillPosition.topCenter)
                    Text("Near the text").tag(PillPosition.nearCaret)
                    Text("Bottom center").tag(PillPosition.bottomCenter)
                }
            }
            Section("Reading and writing text") {
                Picker("Read the selection with", selection: settings.defaultReadMethod) {
                    Text("Accessibility, then ⌘C").tag(ReadMethod.auto)
                    Text("Always ⌘C").tag(ReadMethod.copy)
                }
                Picker("Replace the selection with", selection: settings.defaultWriteMethod) {
                    Text("Paste (⌘V, undoable)").tag(WriteMethod.paste)
                    Text("Accessibility write").tag(WriteMethod.axWrite)
                }
                Stepper(value: settings.copyTimeoutMs, in: 100...3000, step: 50) {
                    LabeledContent("Copy timeout", value: "\(model.store.fileSettings.copyTimeoutMs) ms")
                }
                Stepper(value: settings.pasteRestoreDelayMs, in: 100...3000, step: 50) {
                    LabeledContent("Restore clipboard after paste", value: "\(model.store.fileSettings.pasteRestoreDelayMs) ms")
                }
                Stepper(value: settings.modifierReleaseTimeoutMs, in: 100...3000, step: 50) {
                    LabeledContent("Wait for modifier keys", value: "\(model.store.fileSettings.modifierReleaseTimeoutMs) ms")
                }
            }
            Section("Results") {
                Toggle("Also save images to ~/Downloads/QuickTransform", isOn: settings.saveImagesToDownloads)
                Toggle("Keep full text in the run log (debug, this Mac only)", isOn: Binding(
                    get: { model.local.keepFullTextInLog }, set: { model.local.keepFullTextInLog = $0 }))
            }
            Section {
                ForEach(model.store.fileSettings.appOverrides.keys.sorted(), id: \.self) { bundleID in
                    OverrideRow(bundleID: bundleID, builtIn: model.store.fileSettings.isBuiltIn(bundleID), override: Binding(
                        get: { model.store.fileSettings.appOverrides[bundleID] ?? AppOverride() },
                        set: { o in model.store.update { $0.settings.appOverrides[bundleID] = o } }),
                        // For a built-in app, "remove" restores the built-in default.
                        remove: { model.store.update { $0.settings.appOverrides[bundleID] = AppSettings.builtInOverrides[bundleID] } })
                }
                HStack {
                    TextField("Bundle ID", text: $newBundleID, prompt: Text("com.example.App"))
                    Button("Add") { add(newBundleID) }.disabled(newBundleID.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Choose App…") { chooseApp() }
                }
            } header: {
                Text("Per-app overrides")
            } footer: {
                Text("Clipboard-only apps never get a paste: results go to the clipboard. Terminals are clipboard-only by default, because pasting can run commands.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func add(_ id: String) {
        let trimmed = id.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        model.store.update { $0.settings.appOverrides[trimmed] = $0.settings.appOverrides[trimmed] ?? AppOverride() }
        newBundleID = ""
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
        add(id)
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
                if builtIn { Text("Built-in").font(.caption2).foregroundStyle(.secondary) }
                Spacer()
                // Built-in entries can't be removed; a changed one can be restored.
                if !builtIn {
                    Button(role: .destructive, action: remove) {
                        Image(systemName: AppSettings.builtInOverrides[bundleID] == nil ? "trash" : "arrow.uturn.backward")
                    }
                    .buttonStyle(.borderless)
                    .help(AppSettings.builtInOverrides[bundleID] == nil ? "Remove" : "Restore the built-in default")
                    .accessibilityLabel(AppSettings.builtInOverrides[bundleID] == nil ? "Remove override for \(appName)" : "Restore default for \(appName)")
                }
            }
            HStack(spacing: 16) {
                Toggle("Clipboard only", isOn: $override.clipboardOnly)
                Toggle("Read with ⌘C", isOn: $override.preferCopy)
                Picker("Write", selection: $override.writeMethod) {
                    Text("Default").tag(WriteMethod?.none)
                    Text("Paste").tag(WriteMethod?.some(.paste))
                    Text("AX write").tag(WriteMethod?.some(.axWrite))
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

struct GeneralTab: View {
    @Environment(AppModel.self) private var model
    @State private var launchAtLogin = false

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        if on != model.launchAtLogin { model.launchAtLogin = on }
                    }
            }
            Section("Permissions") {
                PermissionRow(title: "Accessibility", granted: model.accessibilityGranted,
                              detail: "Reads and replaces the selection, and posts ⌘C/⌘V.") {
                    Permissions.requestAccessibility()
                    Permissions.openAccessibilitySettings()
                }
                PermissionRow(title: "Input Monitoring", granted: Permissions.canListenToEvents,
                              detail: "May be needed for the chooser's keyboard handling.") {
                    Permissions.requestListenAccess()
                    Permissions.openInputMonitoringSettings()
                }
            }
            Section("Configuration") {
                LabeledContent("config.json") {
                    Text(model.store.file.url.path(percentEncoded: false))
                        .font(.caption).textSelection(.enabled).lineLimit(2)
                }
                Text("To share it, for example in dotfiles, move it to ~/.config/quick-transform/config.json (a symlink works) and relaunch. API keys and this Mac's state are never stored in it.")
                    .font(.caption).foregroundStyle(.secondary)
                if let err = model.store.loadError {
                    Label(err, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                }
                HStack {
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.store.file.url]) }
                    Button("Open in Editor") { NSWorkspace.shared.open(model.store.file.url) }
                    Button("Reload") { model.store.reloadFromDisk() }
                }
            }
            Section {
                Button("Show Welcome Window…") { model.windows.showOnboarding() }
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin = model.launchAtLogin }
    }
}

private struct PermissionRow: View {
    let title: String
    let granted: Bool
    let detail: String
    let action: () -> Void

    var body: some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .foregroundStyle(granted ? .green : .orange)
            VStack(alignment: .leading) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted { Button("Open System Settings", action: action) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(granted ? "Granted" : "Not granted")
    }
}
