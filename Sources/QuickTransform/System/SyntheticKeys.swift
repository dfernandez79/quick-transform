import AppKit
import CoreGraphics

/// Posts ⌘C / ⌘V / ⌘A to the target app through a private event source.
@MainActor
enum SyntheticKeys {
    static let source = CGEventSource(stateID: .privateState)

    enum Key: CGKeyCode {
        case a = 0
        case c = 8
        case v = 9

        var action: Selector {
            switch self {
            case .a: #selector(NSText.selectAll(_:))
            case .c: #selector(NSText.copy(_:))
            case .v: #selector(NSText.paste(_:))
            }
        }
    }

    /// Posts to the app's process, not system-wide: with access to only some
    /// apps, macOS 27.3 silently drops events posted at the HID level (design §5.1).
    ///
    /// Our own windows get the action instead: with that access, macOS also drops
    /// what the app posts to itself.
    static func postCommand(_ key: Key, to pid: pid_t) {
        if pid == ProcessInfo.processInfo.processIdentifier {
            NSApp.sendAction(key.action, to: nil, from: nil)
            return
        }
        // Explicit flags: only ⌘, never the user's held ⌃⌥⇧ (design §5.1 step 3.2).
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key.rawValue, keyDown: down) else { continue }
            event.flags = .maskCommand
            event.postToPid(pid)
        }
    }

    static var userModifiersHeld: Bool {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        return !flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty
    }

    /// Waits until the physical modifiers are released, up to `timeoutMs`.
    /// Returns false if they were still held when the wait ended.
    @discardableResult
    static func waitForModifierRelease(timeoutMs: Int) async -> Bool {
        let deadline = ContinuousClock.now + .milliseconds(timeoutMs)
        while userModifiersHeld {
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }
}
