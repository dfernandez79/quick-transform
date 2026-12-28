import Foundation
import Observation
import os
import QuickTransformCore

let log = Logger(subsystem: "com.diegoux.quicktransform", category: "run")

/// The last 200 runs, in memory and in runs.jsonl (design §11).
@MainActor
@Observable
final class RunLog {
    private(set) var records: [RunRecord]
    @ObservationIgnored let store: RunLogStore
    @ObservationIgnored var keepFullText: () -> Bool = { false }

    init(store: RunLogStore = .default) {
        self.store = store
        records = store.load()
    }

    func upsert(_ record: RunRecord) {
        if let i = records.firstIndex(where: { $0.id == record.id }) {
            records[i] = record
        } else {
            records.append(record)
            if records.count > store.limit { records.removeFirst(records.count - store.limit) }
        }
        if record.finishedAt != nil { persist() }
    }

    func record(_ id: UUID?) -> RunRecord? {
        guard let id else { return nil }
        return records.first { $0.id == id }
    }

    func clear() {
        records = []
        persist()
    }

    private func persist() {
        do { try store.save(records, keepText: keepFullText()) }
        catch { log.error("Could not save run log: \(error.localizedDescription, privacy: .public)") }
    }
}
