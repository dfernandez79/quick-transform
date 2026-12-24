import AppKit
import CoreGraphics
import QuickTransformCore

/// A session event tap that exists only while a multi-command shortcut is
/// being resolved (design §6.2). It is installed when the hotkey fires —
/// before capture — so a digit typed during capture never reaches the target.
@MainActor
final class KeyInterceptor {
    enum Event {
        case key(ChooserInput)
        /// A click; the location is in Cocoa screen coordinates.
        case mouseDown(CGPoint)
        case disabled
    }

    /// Returns whether the event is consumed.
    typealias Handler = (Event) -> ChooserDisposition

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var handler: Handler?
    /// Key codes whose keyDown was consumed; their keyUp is consumed too.
    private var swallowedKeyUps: Set<Int64> = []

    var isActive: Bool { tap != nil }

    /// Installs the tap. Returns false when the system refuses it
    /// (Accessibility or Input Monitoring not granted).
    func start(_ handler: @escaping Handler) -> Bool {
        stop()
        self.handler = handler
        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.rightMouseDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: keyInterceptorCallback, userInfo: refcon) else {
            self.handler = nil
            return false
        }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        source = nil
        handler = nil
        swallowedKeyUps = []
    }

    /// The parts of a CGEvent the tap needs, copied out so no event crosses isolation.
    fileprivate struct RawEvent: Sendable {
        var type: CGEventType
        var keyCode: Int64
        var synthetic: Bool
        var location: CGPoint
    }

    fileprivate func handle(_ e: RawEvent) -> Bool {
        switch e.type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            _ = handler?(.disabled)
            return false
        case .keyDown:
            if e.synthetic { return false }
            let input = Self.input(for: UInt32(e.keyCode))
            let consumed = handler?(.key(input)) == .consume
            if consumed { swallowedKeyUps.insert(e.keyCode) }
            return consumed
        case .keyUp:
            if e.synthetic { return false }
            return swallowedKeyUps.remove(e.keyCode) != nil
        case .leftMouseDown, .rightMouseDown:
            return handler?(.mouseDown(AX.cocoaPoint(fromQuartz: e.location))) == .consume
        default:
            return false
        }
    }

    static func input(for keyCode: UInt32) -> ChooserInput {
        if let digit = KeyCodeNames.digit(for: keyCode) { return .digit(digit) }
        switch keyCode {
        case KeyCodeNames.upArrow: return .up
        case KeyCodeNames.downArrow: return .down
        case KeyCodeNames.returnKey, KeyCodeNames.keypadEnter: return .confirm
        case KeyCodeNames.escape: return .escape
        default: return .otherKey
        }
    }
}

/// The tap's run-loop source is on the main run loop, so this runs on the main thread.
private func keyInterceptorCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                                    refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let interceptor = Unmanaged<KeyInterceptor>.fromOpaque(refcon).takeUnretainedValue()
    let raw = KeyInterceptor.RawEvent(
        type: type,
        keyCode: event.getIntegerValueField(.keyboardEventKeycode),
        synthetic: event.getIntegerValueField(.eventSourceUserData) == SyntheticKeys.marker,
        location: event.location)
    let consumed = MainActor.assumeIsolated { interceptor.handle(raw) }
    return consumed ? nil : Unmanaged.passUnretained(event)
}
