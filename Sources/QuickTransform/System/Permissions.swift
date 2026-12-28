import AppKit
import ApplicationServices

/// macOS's permission to read and change other apps (design §8.1).
@MainActor
enum Permissions {
    enum Access { case none, someApps, allApps }

    /// From macOS 27.3 the user can allow only some apps. Which ones can't be listed.
    static var canChooseApps: Bool {
        if #available(macOS 27.3, *) { true } else { false }
    }

    static var access: Access {
        // On 27.3 this is already true with a single app allowed.
        guard AXIsProcessTrusted() else { return .none }
        if #available(macOS 27.3, *) {
            return check(kAXTrustedCheckTargetAllApplications) ? .allApps : .someApps
        }
        return .allApps
    }

    /// Whether the user allowed the app, without asking macOS to do anything.
    static func isAllowed(_ bundleID: String?) -> Bool {
        guard #available(macOS 27.3, *) else { return AXIsProcessTrusted() }
        return check(bundleID as CFString? ?? kAXTrustedCheckTargetAllApplications)
    }

    /// Whether macOS refuses to let us use the app. It tries for real, because with
    /// "Ask First" macOS only asks the user when something tries.
    static func isRefused(by app: AXUIElement) -> Bool {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(app, kAXRoleAttribute as CFString, &value) == .apiDisabled && access != .allApps
    }

    /// Asks for access, to one app if given, and opens the settings. On macOS 27.3
    /// asking shows no dialog, it only lists the app there as a recent request.
    static func request(for bundleID: String? = nil) {
        var options: [CFString: Any] = ["AXTrustedCheckOptionPrompt" as CFString: true]
        if #available(macOS 27.3, *), let bundleID { options[kAXTrustedCheckOptionTargetBundleIdentifier] = bundleID }
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        openSettings()
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @available(macOS 27.3, *)
    private static func check(_ target: CFString) -> Bool {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionTargetBundleIdentifier: target] as CFDictionary)
    }
}
