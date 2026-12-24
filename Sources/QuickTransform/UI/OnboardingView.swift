import QuickTransformCore
import SwiftUI

/// First-run onboarding (plan Phase 8): permissions, an optional key, a first try.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    let close: () -> Void
    @State private var key = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(systemName: "wand.and.sparkles").font(.system(size: 34)).foregroundStyle(.tint)
                VStack(alignment: .leading) {
                    Text("Quick Transform").font(.title.bold())
                    Text("Select text in any app, press a shortcut, and get it back transformed.")
                        .foregroundStyle(.secondary)
                }
            }

            step(1, "Allow Accessibility", done: model.accessibilityGranted) {
                Text("Quick Transform reads the selected text, and pastes the result back, through macOS Accessibility. Nothing is monitored outside a run.")
                    .fixedSize(horizontal: false, vertical: true)
                if !model.accessibilityGranted {
                    HStack {
                        Button("Open System Settings") {
                            Permissions.requestAccessibility()
                            Permissions.openAccessibilitySettings()
                        }
                        .buttonStyle(.borderedProminent)
                        ProgressView().controlSize(.small)
                        Text("Waiting for access…").foregroundStyle(.secondary).font(.caption)
                    }
                }
            }

            step(2, "Add an OpenRouter key (optional)", done: model.hasOpenRouterKey) {
                Text("The starter commands run on device with Apple Intelligence. Add a key to use OpenRouter models; text sent there leaves this Mac.")
                    .fixedSize(horizontal: false, vertical: true)
                if !model.hasOpenRouterKey {
                    HStack {
                        SecureField("sk-or-…", text: $key).frame(maxWidth: 260)
                        Button("Save") { model.saveOpenRouterKey(key); key = "" }
                            .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }

            step(3, "Try it", done: false) {
                HStack(spacing: 6) {
                    Text("Select some text in TextEdit or Notes and press")
                    if let combo = model.store.commands.compactMap(\.shortcut).first {
                        KeycapsView(combo: combo)
                        if combo.modifiers == .hyper { Text("(✦ is ⌃⌥⇧⌘)").foregroundStyle(.secondary) }
                    } else {
                        Text("your shortcut.")
                    }
                }
                Text("Pick a command with its number, or with ↑ ↓ and Return. Show Commands in the menu bar lists them all.")
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()
            HStack {
                Button("Open Settings") { model.windows.showSettings(.providers) }
                Spacer()
                Button("Done") {
                    UserDefaults.standard.set(true, forKey: "onboardingDone")
                    close()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 560, height: 520)
    }

    private func step(_ n: Int, _ title: String, done: Bool, @ViewBuilder content: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(done ? Color.green : Color.secondary.opacity(0.2)).frame(width: 26, height: 26)
                if done { Image(systemName: "checkmark").foregroundStyle(.white).font(.caption.bold()) }
                else { Text("\(n)").font(.callout.bold()) }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                content()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Step \(n): \(title)\(done ? ", done" : "")")
    }
}
