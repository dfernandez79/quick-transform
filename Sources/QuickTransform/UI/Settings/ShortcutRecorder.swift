import AppKit
import QuickTransformCore
import SwiftUI

/// A small custom recorder bound to the command's `KeyCombo` in config.json
/// (design §6.1), rather than KeyboardShortcuts' UserDefaults storage.
struct ShortcutRecorder: View {
    @Environment(AppModel.self) private var model
    @Binding var combo: KeyCombo?
    @State private var recording = false

    var body: some View {
        HStack(spacing: 4) {
            RecorderField(combo: $combo, recording: $recording)
                .frame(width: 150, height: 22)
            if combo != nil {
                Button { combo = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Remove the shortcut")
                    .accessibilityLabel("Remove shortcut")
            }
        }
        .onChange(of: recording) { _, isRecording in model.recordingShortcut = isRecording }
    }
}

private struct RecorderField: NSViewRepresentable {
    @Binding var combo: KeyCombo?
    @Binding var recording: Bool

    func makeNSView(context: Context) -> RecorderNSView {
        let view = RecorderNSView()
        view.onRecord = { combo = $0 }
        view.onRecordingChange = { recording = $0 }
        return view
    }

    func updateNSView(_ view: RecorderNSView, context: Context) {
        view.onRecord = { combo = $0 }
        view.onRecordingChange = { recording = $0 }
        view.combo = combo
    }
}

final class RecorderNSView: NSView {
    var combo: KeyCombo? { didSet { needsDisplay = true } }
    var onRecord: ((KeyCombo?) -> Void)?
    var onRecordingChange: ((Bool) -> Void)?
    private var isRecording = false {
        didSet {
            needsDisplay = true
            onRecordingChange?(isRecording)
        }
    }

    override var acceptsFirstResponder: Bool { true }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill() }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
    }

    override func becomeFirstResponder() -> Bool {
        isRecording = true
        return true
    }

    override func resignFirstResponder() -> Bool {
        isRecording = false
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard isRecording else { return super.keyDown(with: event) }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.keyCode == 53, flags.isEmpty { // Esc cancels
            window?.makeFirstResponder(nil)
            return
        }
        if (event.keyCode == 51 || event.keyCode == 117), flags.isEmpty { // Delete clears
            onRecord?(nil)
            window?.makeFirstResponder(nil)
            return
        }
        var mods: KeyCombo.Modifiers = []
        if flags.contains(.control) { mods.insert(.control) }
        if flags.contains(.option) { mods.insert(.option) }
        if flags.contains(.shift) { mods.insert(.shift) }
        if flags.contains(.command) { mods.insert(.command) }
        // A global shortcut needs at least one of ⌃⌥⌘ (⇧ alone would eat typing).
        guard !mods.intersection([.control, .option, .command]).isEmpty else {
            NSSound.beep()
            return
        }
        let key = event.charactersIgnoringModifiers?.uppercased().trimmingCharacters(in: .whitespaces)
        onRecord?(KeyCombo(keyCode: UInt32(event.keyCode), modifiers: mods,
                           key: (key?.isEmpty ?? true) ? nil : key))
        window?.makeFirstResponder(nil)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Take ⌘-combos while recording instead of letting menus handle them.
        if isRecording { keyDown(with: event); return true }
        return super.performKeyEquivalent(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 5, yRadius: 5)
        (isRecording ? NSColor.controlAccentColor.withAlphaComponent(0.12) : NSColor.controlBackgroundColor).setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.stroke()
        let text = isRecording ? "Type a shortcut…" : (combo?.displayString ?? "Click to record")
        let color: NSColor = (isRecording || combo == nil) ? .secondaryLabelColor : .labelColor
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: color]
        let size = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2), withAttributes: attrs)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? {
        "Shortcut: " + (combo?.displayString ?? "none") + (isRecording ? ". Recording." : ". Click to record.")
    }
}
