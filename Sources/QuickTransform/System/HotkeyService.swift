import Carbon.HIToolbox
import QuickTransformCore

/// Global shortcuts through Carbon `RegisterEventHotKey` (design §6.1): no
/// permission needed, the keystroke is consumed, and hyper combos work.
@MainActor
final class HotkeyService {
    static let shared = HotkeyService()

    /// Called on the main thread with the combo that fired.
    var onHotkey: ((KeyCombo) -> Void)?

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var combos: [UInt32: KeyCombo] = [:]
    private var handler: EventHandlerRef?
    private var nextID: UInt32 = 1
    private static let signature: OSType = 0x5154_5246 // "QTRF"

    /// Combos that could not be registered (taken by another app or the system).
    private(set) var failed: [KeyCombo] = []

    private init() {}

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            let id = hotKeyID.id
            // Carbon delivers application-target events on the main thread.
            MainActor.assumeIsolated { HotkeyService.shared.fire(id) }
            return noErr
        }, 1, &spec, nil, &handler)
    }

    private func fire(_ id: UInt32) {
        guard let combo = combos[id] else { return }
        onHotkey?(combo)
    }

    /// Registers one hotkey per distinct combo, replacing the previous set.
    func register(_ newCombos: Set<KeyCombo>) {
        installHandlerIfNeeded()
        unregisterAll()
        failed = []
        for combo in newCombos.sorted(by: { $0.keyCode < $1.keyCode }) {
            let id = nextID
            nextID += 1
            var ref: EventHotKeyRef?
            let status = RegisterEventHotKey(combo.keyCode, Self.carbonModifiers(combo.modifiers),
                                             EventHotKeyID(signature: Self.signature, id: id),
                                             GetApplicationEventTarget(), 0, &ref)
            if status == noErr, let ref {
                refs[id] = ref
                combos[id] = combo
            } else {
                failed.append(combo)
            }
        }
    }

    func unregisterAll() {
        for ref in refs.values { UnregisterEventHotKey(ref) }
        refs = [:]
        combos = [:]
    }

    static func carbonModifiers(_ m: KeyCombo.Modifiers) -> UInt32 {
        var r: UInt32 = 0
        if m.contains(.command) { r |= UInt32(cmdKey) }
        if m.contains(.option) { r |= UInt32(optionKey) }
        if m.contains(.control) { r |= UInt32(controlKey) }
        if m.contains(.shift) { r |= UInt32(shiftKey) }
        return r
    }
}
