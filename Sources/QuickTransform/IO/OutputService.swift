import AppKit
import QuickTransformCore

struct DeliveryResult {
    var outcome: OutputOutcome
    var method: WriteOutcomeMethod
    /// Shown in a notice pill when the result went to the clipboard instead.
    var notice: String?
}

/// Writing the result back (design §5.3, §10).
@MainActor
final class OutputService {
    /// The last result is always kept, so it can be recovered when a paste fails silently.
    private(set) var lastResult: RunResult?

    func copyLastResult() -> Bool {
        switch lastResult {
        case .text(let s): Pasteboard.write(s); return true
        case .formats(let formats): write(formats); return true
        case nil: return false
        }
    }

    func deliver(_ result: RunResult, command: Command, target: TargetSnapshot?, settings: AppSettings) async -> DeliveryResult {
        lastResult = result
        switch result {
        case .formats(let formats):
            let png = write(formats)
            if settings.saveImagesToDownloads { Self.saveToDownloads(png) }
            return DeliveryResult(outcome: .copied, method: .clipboard)

        case .text(let text):
            if command.effectiveOutput == .clipboard {
                Pasteboard.write(text)
                return DeliveryResult(outcome: .copied, method: .clipboard)
            }
            guard let target else {
                Pasteboard.write(text)
                return DeliveryResult(outcome: .copiedFallback, method: .clipboard, notice: "No target. Result copied to clipboard.")
            }
            if settings.isClipboardOnly(target.bundleID) || !target.isEditable {
                Pasteboard.write(text)
                return DeliveryResult(outcome: .copiedFallback, method: .clipboard, notice: "Not editable. Result copied to clipboard.")
            }
            guard target.isStillCurrent() else {
                Pasteboard.write(text)
                return DeliveryResult(outcome: .copiedFallback, method: .clipboard, notice: "Focus changed. Result copied to clipboard.")
            }
            switch settings.writeMethod(for: target.bundleID) {
            case .axWrite:
                if axWrite(text, target: target) {
                    return DeliveryResult(outcome: .replaced, method: .axWrite)
                }
                await paste(text, settings: settings)
                return DeliveryResult(outcome: .replaced, method: .paste)
            case .paste:
                await paste(text, settings: settings)
                return DeliveryResult(outcome: .replaced, method: .paste)
            }
        }
    }

    @discardableResult
    private func write(_ formats: [ResultFormat]) -> Data {
        let png = Self.pngData(formats[0].data, mediaType: formats[0].type) ?? formats[0].data
        Pasteboard.write(image: png)
        return png
    }

    /// Paste write: snapshot, write transient, ⌘V, restore after a delay.
    private func paste(_ text: String, settings: AppSettings) async {
        let pb = NSPasteboard.general
        let snapshot = PasteboardSnapshot.take(pb)
        let ours = Pasteboard.writeTransient(text, pb)
        await SyntheticKeys.waitForModifierRelease(timeoutMs: settings.modifierReleaseTimeoutMs)
        SyntheticKeys.postCommand(.v)
        try? await Task.sleep(for: .milliseconds(settings.pasteRestoreDelayMs))
        snapshot.restore(pb, onlyIfChangeCount: ours)
    }

    /// AX write, verified by reading back: some apps report success and change nothing.
    private func axWrite(_ text: String, target: TargetSnapshot) -> Bool {
        guard let element = target.element else { return false }
        let beforeValue = AX.string(element, kAXValueAttribute)
        guard AX.set(element, kAXSelectedTextAttribute, text as CFString) else { return false }
        let afterValue = AX.string(element, kAXValueAttribute)
        if let afterValue {
            return afterValue != beforeValue && afterValue.contains(text)
        }
        return true
    }

    static func pngData(_ data: Data, mediaType: String) -> Data? {
        if mediaType == "image/png" { return data }
        guard let rep = NSBitmapImageRep(data: data) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    static func saveToDownloads(_ png: Data) {
        guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
        let dir = downloads.appendingPathComponent("QuickTransform", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let url = dir.appendingPathComponent("Image \(formatter.string(from: Date())).png")
        try? png.write(to: url)
    }
}
