import QuickTransformCore
import SwiftUI

enum OnboardingPage: Int, CaseIterable {
    case welcome, accessibility, key, tryIt

    var title: String {
        switch self {
        case .welcome: "Welcome to Quick Transform"
        case .accessibility: "Allow Accessibility"
        case .key: "Add an API Key"
        case .tryIt: "Try it"
        }
    }

    /// Nil for the first page, which shows the app's icon.
    var symbol: String? {
        switch self {
        case .welcome: nil
        case .accessibility: "accessibility"
        case .key: "key"
        case .tryIt: "character.cursor.ibeam"
        }
    }

    var next: OnboardingPage? { OnboardingPage(rawValue: rawValue + 1) }
    var previous: OnboardingPage? { OnboardingPage(rawValue: rawValue - 1) }
}

/// The page on screen, kept outside the view so the menu can open the wizard at one.
@MainActor
@Observable
final class OnboardingState {
    var page: OnboardingPage

    init(page: OnboardingPage = .welcome) { self.page = page }
}

/// The first-run wizard: permissions, an optional key, a first try.
/// Every page can be skipped.
struct OnboardingView: View {
    static let size = CGSize(width: 560, height: 500)

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var state: OnboardingState
    let close: () -> Void
    @State private var key = ""
    @State private var keyError: String?
    /// OpenRouter or OpenAI.
    @State private var provider = ProviderID.openRouter
    @State private var address = ""
    @State private var saving = false

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 18) {
                Group {
                    if let symbol = state.page.symbol {
                        Image(systemName: symbol)
                            .font(.system(size: iconSize, weight: .light))
                            .foregroundStyle(.tint)
                    } else {
                        appIcon
                    }
                }
                .accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text(state.page.title)
                        .font(.system(size: state.page == .welcome ? 28 : 24, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    explanation
                        .font(.system(size: 14))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                controls
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, state.page == .tryIt ? 36 : 56)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(state.page)
            .transition(.opacity)

            footer
        }
        .padding(.top, 28) // the title bar, which the content runs under
        .frame(width: Self.size.width, height: Self.size.height)
    }

    /// macOS gives an app only the light version of its icon, so the dark one is a
    /// file made by scripts/bundle.sh. It has no margin, unlike the app's icon.
    @ViewBuilder private var appIcon: some View {
        if colorScheme == .dark, let dark = NSImage(named: "AppIconDark") {
            Image(nsImage: dark).resizable().frame(width: 104, height: 104).padding((iconSize - 104) / 2)
        } else {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: iconSize, height: iconSize)
        }
    }

    private var iconSize: CGFloat {
        switch state.page {
        case .welcome: 128
        case .accessibility, .key: 52
        case .tryIt: 36
        }
    }

    // MARK: Pages

    @ViewBuilder private var explanation: some View {
        switch state.page {
        case .welcome:
            Text("Select text in any app, press a shortcut, and transform it on the fly.")
        case .accessibility:
            Text("Quick Transform uses macOS Accessibility to read selected text and paste the results. Nothing is monitored outside a run.")
        case .key:
            Text("Optional. Starter commands run on-device with Apple Intelligence. Add a key to use models from OpenRouter or OpenAI.")
        case .tryIt:
            tryItExplanation
        }
    }

    @ViewBuilder private var controls: some View {
        switch state.page {
        case .welcome: EmptyView()
        case .accessibility: accessibilityControls
        case .key: keyControls
        case .tryIt: OnboardingTryIt()
        }
    }

    @ViewBuilder private var accessibilityControls: some View {
        switch model.access {
        case .allApps:
            doneLabel(Permissions.canChooseApps ? "All apps allowed" : "Access granted")
        case .someApps:
            VStack(spacing: 10) {
                doneLabel("The apps you chose are allowed")
                Button("Add More Apps", action: Permissions.openSettings)
            }
        case .none:
            VStack(spacing: 14) {
                if Permissions.canChooseApps { chooseAppsSteps }
                HStack(spacing: 10) {
                    Button("Open System Settings") { Permissions.request() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                    ProgressView().controlSize(.small)
                    Text("Waiting for access…").foregroundStyle(.secondary)
                }
            }
        }
    }

    /// macOS 27.3 shows no dialog of its own, only the settings.
    private var chooseAppsSteps: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("1. Click **+** and pick Quick Transform.")
            Text("2. Click **Choose Apps**, and add the apps where you write.")
            Text("**Override System Protections** also works. It allows every app, after a longer warning.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 3)
        }
        .frame(width: 360, alignment: .leading)
    }

    @ViewBuilder private var keyControls: some View {
        VStack(spacing: 12) {
            Picker("Provider", selection: $provider) {
                Text("OpenRouter").tag(ProviderID.openRouter)
                Text("OpenAI").tag(ProviderID.openAI)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .onChange(of: provider) {
                key = "" // never saved for the other provider
                keyError = nil
            }
            if provider == .openAI {
                LabeledContent("Base URL") {
                    TextField("Base URL", text: $address, prompt: Text(OpenAIServer.openAI.url.absoluteString))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                        .onChange(of: address) { keyError = nil }
                }
                .frame(width: 320)
                .onAppear { address = model.openAIServer.url.absoluteString }
            }
            if hasKey {
                doneLabel("Key saved")
            } else {
                SecureField("\(provider.label) key", text: $key, prompt: Text(keyPrompt))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.leading)
                    .frame(width: 320)
                    .onChange(of: key) { keyError = nil }
            }
            if keyError != nil || !hasKey {
                Text(keyError ?? "Stored in Keychain. You can also add one later in Settings.")
                    .font(.callout)
                    .foregroundStyle(keyError == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(saving)
    }

    private var hasNewAddress: Bool { provider == .openAI && address != model.openAIServer.url.absoluteString }

    private var keyPrompt: String {
        guard provider == .openAI else { return "sk-or-…" }
        return (try? OpenAIServer(address))?.isOpenAI == false ? "Optional" : "sk-…"
    }

    /// For the address in the field.
    private var hasKey: Bool { provider == .openAI ? model.hasOpenAIKey && !hasNewAddress : model.hasOpenRouterKey }

    @ViewBuilder private var tryItExplanation: some View {
        if let combo = model.store.commands.filter(\.enabled).compactMap(\.shortcut).first {
            let commands = model.store.config.groups[combo] ?? []
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Text("With this text selected, press")
                    KeycapsView(combo: combo)
                    if combo.modifiers == .hyper { Text("(✦ is ⌃⌥⇧⌘)").foregroundStyle(.secondary) }
                }
                if commands.count > 1 {
                    Text("Press a number or use ↑, ↓, and Return to select a command.")
                } else if let command = commands.first {
                    Text("It runs “\(command.name)”.")
                }
            }
        } else {
            Text("Assign a shortcut in Edit Commands, then select text and press it.")
        }
    }

    private func doneLabel(_ text: String) -> some View {
        Label {
            Text(text).fontWeight(.medium)
        } icon: {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        }
        .font(.system(size: 14))
    }

    // MARK: Footer

    private var footer: some View {
        ZStack {
            HStack(spacing: 7) {
                ForEach(OnboardingPage.allCases, id: \.self) { page in
                    Circle()
                        .fill(page == state.page ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                        .frame(width: 7, height: 7)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Page \(state.page.rawValue + 1) of \(OnboardingPage.allCases.count)")

            HStack(spacing: 8) {
                if state.page.next == nil {
                    Button("Open Settings") { model.windows.showSettings(.providers) }
                } else {
                    Button("Skip Setup", action: finish)
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let previous = state.page.previous {
                    Button("Back") { go(to: previous) }
                }
                forwardButton
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 18)
    }

    @ViewBuilder private var forwardButton: some View {
        switch state.page {
        case .welcome:
            primary("Get Started", action: advance)
        case .accessibility:
            if model.accessibilityGranted { primary("Continue", action: advance) }
            else { Button("Not Now", action: advance) }
        case .key:
            if hasNewAddress || !trimmedKey.isEmpty { primary("Save and Continue", action: saveKey).disabled(saving) }
            else if !model.missingKeys.contains(provider) { primary("Continue", action: advance) }
            else { Button("Not Now", action: advance) }
        case .tryIt:
            primary("Done", action: finish)
        }
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
    }

    // MARK: Actions

    private var trimmedKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func saveKey() {
        guard provider == .openAI else {
            model.saveOpenRouterKey(trimmedKey)
            return finishSaving(saved: model.hasOpenRouterKey)
        }
        let server: OpenAIServer
        do { server = try OpenAIServer(address) } catch {
            keyError = error.localizedDescription
            return
        }
        saving = true
        Task {
            // If it can't be checked it is saved as typed. The first run says what is wrong.
            _ = await model.setOpenAIServer(server)
            saving = false
            address = model.openAIServer.url.absoluteString
            if !trimmedKey.isEmpty { model.saveOpenAIKey(trimmedKey) }
            finishSaving(saved: trimmedKey.isEmpty || model.hasOpenAIKey)
        }
    }

    private func finishSaving(saved: Bool) {
        guard saved else {
            keyError = "Couldn’t save the key to Keychain."
            return
        }
        key = ""
        if state.page == .key { advance() }
    }

    private func advance() {
        if let next = state.page.next { go(to: next) }
    }

    private func go(to page: OnboardingPage) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { state.page = page }
    }

    /// Skipping counts as done: the wizard doesn't come back at the next launch.
    private func finish() {
        UserDefaults.standard.set(true, forKey: "onboardingDone")
        close()
    }
}
