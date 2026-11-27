import QuickTransformCore
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("Commands", systemImage: "list.bullet.rectangle") { CommandsTab() }
            Tab("Providers", systemImage: "cpu") { ProvidersTab() }
            Tab("Behavior", systemImage: "slider.horizontal.3") { BehaviorTab() }
            Tab("General", systemImage: "gearshape") { GeneralTab() }
        }
        .frame(minWidth: 820, minHeight: 540)
    }
}

/// "On device" / "Sends text to OpenRouter (model X)" (design §11).
struct PrivacyBadge: View {
    let command: Command

    var body: some View {
        switch command.action {
        case .prompt(let p) where p.provider == .appleOnDevice:
            Label("On device", systemImage: "lock.laptopcomputer")
                .foregroundStyle(.green)
        case .prompt(let p):
            Label("Sends text to OpenRouter" + (p.model.isEmpty ? "" : " (\(p.model))"), systemImage: "network")
                .foregroundStyle(.orange)
        case .shell:
            Label("Shell (not supported yet)", systemImage: "terminal")
                .foregroundStyle(.secondary)
        }
    }
}
