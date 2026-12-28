import AppKit
import QuickTransformCore

enum CaptureError: Error, LocalizedError, Equatable {
    case noSelection
    case secureField
    case noTarget
    case clipboardEmpty
    /// macOS doesn't let us use the app yet.
    case notAllowed(app: String)

    var errorDescription: String? {
        switch self {
        case .noSelection: "No text selected"
        case .secureField: "Password fields aren’t supported"
        case .noTarget: "No active app"
        case .clipboardEmpty: "No text selected or on clipboard"
        case .notAllowed(let app): "Quick Transform can’t access \(app) yet"
        }
    }
}

struct CapturedSelection {
    var text: String
    var method: CaptureMethod
}

/// Reading the selection (design §5.1). Each read path is a strategy, so
/// per-app overrides only change which one runs first.
@MainActor
protocol TextReadStrategy {
    func read(_ target: TargetSnapshot, settings: AppSettings) async -> String?
}

@MainActor
struct AXReadStrategy: TextReadStrategy {
    func read(_ target: TargetSnapshot, settings: AppSettings) async -> String? {
        guard let text = target.axSelectedText(), !text.isEmpty else { return nil }
        return text
    }
}

/// ⌘C fallback: wait for modifier release, copy, read, restore the pasteboard.
@MainActor
struct CopyReadStrategy: TextReadStrategy {
    func read(_ target: TargetSnapshot, settings: AppSettings) async -> String? {
        let pb = NSPasteboard.general
        let snapshot = PasteboardSnapshot.take(pb)
        await SyntheticKeys.waitForModifierRelease(timeoutMs: settings.modifierReleaseTimeoutMs)
        let before = pb.changeCount
        SyntheticKeys.postCommand(.c, to: target.pid)
        let changed = await Pasteboard.waitForChange(from: before, timeoutMs: settings.copyTimeout(for: target.bundleID), pb)
        let text = changed ? pb.string(forType: .string) : nil
        if changed { snapshot.restore(pb) }
        guard let text, !text.isEmpty else { return nil }
        return text
    }
}

@MainActor
final class SelectionService {
    var axRead: TextReadStrategy = AXReadStrategy()
    var copyRead: TextReadStrategy = CopyReadStrategy()

    /// Reads the current selection. Returns nil when it is empty, so the
    /// caller can apply the chosen command's empty-selection policy.
    /// `target.selectedRange` is refreshed when the AX re-check finds a selection,
    /// so the later "still the same target" check compares the right range.
    func captureSelected(_ target: inout TargetSnapshot, settings: AppSettings) async throws -> CapturedSelection? {
        lastSkippedCopy = false
        // First: without access, every check below says that nothing is selected.
        if target.refusesAccess { throw CaptureError.notAllowed(app: target.appName ?? "this app") }
        if target.isSecure { throw CaptureError.secureField }
        let method = settings.readMethod(for: target.bundleID)
        if method == .auto, let text = await axRead.read(target, settings: settings) {
            return CapturedSelection(text: text, method: .accessibility)
        }
        // When AX positively reports an empty selection, don't fall back to ⌘C:
        // with nothing selected, editors like VS Code copy the whole line, and
        // the result would be pasted in as a new line. Electron apps can report
        // "empty" while their AX tree is still catching up, so ask once more
        // before trusting it.
        if method == .auto, target.axReportsEmptySelection, target.axSelectedText() != nil {
            let app = target.bundleID ?? "?"
            try? await Task.sleep(for: .milliseconds(Self.emptyRecheckMs))
            target.selectedRange = target.refreshedRange()
            if let text = await axRead.read(target, settings: settings) {
                log.info("AX re-check found a selection in \(app, privacy: .public)")
                return CapturedSelection(text: text, method: .accessibility)
            }
            if target.axReportsEmptySelection, target.axReportsEmptyField {
                return await copyDespiteEmptyField(&target, settings: settings)
            }
            if target.axReportsEmptySelection, target.axSelectedText() != nil {
                log.info("Skipped ⌘C: AX reported an empty selection twice in \(app, privacy: .public)")
                lastSkippedCopy = true
                return nil
            }
            // The re-check no longer says "empty" (e.g. the range went away): use ⌘C.
        }
        if let text = await copyRead.read(target, settings: settings) {
            return CapturedSelection(text: text, method: .copy)
        }
        return nil
    }

    /// An empty selection in an "empty" field proves nothing: seen in VS Code
    /// with text selected. ⌘C knows better, unless it copied the whole line.
    private func copyDespiteEmptyField(_ target: inout TargetSnapshot, settings: AppSettings) async -> CapturedSelection? {
        let app = target.bundleID ?? "?"
        guard let text = await copyRead.read(target, settings: settings), !LineCopy.looksLikeWholeLine(text) else {
            log.info("AX reported an empty field in \(app, privacy: .public), and ⌘C found no selection")
            return nil
        }
        log.info("AX reported an empty field in \(app, privacy: .public), but ⌘C found a selection")
        // The range is wrong too. Don't compare it before pasting.
        target.selectedRange = nil
        return CapturedSelection(text: text, method: .copy)
    }

    /// Set when the last capture trusted an AX-empty selection without trying ⌘C.
    private(set) var lastSkippedCopy = false

    /// Delay before asking AX again when it first reports an empty selection.
    static let emptyRecheckMs = 150

    /// Design §5.2: abort, use the clipboard, select all and capture
    /// again, or run with an empty text.
    func applyEmptyPolicy(_ policy: EmptySelectionPolicy, target: inout TargetSnapshot, settings: AppSettings,
                          clipboard: String?) async throws -> CapturedSelection {
        switch policy {
        case .abort:
            throw CaptureError.noSelection
        case .useClipboard:
            guard let text = clipboard, !text.isEmpty else { throw CaptureError.clipboardEmpty }
            return CapturedSelection(text: text, method: .clipboard)
        case .selectAll:
            if target.isSecure { throw CaptureError.secureField }
            await SyntheticKeys.waitForModifierRelease(timeoutMs: settings.modifierReleaseTimeoutMs)
            SyntheticKeys.postCommand(.a, to: target.pid)
            try? await Task.sleep(for: .milliseconds(60))
            target.selectedRange = target.refreshedRange()
            if settings.readMethod(for: target.bundleID) == .auto, let text = await axRead.read(target, settings: settings) {
                return CapturedSelection(text: text, method: .selectAllCopy)
            }
            if let text = await copyRead.read(target, settings: settings) {
                return CapturedSelection(text: text, method: .selectAllCopy)
            }
            throw CaptureError.noSelection
        case .insert:
            return CapturedSelection(text: "", method: .nothing)
        }
    }
}
