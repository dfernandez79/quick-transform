import QuickTransformCore
import SwiftUI

struct AboutView: View {
    static let size = CGSize(width: 340, height: 360)

    private let info = AppInfo(info: Bundle.main.infoDictionary ?? [:])

    var body: some View {
        VStack(spacing: 16) {
            AppIcon(size: 112).accessibilityHidden(true)
            VStack(spacing: 6) {
                Text("Quick Transform")
                    .font(.system(size: 22, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Version \(info.description)")
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            HStack {
                Button("Report an Issue…") { NSWorkspace.shared.open(info.newIssueURL(macOS: Self.macOS)) }
                Button("View on GitHub") { NSWorkspace.shared.open(AppInfo.repository) }
            }
            if let copyright = Bundle.main.infoDictionary?["NSHumanReadableCopyright"] as? String {
                Text(copyright)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 24)
        .padding(.top, 12) // the title bar, which the content runs under
        .frame(width: Self.size.width, height: Self.size.height)
    }

    /// Such as "27.3.1 (26C91)".
    private static var macOS: String {
        ProcessInfo.processInfo.operatingSystemVersionString
            .replacingOccurrences(of: "Version ", with: "")
            .replacingOccurrences(of: "Build ", with: "")
    }
}

/// macOS gives an app only the light version of its icon, so the dark one is a
/// file made by scripts/bundle.sh. It has no margin, unlike the app's icon.
struct AppIcon: View {
    let size: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if colorScheme == .dark, let dark = NSImage(named: "AppIconDark") {
            Image(nsImage: dark).resizable().frame(width: size * 13 / 16, height: size * 13 / 16).padding(size * 3 / 32)
        } else {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: size, height: size)
        }
    }
}
