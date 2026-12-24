import AppKit
import Observation
import QuickTransformCore

/// Orchestrates one run: hotkey → capture → (chooser) → provider → output,
/// driven by the Core `RunMachine` and `ChooserMachine` (design §4.2, §6.2).
@MainActor
@Observable
final class RunCoordinator {
    private(set) var isRunning = false
    private(set) var hasLastResult = false

    /// Debug options (plan Phases 1–2): fake provider with a 2 s delay, forced errors.
    var debugFakeProvider = false
    var debugForceError = false
    /// How long the fake provider waits. `--fake-provider=<ms>` sets it at launch.
    @ObservationIgnored var debugFakeDelay: Duration = .seconds(2)

    @ObservationIgnored let store: ConfigStore
    @ObservationIgnored let runLog: RunLog
    @ObservationIgnored let selection = SelectionService()
    @ObservationIgnored let output = OutputService()
    // Created when first shown, because they load SwiftUI.
    @ObservationIgnored private(set) lazy var pill = makePill()
    @ObservationIgnored private(set) lazy var chooser = ChooserPanel()
    @ObservationIgnored let interceptor = KeyInterceptor()
    @ObservationIgnored var onOpenLog: (UUID?) -> Void = { _ in }
    @ObservationIgnored var onReview: (UUID) -> Void = { _ in }

    @ObservationIgnored private var machine = RunMachine()
    @ObservationIgnored private var chooserMachine: ChooserMachine?
    @ObservationIgnored private var group: [Command] = []
    @ObservationIgnored private var command: Command?
    @ObservationIgnored private var target: TargetSnapshot?
    @ObservationIgnored private var caret: CGRect?
    @ObservationIgnored private var captured: CapturedSelection?
    @ObservationIgnored private var clipboardAtTrigger: String?
    @ObservationIgnored private var record: RunRecord?
    /// Text dropped on a command, which replaces reading the selection.
    @ObservationIgnored private var droppedText: String?
    @ObservationIgnored private var pendingNotice: String?
    /// The script that stopped the run because it needs approval.
    @ObservationIgnored private var waitingForApproval: UUID?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var captureTask: Task<Void, Never>?
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var chooserTimers: [Task<Void, Never>] = []

    init(store: ConfigStore, runLog: RunLog) {
        self.store = store
        self.runLog = runLog
    }

    private func makePill() -> PillController {
        let pill = PillController()
        pill.position = { [weak store] in store?.settings.pillPosition ?? .topCenter }
        pill.caretRect = { [weak self] in self?.caret }
        pill.model.onCancel = { [weak self] in self?.cancel() }
        pill.model.onDismiss = { [weak self] in self?.dismissError() }
        pill.model.onRetry = { [weak self] in self?.retry() }
        pill.model.onReview = { [weak self] in
            guard let self, let id = self.waitingForApproval else { return }
            self.dismissError()
            self.onReview(id)
        }
        pill.model.onLog = { [weak self] id in self?.onOpenLog(id) }
        pill.model.onCopyLast = { [weak self] in _ = self?.copyLastResult() }
        return pill
    }

    // MARK: Entry points

    func handleHotkey(_ combo: KeyCombo) {
        guard !store.local.shortcutsPaused else { return }
        let commands = store.config.groups[combo] ?? []
        guard !commands.isEmpty else { return }
        start(commands)
    }

    /// Commands panel: run one command on the current selection.
    func run(_ command: Command) {
        start([command])
    }

    /// Commands panel: run one command on text dropped onto it.
    func run(_ command: Command, droppedText: String) {
        guard !droppedText.isEmpty else { return }
        start([command], droppedText: droppedText)
    }

    func cancel() {
        // The result is being pasted, which can't be undone halfway. Changing the
        // generation now would leave the machine busy for good.
        guard machine.phase != .finishing else { return }
        if chooserMachine != nil { endChooser() }
        apply(machine.handle(.cancel))
        generation += 1
        finishRecord(cancelled: true)
        releaseInputs()
    }

