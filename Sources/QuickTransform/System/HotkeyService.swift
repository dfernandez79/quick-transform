import Carbon.HIToolbox
import QuickTransformCore

/// Global shortcuts through Carbon `RegisterEventHotKey` (design §6.1): no
/// permission needed, the keystroke is consumed, and hyper combos work.
@MainActor
final class HotkeyService {
    static let shared = HotkeyService()

    /// Called on the main thread with the combo that fired.
    var onHotkey: ((KeyCombo) -> Void)?

    /// What is registered now. The system refuses the same combo twice, so the
    /// shortcuts and the chooser share one registration.
    private var refs: [KeyCombo: EventHotKeyRef] = [:]
    private var combos: [UInt32: KeyCombo] = [:]
    private var shortcuts: [KeyCombo] = []
    /// The open chooser's keys. They win over a shortcut with the same combo.
    private var reserved: Set<KeyCombo> = []
    private var onReserved: ((KeyCombo, _ pressed: Bool) -> Void)?
    private var handler: EventHandlerRef?
    private var nextID: UInt32 = 1
    private static let signature: OSType = 0x5154_5246 // "QTRF"

    /// Combos that could not be registered (taken by another app or the system).
    private(set) var failed: [KeyCombo] = []

    private init() {}

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        let specs = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            guard status == noErr else { return status }
            let id = hotKeyID.id
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            // Carbon delivers application-target events on the main thread.
            MainActor.assumeIsolated { HotkeyService.shared.fire(id, pressed: pressed) }
            return noErr
        }, specs.count, specs, nil, &handler)
    }

    private func fire(_ id: UInt32, pressed: Bool) {
        guard let combo = combos[id] else { return }
        if reserved.contains(combo) { onReserved?(combo, pressed) } else if pressed { onHotkey?(combo) }
    }

    /// Registers one hotkey per distinct combo, replacing the previous set.
    func register(_ newCombos: Set<KeyCombo>) {
        shortcuts = newCombos.sorted { $0.keyCode < $1.keyCode }
        keepOnly(reserved.union(newCombos))
        failed = shortcuts.filter { !add($0) }
    }

    func unregisterAll() { register([]) }

    /// Takes keys for the chooser until `releaseReserved()`, in order, so the
    /// likeliest should come first. The handler gets each press and release.
    func reserve(_ keys: [KeyCombo], _ handler: @escaping (KeyCombo, _ pressed: Bool) -> Void) {
        reserved = Set(keys)
        onReserved = handler
        keepOnly(reserved.union(shortcuts))
        let missing = keys.filter { !add($0) }
        if !missing.isEmpty {
            log.error("Could not reserve chooser keys: \(missing.map(\.displayString).joined(separator: " "), privacy: .public)")
        }
    }

    func releaseReserved() {
        guard !reserved.isEmpty else { return }
        reserved = []
        onReserved = nil
        keepOnly(Set(shortcuts))
    }

    /// Returns whether the combo is registered, now or already.
    private func add(_ combo: KeyCombo) -> Bool {
        guard refs[combo] == nil else { return true }
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(combo.keyCode, Self.carbonModifiers(combo.modifiers),
                                         EventHotKeyID(signature: Self.signature, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs[combo] = ref
        combos[id] = combo
        return true
    }

    private func keepOnly(_ wanted: Set<KeyCombo>) {
        for (combo, ref) in refs where !wanted.contains(combo) {
            UnregisterEventHotKey(ref)
            refs[combo] = nil
        }
        combos = combos.filter { wanted.contains($0.value) }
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
