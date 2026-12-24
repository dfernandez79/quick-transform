import AppKit
import Observation
import QuickTransformCore
import ServiceManagement
import SwiftUI

/// The OpenRouter model list, cached for a day on disk (design §9.2).
@MainActor
@Observable
final class ModelCatalog {
    private(set) var catalog: CachedCatalog?
    private(set) var isLoading = false
    private(set) var lastError: String?

    @ObservationIgnored private let url = ConfigFile.stateDirectory.appendingPathComponent("models-cache.json")

    init() {
        if let data = try? Data(contentsOf: url) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            catalog = try? decoder.decode(CachedCatalog.self, from: data)
        }
    }

    func models(for kind: ResultKind) -> [OpenRouterModel] {
        guard let catalog else { return [] }
        return OpenRouterCatalog.filter(kind == .image ? catalog.imageModels : catalog.textModels, for: kind)
    }

    /// Lookup table for the provider, safe to call from any thread.
    func reasoningLookup() -> @Sendable (String) -> Bool? {
        let table = Dictionary((catalog?.textModels ?? []).map { ($0.id, $0.supportsReasoning) }, uniquingKeysWith: { a, _ in a })
        return { table[$0] }
    }

    func refreshIfStale(force: Bool = false) async {
        if !force, let catalog, catalog.isFresh() { return }
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let fresh = try await OpenRouterProvider.fetchCatalog(apiKey: Keychain.read())
            catalog = fresh
            lastError = nil
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? encoder.encode(fresh).write(to: url, options: .atomic)
        } catch {
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

@MainActor
@Observable
final class AppModel {
    let local: LocalState
    let store: ConfigStore
    let runLog: RunLog
    let coordinator: RunCoordinator
    let catalog = ModelCatalog()
    let windows = WindowManager()

    var accessibilityGranted = Permissions.accessibilityGranted
    var hasOpenRouterKey = Keychain.hasOpenRouterKey
    var hotkeyConflicts: [KeyCombo] = []
    /// Set while the shortcut recorder is focused, so recording doesn't fire commands.
    var recordingShortcut = false {
        didSet { registerHotkeys() }
    }

    @ObservationIgnored private var permissionPoll: Task<Void, Never>?

    init() {
        local = LocalState()
        store = ConfigStore(local: local)
        runLog = RunLog()
        coordinator = RunCoordinator(store: store, runLog: runLog)
        runLog.keepFullText = { [unowned local] in local.keepFullTextInLog }
        coordinator.catalogSupportsReasoning = catalog.reasoningLookup()
        coordinator.onOpenLog = { [weak self] id in self?.openLog(selecting: id) }
        windows.model = self

        store.onChange = { [weak self] _ in self?.registerHotkeys() }
        store.onExternalError = { [weak self] message in
            self?.coordinator.pill.showNotice("config.json: \(message)")
        }
        HotkeyService.shared.onHotkey = { [weak self] combo in self?.coordinator.handleHotkey(combo) }
    }

    func start() {
        applyLaunchArguments(ProcessInfo.processInfo.arguments)
        store.startWatching()
        registerHotkeys()
        startPermissionPolling()
        if !UserDefaults.standard.bool(forKey: "onboardingDone") {
            windows.showOnboarding()
        }
        Task {
            if hasOpenRouterKey {
                await catalog.refreshIfStale()
                coordinator.catalogSupportsReasoning = catalog.reasoningLookup()
            }
        }
    }

    /// `--fake-provider` or `--fake-provider=<ms>`: use the uppercase fake
    /// provider, for the test harness (Tools/QTHarness) and demos.
    /// `--show=commands` and `--show=edit` open those windows at launch.
    private func applyLaunchArguments(_ args: [String]) {
        if args.contains("--show=commands") { windows.showCommands() }
        if args.contains("--show=edit") { windows.showEditCommands() }
        for arg in args where arg.hasPrefix("--fake-provider") {
            coordinator.debugFakeProvider = true
            if let eq = arg.firstIndex(of: "="), let ms = Int(arg[arg.index(after: eq)...]) {
                coordinator.debugFakeDelay = .milliseconds(ms)
            }
        }
    }

    func registerHotkeys() {
        if local.shortcutsPaused || recordingShortcut {
            HotkeyService.shared.unregisterAll()
            hotkeyConflicts = []
            return
        }
        HotkeyService.shared.register(Set(store.config.groups.keys))
        hotkeyConflicts = HotkeyService.shared.failed
    }

    func setPaused(_ paused: Bool) {
        local.shortcutsPaused = paused
        registerHotkeys()
    }

    func saveOpenRouterKey(_ key: String) {
        Keychain.save(key.trimmingCharacters(in: .whitespacesAndNewlines))
        hasOpenRouterKey = Keychain.hasOpenRouterKey
        if hasOpenRouterKey {
            Task {
                await catalog.refreshIfStale(force: true)
                coordinator.catalogSupportsReasoning = catalog.reasoningLookup()
            }
        }
    }

    func openLog(selecting id: UUID?) {
        windows.showLog(selecting: id)
    }

    private func startPermissionPolling() {
        permissionPoll?.cancel()
        permissionPoll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                let granted = Permissions.accessibilityGranted
                if granted != self.accessibilityGranted { self.accessibilityGranted = granted }
            }
        }
    }

    // MARK: Launch at login

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                coordinator.pill.showNotice("Launch at login: \(error.localizedDescription)")
            }
        }
    }
}

