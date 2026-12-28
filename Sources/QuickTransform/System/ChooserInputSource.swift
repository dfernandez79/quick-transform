import AppKit
import QuickTransformCore

/// The keys and clicks of the chooser, only while a multi-command shortcut is
/// being resolved (design §6.2). It starts when the hotkey fires, before
/// capture, so a digit typed during capture never reaches the target.
///
/// Reserved hotkeys and mouse monitors need no permission. An event tap needs
/// access to every app: with less, macOS 27.3 creates one that sees no keys.
@MainActor
final class ChooserInputSource {
    enum Event {
        case key(ChooserInput)
        /// A click; the location is in Cocoa screen coordinates.
        case mouseDown(CGPoint)
    }

    /// Returns whether the event is consumed. Only a click in one of the app's
    /// own windows can still be passed through.
    typealias Handler = (Event) -> ChooserDisposition

    private var monitors: [Any] = []
    /// Moves on while an arrow is held, because hotkeys don't repeat.
    private var repeating: (keyCode: UInt32, task: Task<Void, Never>)?

    func start(shortcutModifiers: KeyCombo.Modifiers, _ handler: @escaping Handler) {
        stop()
        HotkeyService.shared.reserve(ChooserKeys.combos(shortcutModifiers: shortcutModifiers)) { [weak self] combo, pressed in
            guard pressed else {
                if self?.repeating?.keyCode == combo.keyCode { self?.stopRepeating() }
                return
            }
            guard let input = ChooserKeys.input(for: combo.keyCode) else { return }
            self?.stopRepeating()
            if input == .up || input == .down { self?.startRepeating(combo.keyCode, input, handler) }
            // Last: it can close the chooser, which stops the repeat.
            _ = handler(.key(input))
        }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        // Clicks in other apps, then clicks in our windows, such as the chooser.
        let global = NSEvent.addGlobalMonitorForEvents(matching: clicks) { _ in
            _ = handler(.mouseDown(NSEvent.mouseLocation))
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: clicks) { event in
            handler(.mouseDown(NSEvent.mouseLocation)) == .consume ? nil : event
        }
        monitors = [global, local].compactMap { $0 }
    }

    /// Follows Key repeat rate and Delay until repeat in System Settings.
    private func startRepeating(_ keyCode: UInt32, _ input: ChooserInput, _ handler: @escaping Handler) {
        let delay = NSEvent.keyRepeatDelay, interval = max(NSEvent.keyRepeatInterval, 0.01)
        repeating = (keyCode, Task {
            try? await Task.sleep(for: .seconds(delay))
            while !Task.isCancelled {
                _ = handler(.key(input))
                try? await Task.sleep(for: .seconds(interval))
            }
        })
    }

    private func stopRepeating() {
        repeating?.task.cancel()
        repeating = nil
    }

    func stop() {
        stopRepeating()
        HotkeyService.shared.releaseReserved()
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }
}
