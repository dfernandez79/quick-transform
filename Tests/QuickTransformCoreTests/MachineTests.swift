import Foundation
import Testing
@testable import QuickTransformCore

@Suite("Chooser state machine")
struct ChooserTests {
    /// Feeds inputs and returns every effect plus the last disposition.
    func feed(_ m: inout ChooserMachine, _ inputs: [ChooserInput]) -> (effects: [ChooserEffect], last: ChooserDisposition?) {
        var effects: [ChooserEffect] = []
        var last: ChooserDisposition?
        for i in inputs {
            let out = m.handle(i)
            effects += out.effects
            last = out.disposition
        }
        return (effects, last)
    }

    @Test func fastPathDigitDuringCaptureNeverShowsChooser() {
        var m = ChooserMachine(count: 3)
        let r = feed(&m, [.digit(2), .captureFinished, .fastPathElapsed])
        #expect(r.effects == [.run(index: 1)])
        #expect(m.isFinished)
    }

    @Test func digitAfterCaptureWithinWindowRunsWithoutShowing() {
        var m = ChooserMachine(count: 3)
        let r = feed(&m, [.captureFinished, .digit(3)])
        #expect(r.effects == [.run(index: 2)])
    }

    @Test func showsAfterFastPathWhenCaptureDoneFirst() {
        var m = ChooserMachine(count: 2)
        #expect(feed(&m, [.captureFinished]).effects.isEmpty)
        #expect(feed(&m, [.fastPathElapsed]).effects == [.show(highlighted: 0)])
        #expect(m.phase == .visible)
    }

    @Test func showsWhenCaptureFinishesAfterFastPath() {
        var m = ChooserMachine(count: 2)
        let r = feed(&m, [.fastPathElapsed, .captureFinished])
        #expect(r.effects == [.show(highlighted: 0)])
    }

    @Test func arrowsWrapAndReturnRunsHighlighted() {
        var m = ChooserMachine(count: 3)
        _ = feed(&m, [.captureFinished, .fastPathElapsed])
        let r = feed(&m, [.up, .up, .down, .confirm])
        #expect(r.effects == [.highlight(2), .highlight(1), .highlight(2), .run(index: 2)])
    }

    @Test func arrowInsideFastPathWindowShowsImmediately() {
        var m = ChooserMachine(count: 3)
        let r = feed(&m, [.captureFinished, .down])
        #expect(r.effects == [.show(highlighted: 1)])
        #expect(feed(&m, [.fastPathElapsed]).effects.isEmpty)
    }

    @Test func bufferedArrowsAndReturnReplayInOrder() {
        var m = ChooserMachine(count: 3)
        let r = feed(&m, [.down, .down, .confirm, .captureFinished])
        #expect(r.effects == [.show(highlighted: 1), .highlight(2), .run(index: 2)])
    }

    @Test func escapeCancelsAndIsConsumed() {
        var m = ChooserMachine(count: 2)
        _ = feed(&m, [.captureFinished, .fastPathElapsed])
        let out = m.handle(.escape)
        #expect(out == ChooserOutput(disposition: .consume, effects: [.cancel]))
    }

    @Test func escapeDuringCaptureCancels() {
        var m = ChooserMachine(count: 2)
        #expect(m.handle(.escape).effects == [.cancel])
        #expect(m.handle(.captureFinished).effects.isEmpty)
    }

    @Test func otherKeyAndOutsideClickPassThrough() {
        var m = ChooserMachine(count: 2)
        _ = feed(&m, [.captureFinished, .fastPathElapsed])
        #expect(m.handle(.otherKey) == ChooserOutput(disposition: .passThrough, effects: [.cancel]))
        var m2 = ChooserMachine(count: 2)
        _ = feed(&m2, [.captureFinished])
        #expect(m2.handle(.clickOutside) == ChooserOutput(disposition: .passThrough, effects: [.cancel]))
    }

    @Test func outOfRangeDigitIsSwallowed() {
        var m = ChooserMachine(count: 2)
        _ = feed(&m, [.captureFinished, .fastPathElapsed])
        #expect(m.handle(.digit(5)) == ChooserOutput(disposition: .consume, effects: []))
        #expect(!m.isFinished)
    }

    @Test func moreThanNineRowsOnlyDigitsOneToNine() {
        var m = ChooserMachine(count: 12)
        #expect(m.digitRows == 9)
        _ = feed(&m, [.captureFinished, .fastPathElapsed])
        #expect(m.handle(.clickRow(11)).effects == [.run(index: 11)])
    }

    @Test func clickRowRuns() {
        var m = ChooserMachine(count: 3)
        _ = feed(&m, [.captureFinished, .fastPathElapsed])
        #expect(m.handle(.clickRow(9)).effects.isEmpty)
        #expect(m.handle(.clickRow(1)).effects == [.run(index: 1)])
    }

    @Test func abortCancels() {
        var m = ChooserMachine(count: 3)
        _ = feed(&m, [.captureFinished, .fastPathElapsed])
        #expect(m.handle(.abort).effects == [.cancel])
    }

    @Test func finishedPassesEverythingThrough() {
        var m = ChooserMachine(count: 2)
        _ = feed(&m, [.captureFinished, .digit(1)])
        #expect(m.handle(.digit(2)) == ChooserOutput(disposition: .passThrough, effects: []))
    }
}

