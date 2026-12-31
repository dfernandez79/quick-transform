import AppKit
import Observation
import QuickTransformCore
import ServiceManagement
import SwiftUI

/// A provider's model list, cached for a day on disk (design §9.2). It is in
/// memory only while a window that shows it is open.
@MainActor
@Observable
final class ModelCatalog {
    private(set) var catalog: CachedCatalog?
    private(set) var isLoading = false
    private(set) var lastError: String?

    /// Between `load()` and `unload()`.
    @ObservationIgnored private var inUse = false

    /// Goes up when the list becomes another server's, to drop the one still loading.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let url: URL
    @ObservationIgnored private let fetch: @MainActor () async throws -> CachedCatalog

    init(url: URL, fetch: @escaping @MainActor () async throws -> CachedCatalog) {
        self.url = url
        self.fetch = fetch
    }

    nonisolated static var openRouterURL: URL { ConfigFile.stateDirectory.appendingPathComponent("models-cache.json") }
    nonisolated static var openAIURL: URL { ConfigFile.stateDirectory.appendingPathComponent("models-cache-openai.json") }

    nonisolated private static func read(_ url: URL) -> CachedCatalog? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CachedCatalog.self, from: data)
    }

    /// Views that show the list call this when they appear.
    func load() {
        inUse = true
        if catalog == nil { catalog = Self.read(url) }
    }

    func unload() {
        inUse = false
        catalog = nil
    }

    /// Forgets the list.
    func clear() {
        generation += 1
        isLoading = false
        catalog = nil
        lastError = nil
        try? FileManager.default.removeItem(at: url)
    }

    func models(for kind: ResultKind) -> [OpenRouterModel] {
        guard let catalog else { return [] }
        return OpenRouterCatalog.filter(kind == .image ? catalog.imageModels : catalog.textModels, for: kind)
    }

    /// Whether an OpenRouter model supports reasoning, or nil when unknown. Reads the file,
    /// which takes no time next to the request that follows.
    nonisolated static func supportsReasoning(_ id: String) -> Bool? {
        read(openRouterURL)?.textModels.first { $0.id == id }?.supportsReasoning
    }

    /// The file is written when the list is fetched, so its date is the list's.
    private var isFresh: Bool {
        if inUse { return catalog?.isFresh() ?? false }
        let modified = try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        return modified.map { Date().timeIntervalSince($0) < 86_400 } ?? false
    }

    func refreshIfStale(force: Bool = false) async {
        if !force, isFresh { return }
        guard !isLoading else { return }
        isLoading = true
        let started = generation
        defer { if started == generation { isLoading = false } }
        do {
            let fresh = try await fetch()
            guard started == generation else { return }
            if inUse { catalog = fresh }
            lastError = nil
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? encoder.encode(fresh).write(to: url, options: .atomic)
        } catch {
            guard started == generation else { return }
            lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

extension OpenAIProvider {
    /// With the key saved for that server.
    init(saved server: OpenAIServer) {
        self.init(server: server) { Keychain.read(account: server.keychainAccount) }
    }
}

@MainActor
@Observable
final class AppModel {
    let local: LocalState
    let store: ConfigStore
    let runLog: RunLog
    let coordinator: RunCoordinator
    private let openRouterCatalog: ModelCatalog
    private let openAICatalog: ModelCatalog
    let windows = WindowManager()

    private(set) var access = Permissions.access
    /// To at least one app.
    var accessibilityGranted: Bool { access != .none }
    var hasOpenRouterKey = Keychain.hasOpenRouterKey
    /// For the current base URL.
    private(set) var hasOpenAIKey: Bool
    var openAIServer: OpenAIServer { local.openAIServer }
    /// Only OpenAI itself needs a key.
    var missingKeys: Set<ProviderID> {
        var missing: Set<ProviderID> = hasOpenRouterKey ? [] : [.openRouter]
        if openAIServer.isOpenAI, !hasOpenAIKey { missing.insert(.openAI) }
        return missing
    }
    var hotkeyConflicts: [KeyCombo] = []
    /// Set while the shortcut recorder is focused, so recording doesn't fire commands.
    var recordingShortcut = false {
        didSet { registerHotkeys() }
    }

    @ObservationIgnored private var permissionPoll: Task<Void, Never>?

    init() {
        let local = LocalState()
        self.local = local
        openRouterCatalog = ModelCatalog(url: ModelCatalog.openRouterURL) { try await OpenRouterProvider.fetchCatalog(apiKey: Keychain.read()) }
        openAICatalog = ModelCatalog(url: ModelCatalog.openAIURL) { try await OpenAIProvider(saved: local.openAIServer).models() }
        hasOpenAIKey = Keychain.read(account: local.openAIServer.keychainAccount) != nil
        store = ConfigStore(local: local)
        runLog = RunLog()
        coordinator = RunCoordinator(store: store, runLog: runLog)
        runLog.keepFullText = { [unowned local] in local.keepFullTextInLog }
        coordinator.onOpenLog = { [weak self] id in self?.openLog(selecting: id) }
        coordinator.onReview = { [weak self] id in self?.windows.showReview(id) }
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
            if hasOpenRouterKey { await openRouterCatalog.refreshIfStale() }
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
            Task { await openRouterCatalog.refreshIfStale(force: true) }
        }
    }

    func catalog(of provider: ProviderID) -> ModelCatalog { provider == .openAI ? openAICatalog : openRouterCatalog }

    func unloadCatalogs() {
        openRouterCatalog.unload()
        openAICatalog.unload()
    }

    /// Keeps the other servers' keys. Returns what to tell the user when it couldn't
    /// check whether `/v1` is missing.
    func setOpenAIServer(_ typed: OpenAIServer) async -> String? {
        let (server, problem) = await OpenAIProvider.findVersion(of: typed) { Keychain.read(account: $0.keychainAccount) }
        if server != local.openAIServer {
            local.openAIServer = server
            hasOpenAIKey = Keychain.read(account: server.keychainAccount) != nil
            openAICatalog.clear()
        }
        return problem?.localizedDescription
    }

    /// For the current base URL. An empty key removes it.
    func saveOpenAIKey(_ key: String) {
        let account = local.openAIServer.keychainAccount
        Keychain.save(key.trimmingCharacters(in: .whitespacesAndNewlines), account: account)
        hasOpenAIKey = Keychain.read(account: account) != nil
        openAICatalog.clear() // another key can have other models
    }

    func openLog(selecting id: UUID?) {
        windows.showLog(selecting: id)
    }

    func refreshPermissions() {
        let now = Permissions.access
        if now != access { access = now }
    }

    /// Often while the user is granting access, and rarely after that, to not wake
    /// the CPU. The menu and the windows also check when they open.
    private func startPermissionPolling() {
        permissionPoll?.cancel()
        permissionPoll = Task { [weak self] in
            while !Task.isCancelled {
                let granted = self?.accessibilityGranted ?? false
                try? await Task.sleep(for: .seconds(granted ? 30 : 1), tolerance: .seconds(granted ? 15 : 0.2))
                guard let self else { return }
                self.refreshPermissions()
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
///
/// A closed window is released: its views take 10 to 20 MB, and the app can stay
/// in the menu bar for weeks. Its frame is kept, so it opens where it was.
@MainActor
final class WindowManager: NSObject, NSWindowDelegate {
    weak var model: AppModel?
    private var commandsPanel: CommandsPanelController?
    private var editCommandsWindow: NSWindow?
    private var scriptReference: ScriptReferencePanel?
    private var settingsWindow: NSWindow?
    private var logWindow: NSWindow?
    private var reviewWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private var onboardingState = OnboardingState()
    let logSelection = LogSelection()
    let scriptReferenceState = ScriptReferenceState()
    /// Where closed windows were.
    private var frames: [Kind: NSRect] = [:]
    private var settingsPage = SettingsPage.general

    private enum Kind { case editCommands, scriptReference, settings, log }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        switch window {
        case commandsPanel?.panel:
            commandsPanel = nil
        case editCommandsWindow:
            frames[.editCommands] = window.frame
            editCommandsWindow = nil
            model?.recordingShortcut = false // or the shortcuts would stay off
            scriptReference?.close()
        case scriptReference:
            frames[.scriptReference] = window.frame
            scriptReference = nil
        case settingsWindow:
            frames[.settings] = window.frame
            if let tabs = window.contentViewController as? SettingsTabController,
               let page = SettingsPage(rawValue: tabs.selectedTabViewItemIndex) { settingsPage = page }
            settingsWindow = nil
        case logWindow:
            frames[.log] = window.frame
            logWindow = nil
        case onboardingWindow:
            onboardingWindow = nil
        case aboutWindow:
            aboutWindow = nil
        case reviewWindow:
            reviewWindow = nil
        default:
            return
        }
        if editCommandsWindow == nil { model?.unloadCatalogs() }
        if [editCommandsWindow, settingsWindow, logWindow, onboardingWindow, reviewWindow, aboutWindow].allSatisfy({ $0 == nil }) {
            NSApp.setActivationPolicy(.accessory)
        }
        Task {
            // After AppKit is done with the window: give the freed pages back.
            try? await Task.sleep(for: .seconds(1))
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    /// The floating list. Doesn't activate the app, so the selection survives.
    func showCommands() {
        guard let model else { return }
        let panel = commandsPanel ?? CommandsPanelController(model: model)
        commandsPanel = panel
        panel.panel.delegate = self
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
            restoreFrame(.editCommands, of: editCommandsWindow)
        }
        present(editCommandsWindow)
    }

    /// The tool window of the script editor. It closes with Edit Commands.
    func toggleScriptReference() {
        if let scriptReference { return scriptReference.close() }
        guard let editCommandsWindow else { return }
        let panel = ScriptReferencePanel(state: scriptReferenceState)
        panel.delegate = self
        panel.place(beside: editCommandsWindow)
        restoreFrame(.scriptReference, of: panel)
        scriptReference = panel
        panel.orderFront(nil)
    }

    func showSettings(_ page: SettingsPage? = nil) {
        guard let model else { return }
        let isNew = settingsWindow == nil
        let window = settingsWindow ?? SettingsTabController.makeWindow(model: model)
        settingsWindow = window
        window.delegate = self
        if let page = page ?? (isNew ? settingsPage : nil) {
            (window.contentViewController as? SettingsTabController)?.show(page)
        }
        // The height depends on the page, so only the position is restored.
        if isNew, let old = frames[.settings] { window.setFrameTopLeftPoint(NSPoint(x: old.minX, y: old.maxY)) }
        present(window)
    }

    func showLog(selecting id: UUID?) {
        guard let model else { return }
        if let id { logSelection.selected = id }
        if logWindow == nil {
            logWindow = makeWindow(title: "Run Log", size: NSSize(width: 820, height: 520),
                                   view: LogView(selection: logSelection).environment(model))
            restoreFrame(.log, of: logWindow)
        }
        present(logWindow)
    }

    /// Asks to approve a script. Each time a new window, with the script as it is now.
    func showReview(_ commandID: UUID) {
        guard let model, let command = model.store.commands.first(where: { $0.id == commandID }),
              let script = command.action.script, !model.store.isApproved(command) else { return }
        reviewWindow?.close()
        let window = makeWindow(title: "Review Script", size: NSSize(width: 600, height: 560), view: ScriptReviewView(
            name: command.displayName, script: script, new: model.local.approvals.newPermissions(script, for: commandID),
            emptySelection: command.emptySelection, emptySelectionIsNew: model.local.approvals.hasNewEmptySelection(command),
            allow: { model.local.approvals.approve(command) },
            close: { [weak self] in self?.reviewWindow?.close() }))
        reviewWindow = window
        present(window)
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

    func showAbout() {
        if aboutWindow == nil {
            let window = makeWindow(title: "About Quick Transform", size: AboutView.size, view: AboutView(), underTitleBar: true)
            window.styleMask.subtract([.resizable, .miniaturizable])
            window.isMovableByWindowBackground = true
            aboutWindow = window
        }
        present(aboutWindow)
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
        window.isReleasedWhenClosed = false // ARC does it
        window.delegate = self
        window.center()
        return window
    }

    private func restoreFrame(_ kind: Kind, of window: NSWindow?) {
        if let frame = frames[kind] { window?.setFrame(frame, display: false) }
    }

    /// Always ends up in front. macOS may refuse to activate a menu bar app, and
    /// then makeKeyAndOrderFront leaves the window behind the active app's.
    private func present(_ window: NSWindow?) {
        guard let window else { return }
        model?.refreshPermissions()
        // Come to the user's Space instead of staying on the one it was opened in.
        window.collectionBehavior.insert(.moveToActiveSpace)
        if window.isMiniaturized { window.deminiaturize(nil) }
        // In the Dock and ⌘-Tab while it has a window. The floating list doesn't count.
        NSApp.setActivationPolicy(.regular)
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