    func dismissError() {
        apply(machine.handle(.dismiss))
        releaseInputs()
    }

    /// Forgets the text of a run that ended. After an error it is kept until the
    /// error is dismissed, for Retry.
    private func releaseInputs() {
        guard machine.phase == .idle else { return }
        captured = nil
        clipboardAtTrigger = nil
        droppedText = nil
        target = nil
        record = nil
    }

    func retry() {
        guard case .failed = machine.phase else { return }
        if command != nil, captured != nil {
            apply(machine.handle(.retry))
        } else {
            // Capture itself failed; there is no input to re-use, so capture again.
            apply(machine.handle(.dismiss))
            if !group.isEmpty { start(group) }
        }
    }

    @discardableResult
    func copyLastResult() -> Bool { output.copyLastResult() }

    // MARK: Start and capture

    private func start(_ commands: [Command], droppedText: String? = nil) {
        let effects = machine.handle(.shortcut(groupSize: commands.count))
        guard effects.contains(.captureSelection) else {
            apply(effects)
            return
        }
        generation += 1
        waitingForApproval = nil
        group = commands
        command = commands.count == 1 ? commands[0] : nil
        captured = nil
        record = nil
        pendingNotice = nil
        self.droppedText = droppedText
        pill.hide()
        target = TargetSnapshot.capture()
        caret = target?.caretRect()
        clipboardAtTrigger = NSPasteboard.general.string(forType: .string)

        if commands.count > 1 {
            // The tap goes in now, before capture (design §6.2).
            chooserMachine = ChooserMachine(count: commands.count)
            let installed = interceptor.start { [weak self] event in
                self?.handleTap(event) ?? .passThrough
            }
            guard installed else {
                chooserMachine = nil
                apply(machine.handle(.captureFailed(
                    "The chooser needs Accessibility and Input Monitoring access. Check Settings → General.")))
                return
            }
            let gen = generation
            chooserTimers = [
                Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(150))
                    guard let self, gen == self.generation else { return }
                    self.feedChooser(.fastPathElapsed)
                },
                Task { [weak self] in
                    // Safety timeout: the tap is never left running.
                    try? await Task.sleep(for: .seconds(30))
                    guard let self, gen == self.generation else { return }
                    self.feedChooser(.abort)
                },
            ]
        }
        apply(effects)
    }

    private func startCapture() {
        let gen = generation
        let settings = store.settings
        captureTask = Task { [weak self] in
            guard let self else { return }
            if let dropped = self.droppedText {
                // Replace only when the drop is exactly the frontmost app's selection.
                // Otherwise there is no known place to write, so the result is copied.
                if self.target?.axSelectedText() != dropped { self.target = nil }
                self.captureFinished(gen, .success(CapturedSelection(text: dropped, method: .drop)))
                return
            }
            guard var target = self.target else {
                self.captureFinished(gen, .failure(CaptureError.noTarget))
                return
            }
            do {
                var result = try await self.selection.captureSelected(&target, settings: settings)
                self.target = target
                if result == nil, self.group.count == 1 {
                    result = try await self.selection.applyEmptyPolicy(self.group[0].emptySelection, target: &target,
                                                                       settings: settings, clipboard: self.clipboardAtTrigger)
                    self.target = target
                } else if result == nil, self.group.allSatisfy({ $0.emptySelection == .abort }) {
                    throw CaptureError.noSelection
                }
                self.captureFinished(gen, .success(result))
            } catch {
                self.captureFinished(gen, .failure(error))
            }
        }
    }

    private func captureFinished(_ gen: Int, _ result: Result<CapturedSelection?, any Error>) {
        guard gen == generation, case .capturing = machine.phase else { return }
        switch result {
        case .success(let selection):
            captured = selection
            apply(machine.handle(.captured))
        case .failure(let error):
            if chooserMachine != nil { endChooser() }
            let message = error.localizedDescription
            var rec = newRecord(for: group.first)
            rec.errorMessage = message
            if selection.lastSkippedCopy {
                rec.errorDetail = "AX reported an empty selection twice (\(SelectionService.emptyRecheckMs) ms apart), so ⌘C was not tried."
            }
            rec.finishedAt = Date()
            record = rec
            runLog.upsert(rec)
            apply(machine.handle(.captureFailed(message)))
        }
    }

    // MARK: Chooser

    private func handleTap(_ event: KeyInterceptor.Event) -> ChooserDisposition {
        let input: ChooserInput
        switch event {
        case .key(let i):
            input = i
        case .mouseDown(let point):
            if let hit = chooser.row(at: point) {
                guard let row = hit else { return .consume } // padding inside the panel
                input = .clickRow(row)
            } else {
                input = .clickOutside
            }
        case .disabled:
            input = .abort
        }
        return feedChooser(input)
    }

    @discardableResult
    private func feedChooser(_ input: ChooserInput) -> ChooserDisposition {
        guard var cm = chooserMachine else { return .passThrough }
        let out = cm.handle(input)
        chooserMachine = cm
        for effect in out.effects {
            switch effect {
            case .show(let highlighted):
                chooser.show(names: group.map(\.name), highlighted: highlighted, near: caret)
            case .highlight(let index):
                chooser.highlight(index)
            case .run(let index):
                endChooser()
                command = group[index]
                apply(machine.handle(.chosen))
            case .cancel:
                endChooser()
                generation += 1
                apply(machine.handle(.chooserCancelled))
                releaseInputs()
            }
        }
        return out.disposition
    }

    private func endChooser() {
        interceptor.stop()
        chooser.hide()
        chooserTimers.forEach { $0.cancel() }
        chooserTimers = []
        chooserMachine = nil
    }

    // MARK: Effects

    private func apply(_ effects: [RunEffect]) {
        for effect in effects {
            switch effect {
            case .captureSelection: startCapture()
            case .openChooser: feedChooser(.captureFinished)
            case .startRun: startRun()
            case .cancelRun: runTask?.cancel()
            case .deliverOutput: break // done inline by the run task
            case .showRunning: pill.showRunning(command?.name ?? "Running")
            case .showSuccess(let outcome):
                switch outcome {
                case .replaced: pill.showSuccess("Replaced")
                case .copied: pill.showSuccess("Copied to clipboard", thumbnail: lastThumbnail())
                case .copiedFallback: pill.showNotice(pendingNotice ?? "Result copied to clipboard.")
                }
            case .showError(let message):
                if waitingForApproval != nil { pill.showNeedsApproval(message) } else { pill.showError(message, recordID: record?.id) }
            case .hidePill: pill.hide()
            case .pulseBusy: pill.pulseBusy()
            }
        }
        isRunning = machine.isBusy
        pill.model.hasLastResult = hasLastResult
    }

    private func lastThumbnail() -> NSImage? {
        guard case .content(let content) = output.lastResult, let picture = content.picture else { return nil }
        return PillThumbnail.make(from: picture.data)
    }

    // MARK: Run

    private func newRecord(for command: Command?) -> RunRecord {
        var rec = RunRecord(commandID: command?.id ?? UUID(), commandName: command?.name ?? "—")
        rec.targetBundleID = target?.bundleID
        rec.targetPID = target?.pid
        return rec
    }

    private func providerFor(_ id: ProviderID) -> any ModelProvider {
        if debugFakeProvider || debugForceError {
            return FakeProvider(id: id, delay: debugFakeDelay,
                                behavior: debugForceError ? .fail(.modelError("Forced error (debug)")) : .uppercase)
        }
        switch id {
        case .appleOnDevice:
            return AppleFMProvider()
        case .openRouter:
            return OpenRouterProvider(apiKey: { Keychain.read() }, supportsReasoning: ModelCatalog.supportsReasoning)
        }
    }

    private func startRun() {
        guard let command else { return }
        waitingForApproval = nil
        let gen = generation
        let settings = store.settings
        var rec = newRecord(for: command)
        rec.captureMethod = captured?.method
        rec.capturedAt = Date()
        if let p = command.action.prompt {
            rec.provider = p.provider
            rec.model = p.provider == .openRouter ? p.model : nil
            rec.effort = p.provider == .openRouter ? p.effort : nil
        }
        record = rec
        runLog.upsert(rec)

        runTask?.cancel()
        runTask = Task { [weak self] in
            guard let self else { return }
            do {
                if self.captured == nil, var target = self.target {
                    self.captured = try await self.selection.applyEmptyPolicy(command.emptySelection, target: &target,
                                                                              settings: settings, clipboard: self.clipboardAtTrigger)
                    self.target = target
                }
                guard let input = self.captured?.text else { throw CaptureError.noSelection }
                self.record?.inputLength = input.count
                self.record?.captureMethod = self.captured?.method
                if self.store.local.keepFullTextInLog { self.record?.inputText = input }

                let console = ScriptLog()
                let runner = CommandRunner(store: self.store, target: self.target, clipboard: self.clipboardAtTrigger,
                                           provider: { self.providerFor($0) }, log: console)
                let result: RunResult
                do {
                    result = try await withTimeout(command.timeout) { try await runner.run(command, input: input) }
                } catch {
                    // What it printed helps most when it fails.
                    if gen == self.generation {
                        self.record?.console = console.lines
                        self.record?.tools = console.tools
                    }
                    throw error
                }
                guard gen == self.generation, !Task.isCancelled else { return }
                self.record?.console = console.lines
                self.record?.tools = console.tools

                switch result {
                case .text(let text):
                    self.record?.outputLength = text.count
                    if self.store.local.keepFullTextInLog { self.record?.outputText = text }
                case .formats(let formats):
                    self.record?.outputLength = formats.map(\.data.count).reduce(0, +)
                }

                let ready = try Deliverable(result)
                self.apply(self.machine.handle(.resultReady))
                let delivery = await self.output.deliver(ready, command: command, target: self.target, settings: settings)
                guard gen == self.generation else { return }
                self.hasLastResult = true
                self.pendingNotice = self.droppedText != nil && self.target == nil && delivery.outcome == .copiedFallback
                    ? "Can't replace dropped text here. Result copied to clipboard." : delivery.notice
                self.record?.outputMethod = delivery.method
                self.record?.outcome = delivery.outcome
                self.finishRecord()
                self.apply(self.machine.handle(.outputDone(delivery.outcome)))
                self.releaseInputs()
            } catch is CancellationError {
                // cancel() already moved the machine to idle.
            } catch {
                guard gen == self.generation else { return }
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.record?.errorMessage = message
                let isFromScript = (error as? ScriptError)?.isFromScript == true
                self.record?.errorLine = (error as? ScriptError)?.line
                self.record?.errorIsFromScript = isFromScript ? true : nil
                self.record?.errorDetail = String(describing: error)
                self.finishRecord()
                if case CommandError.needsApproval(let id, _) = error { self.waitingForApproval = id }
                if isFromScript { log.error("Run failed: \(message, privacy: .private)") } else { log.error("Run failed: \(message, privacy: .public)") }
                let event: RunEvent = self.machine.phase == .finishing ? .outputFailed(message) : .runFailed(message)
                self.apply(self.machine.handle(event))
            }
        }
    }

    private func finishRecord(cancelled: Bool = false) {
        guard var rec = record, rec.finishedAt == nil else { return }
        rec.cancelled = cancelled
        rec.finishedAt = Date()
        record = rec
        runLog.upsert(rec)
    }
}
