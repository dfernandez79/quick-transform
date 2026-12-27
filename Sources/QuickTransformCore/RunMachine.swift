import Foundation

/// How a result was delivered.
public enum OutputOutcome: String, Codable, Sendable, Equatable {
    case replaced
    case copied
    /// Replace was wanted but the target was not editable, was clipboard-only, or changed.
    case copiedFallback

    /// Its name in the run log.
    public var label: String {
        switch self {
        case .replaced: "Replaced"
        case .copied: "Copied"
        case .copiedFallback: "Copied (fallback)"
        }
    }
}

public enum RunPhase: Equatable, Sendable {
    case idle
    case capturing(groupSize: Int)
    case choosing
    case running
    case finishing
    case failed(message: String)
}

public enum RunEvent: Equatable, Sendable {
    case shortcut(groupSize: Int)
    case captured
    case captureFailed(String)
    case chosen
    case chooserCancelled
    case resultReady
    case runFailed(String)
    case cancel
    case outputDone(OutputOutcome)
    case outputFailed(String)
    case dismiss
    case retry
}

public enum RunEffect: Equatable, Sendable {
    case captureSelection
    case openChooser
    case startRun
    case cancelRun
    case deliverOutput
    case showRunning
    case showSuccess(OutputOutcome)
    case showError(String)
    case hidePill
    /// A shortcut fired during a run: pulse the pill ("Busy: ✕ to cancel").
    case pulseBusy
}

/// The run lifecycle (design §4.2) with the v1 one-run-at-a-time policy (§4.3).
///
/// idle → capturing → (choosing) → running → finishing → idle, plus cancel and a
/// persistent error state. An error stays until dismissed, retried, or replaced
/// by a new shortcut.
public struct RunMachine: Sendable {
    public private(set) var phase: RunPhase = .idle

    public init() {}

    public var isBusy: Bool {
        switch phase {
        case .idle, .failed: false
        default: true
        }
    }

    @discardableResult
    public mutating func handle(_ event: RunEvent) -> [RunEffect] {
        switch (phase, event) {
        case (.idle, .shortcut(let n)), (.failed, .shortcut(let n)):
            phase = .capturing(groupSize: n)
            return [.captureSelection]

        case (_, .shortcut):
            return [.pulseBusy]

        case (.capturing(let n), .captured):
            if n > 1 {
                phase = .choosing
                return [.openChooser]
            }
            phase = .running
            return [.startRun, .showRunning]

        case (.capturing, .captureFailed(let message)):
            phase = .failed(message: message)
            return [.showError(message)]

        case (.capturing, .chooserCancelled), (.choosing, .chooserCancelled):
            // Esc during capture or in the chooser: back to idle, nothing shown.
            phase = .idle
            return [.hidePill]

        case (.capturing, .chosen):
            // A buffered digit picked a command before capture reported back.
            // The coordinator only sends .chosen after .captured, so ignore.
            return []

        case (.choosing, .chosen):
            phase = .running
            return [.startRun, .showRunning]

        case (.running, .resultReady):
            phase = .finishing
            return [.deliverOutput]

        case (.running, .runFailed(let message)), (.finishing, .outputFailed(let message)):
            phase = .failed(message: message)
            return [.showError(message)]

        case (.finishing, .outputDone(let outcome)):
            phase = .idle
            return [.showSuccess(outcome)]

        case (.capturing, .cancel), (.choosing, .cancel):
            phase = .idle
            return [.hidePill]

        case (.running, .cancel):
            phase = .idle
            return [.cancelRun, .hidePill]

        case (.failed, .dismiss):
            phase = .idle
            return [.hidePill]

        case (.failed, .retry):
            phase = .running
            return [.startRun, .showRunning]

        default:
            return []
        }
    }
}
