import AppKit
import SwiftUI

/// A borderless panel that never becomes key or main, so the target app keeps
/// focus and its selection (design §3.3, §6.2).
final class NonActivatingPanel: NSPanel {
    init(contentRect: NSRect = NSRect(x: 0, y: 0, width: 10, height: 10)) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Hosting view that takes the first click without activating the app, and
/// reports hover even while another app is active.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    var onHover: ((Bool) -> Void)?
    private var area: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(a)
        area = a
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

@MainActor
enum ScreenPlacement {
    /// The screen holding the focused window, approximated by the caret or the mouse.
    static func screen(containing point: CGPoint?) -> NSScreen {
        let p = point ?? NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// Keeps a frame inside the screen's visible area.
    static func clamp(_ frame: NSRect, to screen: NSScreen) -> NSRect {
        let v = screen.visibleFrame
        var f = frame
        f.origin.x = min(max(f.minX, v.minX + 4), v.maxX - f.width - 4)
        f.origin.y = min(max(f.minY, v.minY + 4), v.maxY - f.height - 4)
        return f
    }
}
