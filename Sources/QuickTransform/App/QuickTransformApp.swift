import AppKit
import QuickTransformCore

/// AppKit's life cycle instead of a SwiftUI `App`: SwiftUI alone takes several
/// megabytes, and the app is idle in the menu bar almost all the time. SwiftUI
/// loads when the pill, the chooser or a window is first shown.
@main
@MainActor
enum QuickTransformApp {
    private static let delegate = AppDelegate()

    static func main() {
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var statusMenu: StatusMenu?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.make(model: model)
        statusMenu = StatusMenu(model: model)
        model.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.store.saveNow()
        ScriptShell.stopAll()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}
