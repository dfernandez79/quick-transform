import AppKit
import Observation
import QuickTransformCore

/// A menu item that runs a closure.
@MainActor
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", checked: Bool = false, enabled: Bool = true, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
        state = checked ? .on : .off
        isEnabled = enabled
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func run() { handler() }
}

/// The menu bar icon and its menu. The menu is built each time it opens.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    /// Nil outside the .app bundle, as with `swift run`.
    private let idleIcon: NSImage? = {
        let image = NSImage(named: "MenuBarIcon")
        image?.size = NSSize(width: 20, height: 20)
        image?.isTemplate = true // macOS picks its color
        return image
    }()

    init(model: AppModel) {
        self.model = model
        super.init()
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
        updateIcon()
    }

    /// Runs again whenever something it read changes.
    private func updateIcon() {
        let (symbol, label): (String?, String) = withObservationTracking {
            if model.coordinator.isRunning { return ("ellipsis.circle.fill", "Quick Transform, running") }
            if model.local.shortcutsPaused { return ("pause.circle", "Quick Transform, paused") }
            return (nil, "Quick Transform")
        } onChange: { [weak self] in
            // Called before the new value is set, so read it a moment later.
            Task { @MainActor in self?.updateIcon() }
        }
        item.button?.image = symbol == nil && idleIcon != nil
            ? idleIcon
            : NSImage(systemSymbolName: symbol ?? "wand.and.sparkles", accessibilityDescription: label)
        item.button?.setAccessibilityLabel(label)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let model = model
        model.refreshPermissions()
        menu.removeAllItems()
        if !model.accessibilityGranted {
            menu.addItem(ActionMenuItem("Grant Accessibility Access…") { model.windows.showOnboarding(at: .accessibility) })
            menu.addItem(.separator())
        }
        if model.coordinator.isRunning {
            menu.addItem(ActionMenuItem("Cancel Run") { model.coordinator.cancel() })
            menu.addItem(.separator())
        }
        menu.addItem(ActionMenuItem("Show Commands") { model.windows.showCommands() })
        menu.addItem(ActionMenuItem("Edit Commands") { model.windows.showEditCommands() })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Copy Last Result", enabled: model.coordinator.hasLastResult) { model.coordinator.copyLastResult() })
        menu.addItem(ActionMenuItem("Recent Runs…") { model.openLog(selecting: model.runLog.records.last?.id) })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Settings…", key: ",") { model.windows.showSettings() })
        menu.addItem(ActionMenuItem("About Quick Transform") { model.windows.showAbout() })
        menu.addItem(.separator())
        // For troubleshooting: only when the menu is opened with ⌥ held.
        if NSEvent.modifierFlags.contains(.option) {
            menu.addItem(submenu("Debug", debugItems()))
            menu.addItem(.separator())
        }
        menu.addItem(ActionMenuItem("Quit Quick Transform", key: "q") { NSApp.terminate(nil) })
    }

    private func debugItems() -> [NSMenuItem] {
        let (model, local, coordinator, windows) = (model, model.local, model.coordinator, model.windows)
        let paused = local.shortcutsPaused
        // Read and write methods apply to this Mac only: never written to config.json.
        let read: [(String, ReadMethod?)] = [("From config.json", nil), ("AX, then ⌘C", .auto), ("Always ⌘C", .copy)]
        let write: [(String, WriteMethod?)] = [("From config.json", nil), ("Paste (⌘V)", .paste), ("AX write", .axWrite)]
        return [
            ActionMenuItem("Pause Shortcuts", checked: paused) { model.setPaused(!paused) },
            .separator(),
            submenu("Read Method", read.map { title, method in
                ActionMenuItem(title, checked: local.debugReadMethod == method) { local.debugReadMethod = method }
            }),
            submenu("Write Method", write.map { title, method in
                ActionMenuItem(title, checked: local.debugWriteMethod == method) { local.debugWriteMethod = method }
            }),
            ActionMenuItem("Fake Provider (2s, Uppercase)", checked: coordinator.debugFakeProvider) { coordinator.debugFakeProvider.toggle() },
            ActionMenuItem("Force Provider Error", checked: coordinator.debugForceError) { coordinator.debugForceError.toggle() },
            .separator(),
            ActionMenuItem("Show Welcome Window…") { windows.showOnboarding() },
        ]
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        menu.items = items
        item.submenu = menu
        return item
    }
}

/// An agent app never shows its main menu, but the shortcuts in it still work.
/// Without it, ⌘C, ⌘V, ⌘Z and ⌘W do nothing in the app's windows.
@MainActor
enum MainMenu {
    static func make(model: AppModel) -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            menu.items = items
            item.submenu = menu
            main.addItem(item)
        }
        add("Quick Transform", [
            ActionMenuItem("About Quick Transform") { model.windows.showAbout() },
            ActionMenuItem("Settings…", key: ",") { model.windows.showSettings() },
            item("Hide Quick Transform", #selector(NSApplication.hide(_:)), "h"),
            item("Quit Quick Transform", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("File", [item("Close", #selector(NSWindow.performClose(_:)), "w")])
        add("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Paste and Match Style", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift]),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        add("View", [
            item("Toggle Sidebar", #selector(NSSplitViewController.toggleSidebar(_:)), "s", [.command, .control]),
            item("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        add("Window", [item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")])
        return main
    }

    private static func item(_ title: String, _ action: Selector, _ key: String,
                             _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }
}
