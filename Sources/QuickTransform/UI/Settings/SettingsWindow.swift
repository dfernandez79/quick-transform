import AppKit
import SwiftUI

enum SettingsPage: Int, CaseIterable {
    case general, providers, behavior, apps

    var title: String {
        switch self {
        case .general: "General"
        case .providers: "Providers"
        case .behavior: "Behavior"
        case .apps: "Apps"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .providers: "cpu"
        case .behavior: "slider.horizontal.3"
        case .apps: "square.grid.2x2"
        }
    }

    @MainActor @ViewBuilder var content: some View {
        switch self {
        case .general: GeneralPage()
        case .providers: ProvidersPage()
        case .behavior: BehaviorPage()
        case .apps: AppsPage()
        }
    }
}

/// The standard macOS settings window: a toolbar of icons, the page's name as the
/// title, and a height that fits the page. AppKit has this style. SwiftUI only has
/// it in the `Settings` scene, which a menu bar app can't open reliably.
@MainActor
final class SettingsTabController: NSTabViewController {
    static let width: CGFloat = 580

    static func makeWindow(model: AppModel) -> NSWindow {
        let tabs = SettingsTabController()
        tabs.tabStyle = .toolbar
        tabs.transitionOptions = []
        for page in SettingsPage.allCases {
            let root = page.content
                .formStyle(.columns)
                .clipShape(Rectangle().inset(by: -4)) // cuts the dividers at the margin, with room for focus rings
                .padding(.horizontal, 32)
                .padding(.vertical, 24)
                .frame(width: width)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxHeight: .infinity, alignment: .top) // stays at the top while the window resizes
                .environment(model)
            let host = NSHostingController(rootView: root)
            host.sizingOptions = [.preferredContentSize]
            host.title = page.title
            let item = NSTabViewItem(viewController: host)
            item.label = page.title
            item.image = NSImage(systemSymbolName: page.symbol, accessibilityDescription: page.title)
            tabs.addTabViewItem(item)
        }
        // Like other settings windows, it can't be resized or minimized.
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentViewController = tabs
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        tabs.fitWindow(animated: false)
        window.center()
        return window
    }

    func show(_ page: SettingsPage) { selectedTabViewItemIndex = page.rawValue }

    override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
        super.tabView(tabView, didSelect: item)
        fitWindow(animated: true)
    }

    /// A page can grow, for example when the key is verified.
    override func preferredContentSizeDidChange(for viewController: NSViewController) {
        guard tabViewItems.indices.contains(selectedTabViewItemIndex),
              tabViewItems[selectedTabViewItemIndex].viewController === viewController else { return }
        fitWindow(animated: true)
    }

    private func fitWindow(animated: Bool) {
        guard let window = viewIfLoaded?.window, tabViewItems.indices.contains(selectedTabViewItemIndex),
              let page = tabViewItems[selectedTabViewItemIndex].viewController else { return }
        window.title = page.title ?? ""
        let height = page.view.fittingSize.height
        guard height > 0 else { return }
        // The title bar stays in place and the bottom edge moves.
        var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: Self.width, height: height))
        frame.origin = NSPoint(x: window.frame.midX - frame.width / 2, y: window.frame.maxY - frame.height)
        guard frame != window.frame else { return }
        if animated, window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                window.animator().setFrame(frame, display: true)
            }
        } else {
            window.setFrame(frame, display: true)
        }
    }
}
