import Foundation
import os

/// Collects what a script prints and which tools it uses, from its thread. Bounded, because a script can
/// print in a loop.
final class ScriptLog: Sendable {
    private static let limit = 100_000

    private struct State {
        var lines: [String] = []
        var size = 0
        var tools: [String] = []
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func add(_ line: String) {
        state.withLock { state in
            guard state.size < Self.limit else { return }
            let kept = String(line.prefix(Self.limit - state.size))
            state.lines.append(kept)
            state.size += kept.count + 1
            if state.size >= Self.limit { state.lines.append("… The rest was left out.") }
        }
    }

    func used(_ tool: String) {
        state.withLock { if !$0.tools.contains(tool) { $0.tools.append(tool) } }
    }

    /// Nil when none was used.
    var tools: [String]? {
        state.withLock { $0.tools.isEmpty ? nil : $0.tools }
    }

    /// Nil when nothing was printed.
    var lines: [String]? {
        state.withLock { $0.lines.isEmpty ? nil : $0.lines }
    }
}