/// Settings, Log and Onboarding are AppKit windows hosting SwiftUI, so the
/// pill and menu can open them directly from an agent (LSUIElement) app.
@MainActor
final class WindowManager {
    weak var model: AppModel?
    private var commandsPanel: CommandsPanelController?
    private var editCommandsWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var logWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var onboardingState = OnboardingState()
    let logSelection = LogSelection()

    /// The floating list. Doesn't activate the app, so the selection survives.
    func showCommands() {
        guard let model else { return }
        let panel = commandsPanel ?? CommandsPanelController(model: model)
        commandsPanel = panel
        panel.show()
    }

    func showEditCommands() {
        guard let model else { return }
        if editCommandsWindow == nil {
            editCommandsWindow = makeWindow(title: "Edit Commands", size: NSSize(width: 880, height: 620),
                                            view: EditCommandsView().environment(model), hasToolbar: true)
            // Its title is the command's name. VoiceOver and Mission Control still use this one.
            editCommandsWindow?.titleVisibility = .hidden
            editCommandsWindow?.titlebarAppearsTransparent = true
            editCommandsWindow?.titlebarSeparatorStyle = .none
        }
        present(editCommandsWindow)
    }

    func showSettings(_ page: SettingsPage? = nil) {
        guard let model else { return }
        let window = settingsWindow ?? SettingsTabController.makeWindow(model: model)
        settingsWindow = window
        if let page { (window.contentViewController as? SettingsTabController)?.show(page) }
        present(window)
    }

    func showLog(selecting id: UUID?) {
        guard let model else { return }
        if let id { logSelection.selected = id }
        if logWindow == nil {
            logWindow = makeWindow(title: "Run Log", size: NSSize(width: 820, height: 520),
                                   view: LogView(selection: logSelection).environment(model))
        }
        present(logWindow)
    }

    /// Starts at the first page, or at `page`. Without one, an open wizard stays where it is.
    func showOnboarding(at page: OnboardingPage? = nil) {
        guard let model else { return }
        if let window = onboardingWindow, window.isVisible || window.isMiniaturized {
            if let page { onboardingState.page = page }
        } else {
            onboardingState = OnboardingState(page: page ?? .welcome)
            let window = makeWindow(title: "Welcome to Quick Transform", size: OnboardingView.size,
                                    view: OnboardingView(state: onboardingState, close: { [weak self] in self?.onboardingWindow?.close() })
                                        .environment(model), underTitleBar: true)
            window.styleMask.remove(.resizable)
            window.isMovableByWindowBackground = true
            onboardingWindow = window
        }
        present(onboardingWindow)
    }

    private func makeWindow(title: String, size: NSSize, view: some View, hasToolbar: Bool = false,
                            underTitleBar: Bool = false) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = title
        let host = NSHostingController(rootView: view)
        if hasToolbar {
            // The sidebar runs up to the title bar, and SwiftUI's toolbar becomes the window's.
            window.styleMask.insert(.fullSizeContentView)
            window.toolbarStyle = .unified
            host.sceneBridgingOptions = [.toolbars]
        }
        if underTitleBar {
            window.styleMask.insert(.fullSizeContentView)
            window.titleVisibility = .hidden // VoiceOver and Mission Control still use the title
            window.titlebarAppearsTransparent = true
            host.safeAreaRegions = [] // or the title bar's height is added to the view's
        }
        window.contentViewController = host
        window.setContentSize(size)
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }

    /// Always ends up in front. macOS may refuse to activate a menu bar app, and
    /// then makeKeyAndOrderFront leaves the window behind the active app's.
    private func present(_ window: NSWindow?) {
        guard let window else { return }
        // Come to the user's Space instead of staying on the one it was opened in.
        window.collectionBehavior.insert(.moveToActiveSpace)
        if window.isMiniaturized { window.deminiaturize(nil) }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }
}

@MainActor
@Observable
final class LogSelection {
    var selected: UUID?
}
