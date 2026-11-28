import AppKit
import QuickTransformCore
import SwiftUI

@main
struct QuickTransformApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarContent().environment(delegate.model)
        } label: {
            MenuBarIcon().environment(delegate.model)
        }
        .menuBarExtraStyle(.menu)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        model.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.store.saveNow()
    }
}

struct MenuBarIcon: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if model.coordinator.isRunning {
            Image(systemName: "ellipsis.circle.fill")
                .accessibilityLabel("Quick Transform, running")
        } else if model.local.shortcutsPaused {
            Image(systemName: "pause.circle")
                .accessibilityLabel("Quick Transform, paused")
        } else {
            Image(systemName: "wand.and.sparkles")
                .accessibilityLabel("Quick Transform")
        }
    }
}

struct MenuBarContent: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let commands = model.store.commands.filter(\.enabled)
        if !model.accessibilityGranted {
            Button("Grant Accessibility Access…") { model.windows.showOnboarding() }
            Divider()
        }
        if model.coordinator.isRunning {
            Button("Cancel Current Run") { model.coordinator.cancel() }
            Divider()
        }
        Menu("Commands") {
            if commands.isEmpty { Text("No commands") }
            ForEach(commands) { command in
                Button(command.name + (command.shortcut.map { "   " + $0.displayString } ?? "")) {
                    model.coordinator.run(command)
                }
            }
        }
        Button("Copy Last Result") { model.coordinator.copyLastResult() }
            .disabled(!model.coordinator.hasLastResult)
        Button("Recent Runs…") { model.openLog(selecting: model.runLog.records.last?.id) }
        Divider()
        Button("Settings…") { model.windows.showSettings() }
            .keyboardShortcut(",")
        Toggle("Pause Shortcuts", isOn: Binding(
            get: { model.local.shortcutsPaused },
            set: { model.setPaused($0) }))
        Menu("Debug") {
            // This Mac only: never written to config.json.
            Picker("Read method", selection: Binding(
                get: { model.local.debugReadMethod }, set: { model.local.debugReadMethod = $0 })) {
                Text("From config.json").tag(ReadMethod?.none)
                Text("AX, then ⌘C").tag(ReadMethod?.some(.auto))
                Text("Always ⌘C").tag(ReadMethod?.some(.copy))
            }
            Picker("Write method", selection: Binding(
                get: { model.local.debugWriteMethod }, set: { model.local.debugWriteMethod = $0 })) {
                Text("From config.json").tag(WriteMethod?.none)
                Text("Paste (⌘V)").tag(WriteMethod?.some(.paste))
                Text("AX write").tag(WriteMethod?.some(.axWrite))
            }
            Toggle("Fake provider (2 s, uppercase)", isOn: Binding(
                get: { model.coordinator.debugFakeProvider }, set: { model.coordinator.debugFakeProvider = $0 }))
            Toggle("Force provider error", isOn: Binding(
                get: { model.coordinator.debugForceError }, set: { model.coordinator.debugForceError = $0 }))
        }
        Divider()
        Button("Quit Quick Transform") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}
