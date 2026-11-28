import AppKit
import QuickTransformCore

enum CaptureError: Error, LocalizedError, Equatable {
    case noSelection
    case secureField
    case noTarget
    case clipboardEmpty

    var errorDescription: String? {
        switch self {
        case .noSelection: "No text selected"
        case .secureField: "Password fields are not supported"
        case .noTarget: "No app is focused"
        case .clipboardEmpty: "No text selected, and the clipboard has no text"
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
        SyntheticKeys.postCommand(.c)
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
    func captureSelected(_ target: TargetSnapshot, settings: AppSettings) async throws -> CapturedSelection? {
        lastSkippedCopy = false
        if target.isSecure { throw CaptureError.secureField }
        let method = settings.readMethod(for: target.bundleID)
        if method == .auto, let text = await axRead.read(target, settings: settings) {
            return CapturedSelection(text: text, method: .accessibility)
        }
        // When AX positively reports an empty range, trust it: ⌘C with no
        // selection copies the whole line in some editors.
        let skipCopy = method == .auto && target.axReportsEmptySelection && target.axSelectedText() != nil
        if skipCopy {
            log.info("Skipped ⌘C: AX reported an empty selection in \(target.bundleID ?? "?", privacy: .public)")
            lastSkippedCopy = true
            return nil
        }
        if let text = await copyRead.read(target, settings: settings) {
            return CapturedSelection(text: text, method: .copy)
        }
        return nil
    }

    /// Set when the last capture trusted an AX-empty selection without trying ⌘C.
    private(set) var lastSkippedCopy = false

    /// Design §5.2: abort, use the clipboard, or select all and capture again.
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
            SyntheticKeys.postCommand(.a)
            try? await Task.sleep(for: .milliseconds(60))
            target.selectedRange = target.refreshedRange()
            if settings.readMethod(for: target.bundleID) == .auto, let text = await axRead.read(target, settings: settings) {
                return CapturedSelection(text: text, method: .selectAllCopy)
            }
            if let text = await copyRead.read(target, settings: settings) {
                return CapturedSelection(text: text, method: .selectAllCopy)
            }
            throw CaptureError.noSelection
        }
    }
}
