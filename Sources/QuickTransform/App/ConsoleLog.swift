import Foundation
import os

/// Collects what a script prints, from its thread. Bounded, because a script can
/// print in a loop.
final class ConsoleLog: Sendable {
    private static let limit = 100_000

    private struct State {
        var lines: [String] = []
        var size = 0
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

    /// Nil when nothing was printed.
    var lines: [String]? {
        state.withLock { $0.lines.isEmpty ? nil : $0.lines }
    }
}