@Suite("Run state machine")
struct RunMachineTests {
    @Test func singleCommandHappyPath() {
        var m = RunMachine()
        #expect(m.handle(.shortcut(groupSize: 1)) == [.captureSelection])
        #expect(m.handle(.captured) == [.startRun, .showRunning])
        #expect(m.handle(.resultReady) == [.deliverOutput])
        #expect(m.handle(.outputDone(.replaced)) == [.showSuccess(.replaced)])
        #expect(m.phase == .idle)
    }

    @Test func groupGoesThroughChooser() {
        var m = RunMachine()
        m.handle(.shortcut(groupSize: 3))
        #expect(m.handle(.captured) == [.openChooser])
        #expect(m.phase == .choosing)
        #expect(m.handle(.chosen) == [.startRun, .showRunning])
    }

    /// The app relies on this: a run being pasted always ends through `outputDone`.
    @Test func cancelIsIgnoredWhileFinishing() {
        var m = RunMachine()
        m.handle(.shortcut(groupSize: 1))
        m.handle(.captured)
        m.handle(.resultReady)
        #expect(m.handle(.cancel) == [])
        #expect(m.phase == .finishing)
        m.handle(.outputDone(.replaced))
        #expect(m.phase == .idle)
    }

    @Test func chooserCancelReturnsToIdle() {
        var m = RunMachine()
        m.handle(.shortcut(groupSize: 2))
        m.handle(.captured)
        #expect(m.handle(.chooserCancelled) == [.hidePill])
        #expect(m.phase == .idle)
    }

    @Test func busyWhileRunning() {
        var m = RunMachine()
        m.handle(.shortcut(groupSize: 1))
        m.handle(.captured)
        #expect(m.handle(.shortcut(groupSize: 1)) == [.pulseBusy])
        #expect(m.phase == .running)
    }

    @Test func cancelStopsRun() {
        var m = RunMachine()
        m.handle(.shortcut(groupSize: 1))
        m.handle(.captured)
        #expect(m.handle(.cancel) == [.cancelRun, .hidePill])
        #expect(!m.isBusy)
    }

    @Test func errorIsPersistentUntilDismissedOrRetried() {
        var m = RunMachine()
        m.handle(.shortcut(groupSize: 1))
        m.handle(.captured)
        #expect(m.handle(.runFailed("Rate limited")) == [.showError("Rate limited")])
        #expect(m.handle(.resultReady).isEmpty)
        #expect(m.phase == .failed(message: "Rate limited"))
        #expect(m.handle(.retry) == [.startRun, .showRunning])
        m.handle(.runFailed("again"))
        #expect(m.handle(.dismiss) == [.hidePill])
        #expect(m.phase == .idle)
    }

    @Test func newShortcutReplacesError() {
        var m = RunMachine()
        m.handle(.shortcut(groupSize: 1))
        m.handle(.captureFailed("No text selected"))
        #expect(!m.isBusy)
        #expect(m.handle(.shortcut(groupSize: 1)) == [.captureSelection])
    }

    @Test func outputFailureIsAnError() {
        var m = RunMachine()
        m.handle(.shortcut(groupSize: 1))
        m.handle(.captured)
        m.handle(.resultReady)
        #expect(m.handle(.outputFailed("Paste failed")) == [.showError("Paste failed")])
    }

    @Test func cancelDuringCapture() {
        var m = RunMachine()
        m.handle(.shortcut(groupSize: 2))
        #expect(m.handle(.chooserCancelled) == [.hidePill])
        #expect(m.handle(.captured).isEmpty)
    }
}

@Suite("Providers and timeouts")
struct ProviderTests {
    @Test func fakeProviderUppercases() async throws {
        let r = try await FakeProvider().run(ModelRequest(prompt: "abc"))
        #expect(r == .text("ABC"))
    }

    @Test func fakeProviderFails() async {
        await #expect(throws: ProviderError.rateLimited) {
            try await FakeProvider(behavior: .fail(.rateLimited)).run(ModelRequest(prompt: "x"))
        }
    }

    @Test func timeoutFires() async {
        let slow = FakeProvider(delay: .seconds(5))
        await #expect(throws: ProviderError.timedOut(seconds: 0)) {
            try await withTimeout(.milliseconds(50)) { try await slow.run(ModelRequest(prompt: "x")) }
        }
    }

    @Test func cancellationStopsFakeProvider() async {
        let task = Task { try await FakeProvider(delay: .seconds(5)).run(ModelRequest(prompt: "x")) }
        task.cancel()
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
    }

    @Test func runRecordDropsTextUnlessKept() throws {
        var r = RunRecord(commandID: UUID(), commandName: "c", fullText: true)
        r.inputText = "secret"
        r.outputText = "out"
        #expect(r.persisted(keepText: false).inputText == nil)
        #expect(r.persisted(keepText: true).outputText == "out")

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = RunLogStore(url: dir.appendingPathComponent("runs.jsonl"), limit: 3)
        let records = (0..<5).map { RunRecord(commandID: UUID(), commandName: "r\($0)") }
        try store.save(records, keepText: false)
        #expect(store.load().map(\.commandName) == ["r2", "r3", "r4"])
    }
}
