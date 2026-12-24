import AppKit
import CoreGraphics

/// Posts ⌘C / ⌘V / ⌘A through a private event source. Every event carries a
/// marker in `eventSourceUserData`, so the chooser's event tap lets it
/// through and never counts it as "another key" (design §6.2).
@MainActor
enum SyntheticKeys {
    nonisolated static let marker: Int64 = 0x5154_5246_4D52 // "QTRFMR"

    static let source: CGEventSource? = {
        let s = CGEventSource(stateID: .privateState)
        s?.userData = marker
        return s
    }()

    enum Key: CGKeyCode {
        case a = 0
        case c = 8
        case v = 9
    }

    static func postCommand(_ key: Key) {
        // Explicit flags: only ⌘, never the user's held ⌃⌥⇧ (design §5.1 step 3.2).
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: key.rawValue, keyDown: down) else { continue }
            event.flags = .maskCommand
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            event.post(tap: .cghidEventTap)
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

    static func isSynthetic(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }
}
