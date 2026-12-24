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
                        Text("Saved in the Keychain")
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
                    Hint("Text sent to OpenRouter leaves this Mac. The key is read from the Keychain only when a request is made.")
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
            LabeledContent("Model list:") {
                VStack(alignment: .leading) {
                    if let c = model.catalog.catalog {
                        Text("\(c.textModels.count) text and \(c.imageModels.count) image models, updated \(c.fetchedAt.formatted(.relative(presentation: .named)))")
                    } else {
                        Text("Not loaded")
                    }
                    Button("Refresh") { Task { await model.catalog.refreshIfStale(force: true) } }
                        .disabled(model.catalog.isLoading)
                }
            }
            GroupDivider()
            LabeledContent("Apple Intelligence:") {
                VStack(alignment: .leading) {
                    switch AppleFMProvider.availabilityReason() {
                    case .ready:
                        Label { Text("Available") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                    case .unavailable(let reason):
                        Label { Text(reason) } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    }
                    Hint("Runs on this Mac. The context window is small, so long selections need an OpenRouter model.")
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

struct BehaviorPage: View {
    @Environment(AppModel.self) private var model

    private var settings: Binding<AppSettings> {
        Binding(get: { model.store.fileSettings }, set: { s in model.store.update { $0.settings = s } })
    }

    var body: some View {
        Form {
            Picker("Show feedback:", selection: settings.pillPosition) {
                Text("Top center").tag(PillPosition.topCenter)
                Text("Near the text").tag(PillPosition.nearCaret)
                Text("Bottom center").tag(PillPosition.bottomCenter)
            }
            .fixedSize()
            GroupDivider()
            Picker("Read the selection with:", selection: settings.defaultReadMethod) {
                Text("Accessibility, then ⌘C").tag(ReadMethod.auto)
                Text("Always ⌘C").tag(ReadMethod.copy)
            }
            .fixedSize()
            Picker("Replace the selection with:", selection: settings.defaultWriteMethod) {
                Text("Paste (⌘V, undoable)").tag(WriteMethod.paste)
                Text("Accessibility write").tag(WriteMethod.axWrite)
            }
            .fixedSize()
            GroupDivider()
            milliseconds("Copy timeout:", settings.copyTimeoutMs)
            milliseconds("Restore clipboard after paste:", settings.pasteRestoreDelayMs)
            milliseconds("Wait for modifier keys:", settings.modifierReleaseTimeoutMs)
            GroupDivider()
            LabeledContent("Results:") {
                VStack(alignment: .leading) {
                    Toggle("Also save images to ~/Downloads/QuickTransform", isOn: settings.saveImagesToDownloads)
                    Toggle("Keep full text in the run log", isOn: Binding(
                        get: { model.local.keepFullTextInLog }, set: { model.local.keepFullTextInLog = $0 }))
                    Hint("For debugging. This one applies only to this Mac.")
                        .padding(.leading, 20)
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
    @State private var newBundleID = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Change how Quick Transform reads and writes text in specific apps.")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.store.fileSettings.appOverrides.keys.sorted(), id: \.self) { bundleID in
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
            HStack {
                Button("Choose App…") { chooseApp() }
                Spacer()
                TextField("Bundle ID", text: $newBundleID, prompt: Text("com.example.App")).labelsHidden().frame(width: 200)
                    .onSubmit { add(newBundleID) }
                Button("Add") { add(newBundleID) }.disabled(newBundleID.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Hint("Clipboard-only apps never get a paste: results go to the clipboard. Terminals are clipboard-only by default, because pasting can run commands.")
        }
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
            PermissionRow(title: "Accessibility", granted: model.accessibilityGranted,
                          detail: "Reads and replaces the selection, and posts ⌘C/⌘V.") {
                Permissions.requestAccessibility()
                Permissions.openAccessibilitySettings()
            }
            .padding(.bottom, 8)
            PermissionRow(title: "Input Monitoring", granted: Permissions.canListenToEvents,
                          detail: "May be needed for the chooser's keyboard handling.") {
                Permissions.requestListenAccess()
                Permissions.openInputMonitoringSettings()
            }
            GroupDivider()
            LabeledContent("Configuration file:") {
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
                    Hint("To share it, for example in dotfiles, move it to ~/.config/quick-transform/config.json (a symlink works) and relaunch. API keys and this Mac's state are never stored in it.")
                }
            }
            GroupDivider()
            LabeledContent("Welcome window:") {
                Button("Show…") { model.windows.showOnboarding() }
            }
        }
        .onAppear { launchAtLogin = model.launchAtLogin }
    }
}

private struct PermissionRow: View {
    let title: String
    let granted: Bool
    let detail: String
    let action: () -> Void

    var body: some View {
        LabeledContent("\(title):") {
            VStack(alignment: .leading) {
                Label { Text(granted ? "Granted" : "Not granted") } icon: {
                    Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(granted ? .green : .orange)
                }
                if !granted { Button("Open System Settings", action: action) }
                Hint(detail)
            }
        }
    }
}
