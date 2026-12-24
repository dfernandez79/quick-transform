import Foundation

/// Inputs to the chooser, already decoded from raw key events by the app's
/// event tap. Modifiers are ignored: `⌃⌥⇧⌘2` and a bare `2` are the same digit.
public enum ChooserInput: Equatable, Sendable {
    case digit(Int)          // 1–9
    case up
    case down
    case confirm             // Return / Enter
    case escape
    case otherKey            // any key that is not a chooser key
    case clickRow(Int)       // 0-based
    case clickOutside
    /// Selection capture finished; buffered keys can now be applied.
    case captureFinished
    /// The ~150 ms fast-path window has passed without a decision.
    case fastPathElapsed
    /// The safety timeout fired, or the system disabled the event tap.
    case abort
}

public enum ChooserEffect: Equatable, Sendable {
    case show(highlighted: Int)
    case highlight(Int)
    case run(index: Int)
    case cancel
}

/// What the event tap should do with the event that produced the input.
public enum ChooserDisposition: Equatable, Sendable {
    case consume
    case passThrough
}

public struct ChooserOutput: Equatable, Sendable {
    public var disposition: ChooserDisposition
    public var effects: [ChooserEffect]
}

/// The keyboard logic of the command chooser (design §3.2, §6.2) as a pure
/// state machine. The app owns the panel, timers and event tap; this decides.
///
/// Keys that arrive before capture finishes are consumed and buffered, then
/// replayed on `captureFinished`. That is what lets `shortcut` → `2` run the
/// second command without the chooser ever being drawn.
public struct ChooserMachine: Sendable {
    public enum Phase: Equatable, Sendable {
        /// Selection is being captured. Chooser keys are buffered.
        case capturing
        /// Capture is done but the fast-path window is still open; the panel is hidden.
        case armed
        /// The panel is on screen.
        case visible
        case finished
    }

    public let count: Int
    public private(set) var phase: Phase = .capturing
    public private(set) var highlighted = 0
    private var buffer: [ChooserInput] = []
    private var fastPathOver = false

    public init(count: Int) {
        precondition(count > 0, "A chooser needs at least one command")
        self.count = count
    }

    public var isFinished: Bool { phase == .finished }

    /// Number of rows that get a digit.
    public var digitRows: Int { min(count, 9) }

    public mutating func handle(_ input: ChooserInput) -> ChooserOutput {
        switch phase {
        case .finished:
            return ChooserOutput(disposition: .passThrough, effects: [])

        case .capturing:
            switch input {
            case .captureFinished:
                phase = .armed
                var effects: [ChooserEffect] = []
                let pending = buffer
                buffer = []
                for item in pending {
                    effects += handle(item).effects
                    if phase == .finished { return ChooserOutput(disposition: .consume, effects: effects) }
                }
                if fastPathOver, phase == .armed {
                    effects += show()
                }
                return ChooserOutput(disposition: .consume, effects: effects)
            case .fastPathElapsed:
                fastPathOver = true
                return ChooserOutput(disposition: .consume, effects: [])
            case .otherKey, .clickOutside, .abort:
                return finish(.cancel, disposition: input == .abort ? .consume : .passThrough)
            case .escape:
                return finish(.cancel, disposition: .consume)
            case .digit, .up, .down, .confirm, .clickRow:
                buffer.append(input)
                return ChooserOutput(disposition: .consume, effects: [])
            }

        case .armed, .visible:
            switch input {
            case .captureFinished:
                return ChooserOutput(disposition: .consume, effects: [])
            case .fastPathElapsed:
                fastPathOver = true
                return ChooserOutput(disposition: .consume, effects: phase == .armed ? show() : [])
            case .digit(let n):
                guard (1...digitRows).contains(n) else {
                    // An out-of-range digit is still a chooser key; swallow it.
                    return ChooserOutput(disposition: .consume, effects: [])
                }
                return finish(.run(index: n - 1), disposition: .consume)
            case .up:
                return move(by: -1)
            case .down:
                return move(by: 1)
            case .confirm:
                return finish(.run(index: highlighted), disposition: .consume)
            case .clickRow(let row):
                guard (0..<count).contains(row) else { return ChooserOutput(disposition: .consume, effects: []) }
                return finish(.run(index: row), disposition: .consume)
            case .escape:
                return finish(.cancel, disposition: .consume)
            case .otherKey, .clickOutside:
                return finish(.cancel, disposition: .passThrough)
            case .abort:
                return finish(.cancel, disposition: .consume)
            }
        }
    }

    private mutating func show() -> [ChooserEffect] {
        phase = .visible
        return [.show(highlighted: highlighted)]
    }

    private mutating func move(by delta: Int) -> ChooserOutput {
        highlighted = ((highlighted + delta) % count + count) % count
        var effects: [ChooserEffect] = []
        // Arrows mean the user wants to see the list, even inside the fast-path window.
        if phase == .armed { effects += show() } else { effects.append(.highlight(highlighted)) }
        return ChooserOutput(disposition: .consume, effects: effects)
    }

    private mutating func finish(_ effect: ChooserEffect, disposition: ChooserDisposition) -> ChooserOutput {
        phase = .finished
        buffer = []
        return ChooserOutput(disposition: disposition, effects: [effect])
    }
}
