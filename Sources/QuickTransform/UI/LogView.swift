import QuickTransformCore
import SwiftUI

struct LogView: View {
    @Environment(AppModel.self) private var model
    @Bindable var selection: LogSelection

    var body: some View {
        let records = model.runLog.records.reversed()
        HSplitView {
            List(selection: $selection.selected) {
                ForEach(records) { r in
                    HStack {
                        statusIcon(r)
                        VStack(alignment: .leading) {
                            Text(r.commandName)
                            Text(r.startedAt.formatted(date: .abbreviated, time: .standard))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .tag(r.id)
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(minWidth: 220, idealWidth: 260, maxWidth: 340)
            .overlay { if model.runLog.records.isEmpty { Text("No runs yet").foregroundStyle(.secondary) } }

            Group {
                if let record = model.runLog.record(selection.selected) {
                    RecordDetail(record: record)
                } else {
                    ContentUnavailableView("Select a run", systemImage: "list.bullet.rectangle")
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            Button("Clear Log", role: .destructive) { model.runLog.clear() }
        }
    }

    @ViewBuilder private func statusIcon(_ r: RunRecord) -> some View {
        if r.errorMessage != nil {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).accessibilityLabel("Failed")
        } else if r.cancelled {
            Image(systemName: "xmark.circle").foregroundStyle(.secondary).accessibilityLabel("Cancelled")
        } else if r.finishedAt == nil {
            ProgressView().controlSize(.small)
        } else {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Succeeded")
        }
    }
}

private struct RecordDetail: View {
    let record: RunRecord

    var body: some View {
        Form {
            Section("Run") {
                row("Command", record.commandName)
                row("Started", record.startedAt.formatted(date: .abbreviated, time: .standard))
                if let d = record.duration { row("Duration", String(format: "%.2f s", d)) }
                if let c = record.capturedAt { row("Captured after", String(format: "%.0f ms", c.timeIntervalSince(record.startedAt) * 1000)) }
                row("Status", status)
            }
            Section("Target") {
                row("App", record.targetBundleID ?? "—")
                row("PID", record.targetPID.map(String.init) ?? "—")
                row("Captured with", record.captureMethod?.rawValue ?? "—")
                row("Input length", "\(record.inputLength) characters")
            }
            if let provider = record.provider {
                Section("Provider") {
                    row("Provider", provider.rawValue)
                    if let m = record.model { row("Model", m) }
                    if let e = record.effort { row("Effort", e.rawValue) }
                }
            }
            Section("Output") {
                row("Delivered by", record.outputMethod?.rawValue ?? "—")
                row("Outcome", record.outcome?.rawValue ?? "—")
                if let n = record.outputLength { row("Output length", "\(n)") }
            }
            if let message = record.errorMessage {
                Section("Error") {
                    Text(message).foregroundStyle(.red).textSelection(.enabled)
                    if let detail = record.errorDetail, detail != message {
                        Text(detail).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    }
                }
            }
            if record.tools != nil || record.console != nil {
                Section("Script") {
                    if let tools = record.tools { row("Tools used", tools.joined(separator: ", ")) }
                    if let console = record.console {
                        Text(console.joined(separator: "\n")).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            if record.inputText != nil || record.outputText != nil {
                Section("Text (debug)") {
                    if let t = record.inputText { Text(t).textSelection(.enabled) }
                    if let t = record.outputText { Text(t).textSelection(.enabled).foregroundStyle(.secondary) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var status: String {
        if record.errorMessage != nil { return "Failed" }
        if record.cancelled { return "Cancelled" }
        if record.finishedAt == nil { return "Running" }
        return "Succeeded"
    }

    private func row(_ label: String, _ value: String) -> some View {
        LabeledContent(label) { Text(value).textSelection(.enabled) }
    }
}
