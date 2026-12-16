import Foundation
import RafuCore

/// The `grok` process in a terminal's foreground and the terminal's view
/// generation at the moment Rafu read it.
nonisolated struct GrokForegroundTarget: Equatable, Sendable {
    let processID: Int32
    let generation: Int
}

/// The protocol route of the fixed Grok Build line: the terminal side
/// (steps 1, 6 and 9) around `GrokDaemonDelivery` (steps 2 to 8). See the
/// decision record about the Grok Build reminder through its private local
/// interface (ADR 0063). The typed line stays the fallback; the nudge
/// decides on it from the outcome.
enum GrokProtocolRoute {
    /// The live delivery: the resolved home, `proc_name` and `proc_pidpath`,
    /// and the in-process open-files reader.
    nonisolated static func liveDelivery() -> GrokDaemonDelivery {
        GrokDaemonDelivery(
            home: GrokHome.resolved(),
            describe: { processID in
                DarwinTerminalProcessInspector().describe(processID: processID).map {
                    GrokProcessIdentity(name: $0.name, executablePath: $0.executablePath)
                }
            },
            openPaths: { ProcessOpenFiles.paths(processID: $0) })
    }

    /// Sends `line` to the Grok Build session of `controller`'s terminal.
    static func send(
        _ line: String, controller: WorkspaceTerminalController,
        delivery: GrokDaemonDelivery = liveDelivery()
    ) async -> GrokProtocolOutcome {
        // Step 1.
        guard let target = controller.grokForegroundTarget() else {
            return .unavailable("no-target")
        }
        let outcome = await delivery.deliver(
            text: line, processID: target.processID,
            recheck: { [weak controller] in controller?.grokForegroundTarget() == target })
        // Step 9: a restarted terminal is not the one Rafu checked.
        return settle(outcome, sameGeneration: controller.generation == target.generation)
    }

    /// The outcome after step 9. A send to a terminal that restarted
    /// meanwhile is uncertain for the terminal now in that place.
    nonisolated static func settle(_ outcome: GrokProtocolOutcome, sameGeneration: Bool)
        -> GrokProtocolOutcome
    {
        guard !sameGeneration else { return outcome }
        switch outcome {
        case .sent, .uncertain: return .uncertain("target-changed")
        case .unavailable: return .unavailable("target-changed")
        }
    }
}
