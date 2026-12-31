import Foundation
import OSLog
import RafuCore

/// Settings ▸ Ensemble: "Confirm Rafu's development-channel prompt automatically".
/// A plain preference; default on, effective only while the board's Agent
/// control is Allow.
nonisolated enum CanvasChannelPromptPreference {
    static let key = "ensemble.confirmChannelPrompt"

    static func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }
}

/// Settings ▸ Ensemble: "Trust the folder automatically when Rafu starts
/// Antigravity". Default on (user decision, 2026-11-29). Effective for an
/// Agent Terminal tab, and on a board only while its Agent control is Allow.
nonisolated enum AntigravityFolderTrustPreference {
    static let key = "agents.antigravity.trustFolder"

    static func isOn(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: key) as? Bool ?? true
    }
}

/// One dialog the confirmer can answer: its gate, matcher, notices and log name.
struct CanvasPromptKind {
    /// Names the dialog in log lines. States only, never terminal content.
    let logName: String
    let taskName: String
    /// The gate. `mode` is `nil` when the terminal is not on a board.
    let eligible:
        @MainActor (_ mode: CanvasAgentControlMode?, _ settingOn: Bool, _ launched: Bool)
            -> Bool
    let matches: @Sendable ([String]) -> Bool
    let keepsWaiting: @Sendable ([String]) -> Bool
    /// The program shows its prompt, so the dialog does not come any more.
    var isReady: @Sendable ([String]) -> Bool = { _ in false }
    let confirmedNotice: String
    let unconfirmedNotice: String

    /// Claude Code's "Loading development channels" dialog for server:rafu. A
    /// terminal with no board reads as Off.
    static let claudeChannel = CanvasPromptKind(
        logName: "Channel prompt",
        taskName: "Watch for Claude's development-channel prompt",
        eligible: { mode, settingOn, launched in
            CanvasChannelPrompt.mayConfirm(
                mode: mode ?? .off, settingOn: settingOn, launchedByRafu: launched)
        },
        matches: CanvasChannelPrompt.matches,
        keepsWaiting: CanvasChannelPrompt.isFolderTrust,
        isReady: ClaudePromptScreen.showsInputBox,
        confirmedNotice: CanvasChannelPrompt.confirmedNotice,
        unconfirmedNotice: CanvasChannelPrompt.unconfirmedNotice)

    /// The `agy` folder-trust dialog. A terminal with no board (an Agent
    /// Terminal tab) may be answered; on a board only in Allow.
    static let antigravityTrust = CanvasPromptKind(
        logName: "Antigravity trust prompt",
        taskName: "Watch for Antigravity's folder-trust prompt",
        eligible: { mode, settingOn, launched in
            AntigravityTrustPrompt.mayConfirm(
                settingOn: settingOn, launchedByRafu: launched, boardMode: mode)
        },
        matches: AntigravityTrustPrompt.matches,
        keepsWaiting: { _ in false },
        isReady: AntigravityPromptScreen.showsIdlePrompt,
        confirmedNotice: AntigravityTrustPrompt.confirmedNotice,
        unconfirmedNotice: AntigravityTrustPrompt.unconfirmedNotice)
}

/// Answers Claude Code's "Loading development channels" dialog for Rafu's own
/// channel, once per launch (ADR 0026), and, with the same bounds, the `agy`
/// folder-trust dialog for an `agy` that Rafu started (`CanvasPromptKind`).
///
/// The launch record is the trigger: `CanvasLiveBridge` calls `recordLaunch`
/// only when Rafu's own `claude` launcher announces a start with the Rafu
/// channel flag over the terminal's private token. Nothing here starts from
/// terminal output. From that moment one task samples the terminal's visible
/// rows at most four times a second for at most 60 s, sends one Return when
/// `CanvasChannelPrompt.matches` sees the exact dialog, and ends. The watch
/// also ends when the prompt of the program stays for one second: until the end
/// of the watch, a message of the chat is held. No timer runs
/// outside that window. It never logs or keeps terminal content: the log says
/// only whether the watch started, which gate held it back, and why it ended.
@MainActor
final class CanvasChannelPromptConfirmer {
    static let shared = CanvasChannelPromptConfirmer()
    private static let logger = Logger(
        subsystem: "dev.vatsalsaglani.rafu", category: "ChannelPrompt")

    /// Everything the watch needs from one terminal and its board.
    struct Hooks {
        /// The board's Agent control, or `nil` when the terminal is not on a board.
        var mode: @MainActor () -> CanvasAgentControlMode?
        var settingOn: @MainActor () -> Bool
        /// The visible rows, or `nil` when the terminal has no view mounted.
        var read: @MainActor () -> [String]?
        var sendReturn: @MainActor () -> Bool
        var notice: @MainActor (_ message: String, _ tone: CanvasBoardNotice.Tone) -> Void
        /// Which dialog this launch watches for.
        var kind: CanvasPromptKind = .claudeChannel
    }

    /// How one terminal is read and answered.
    struct TerminalIO {
        var read: @MainActor () -> [String]?
        var sendReturn: @MainActor () -> Bool
    }

    typealias Sleep = @MainActor (Duration) async -> Void

    private let now: @MainActor () -> TimeInterval
    private let sleep: Sleep
    /// Terminals whose current Claude Rafu launched with its channel flag and
    /// whose watch has not ended.
    private var launched: Set<UUID> = []
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var launchCounts: [UUID: Int] = [:]

    init(
        now: @escaping @MainActor () -> TimeInterval = { Date.timeIntervalSinceReferenceDate },
        sleep: @escaping Sleep = { try? await Task.sleep(for: $0) }
    ) {
        self.now = now
        self.sleep = sleep
    }

    func isWatching(_ controllerID: UUID) -> Bool { launched.contains(controllerID) }

    /// Changes with each recorded launch in the terminal, also after its watch.
    func launchCount(_ controllerID: UUID) -> Int { launchCounts[controllerID] ?? 0 }

    /// The last rows that have text. In a tall terminal a dialog can be at the
    /// top, with only blank rows below it.
    nonisolated static func tail(_ rows: [String]) -> [String] {
        let end =
            rows.lastIndex { $0.contains { $0 != "\u{0}" && !$0.isWhitespace } }.map { $0 + 1 } ?? 0
        return rows[..<end].suffix(40)
    }

    /// The last visible rows of a terminal, or `nil` when it has no view.
    static func rows(of controller: WorkspaceTerminalController?) -> [String]? {
        controller?.recentOutputLines(maxLines: 1_000, fullViewport: true).map(tail)
    }

    /// A new launch replaces the watch of an earlier launch in the same terminal.
    ///
    /// The watch starts whatever the gates say, because the user may switch the
    /// board to Allow after the start (the dialog waits for them, and a watch
    /// that never started could not answer it). While a gate is closed the watch
    /// reads nothing from the terminal and looks again once a second, so Off and
    /// Ask boards and a switched-off setting never have their rows read. The
    /// window still ends 60 s after the launch.
    func recordLaunch(controllerID: UUID, hooks: Hooks) {
        end(controllerID)
        launched.insert(controllerID)
        launchCounts[controllerID, default: 0] += 1
        let mode = hooks.mode()
        let settingOn = hooks.settingOn()
        let kind = hooks.kind
        Self.logger.notice(
            "\(kind.logName, privacy: .public) watch started: agent control \(mode?.rawValue ?? "no board", privacy: .public), setting \(settingOn ? "on" : "off", privacy: .public)"
        )
        tasks[controllerID] = Task(name: kind.taskName) {
            [weak self] in
            await self?.watch(controllerID: controllerID, hooks: hooks)
        }
    }

    /// The launcher announced a start that Rafu refused to record (a Claude
    /// client is still bound in the terminal). States only.
    func noteLaunchRefused() {
        Self.logger.notice(
            "Channel prompt launch not recorded: another Claude client is still bound in this terminal"
        )
    }

    /// Test seam: returns when the terminal's watch has ended.
    func finishedWatching(_ controllerID: UUID) async {
        await tasks[controllerID]?.value
    }

    /// The terminal closed or ended its process.
    func cancel(controllerID: UUID) { end(controllerID) }

    private func end(_ controllerID: UUID) {
        tasks.removeValue(forKey: controllerID)?.cancel()
        launched.remove(controllerID)
    }

    /// The sampling loop. `internal` so a test drives it with a fake clock.
    func watch(controllerID: UUID, hooks: Hooks) async {
        defer {
            if !Task.isCancelled { end(controllerID) }
        }
        let kind = hooks.kind
        var watch = CanvasChannelPromptWatch(
            startedAt: now(), matches: kind.matches, keepsWaiting: kind.keepsWaiting,
            isReady: kind.isReady)
        var sawView = false
        var returnRefused = false
        while !Task.isCancelled {
            let eligible = kind.eligible(
                hooks.mode(), hooks.settingOn(), launched.contains(controllerID))
            // The rows are read only while the gates hold, or to see the result
            // of the one Return already sent.
            let lines = eligible || watch.hasSentReturn ? hooks.read() : nil
            if lines != nil { sawView = true }
            var action = watch.advance(now: now(), lines: lines, eligible: eligible)
            if action == .sendReturn, !hooks.sendReturn() {
                returnRefused = true
                action = watch.returnFailed()
            }
            switch action {
            case .wait, .sendReturn:
                break
            case .confirmed:
                hooks.notice(kind.confirmedNotice, .info)
            case .couldNotConfirm:
                hooks.notice(kind.unconfirmedNotice, .warn)
            case .stop:
                break
            }
            if watch.isFinished {
                Self.logEnd(
                    action, kind: kind, eligible: eligible, sentReturn: watch.hasSentReturn,
                    returnRefused: returnRefused, sawView: sawView, isReady: watch.endedAtPrompt)
                return
            }
            let interval =
                eligible || watch.hasSentReturn
                ? CanvasChannelPromptWatch.sampleInterval : CanvasChannelPromptWatch.idleInterval
            await sleep(.milliseconds(Int(interval * 1000)))
        }
        Self.logger.notice("\(kind.logName, privacy: .public) watch ended: cancelled")
    }

    /// Why the watch ended. States only, never terminal content.
    private static func logEnd(
        _ action: CanvasChannelPromptWatch.Action, kind: CanvasPromptKind, eligible: Bool,
        sentReturn: Bool,
        returnRefused: Bool, sawView: Bool, isReady: Bool
    ) {
        let reason: String
        switch action {
        case .confirmed: reason = "confirmed"
        case .couldNotConfirm:
            reason = returnRefused ? "could not confirm: Return refused" : "could not confirm"
        case .wait, .sendReturn, .stop:
            if sentReturn {
                reason = "no view after the Return"
            } else if isReady {
                reason = "the program shows its prompt"
            } else if !sawView, !eligible {
                reason = "window elapsed, gate closed"
            } else if !sawView {
                reason = "window elapsed, no view"
            } else {
                reason = "window elapsed, dialog never matched"
            }
        }
        logger.notice(
            "\(kind.logName, privacy: .public) watch ended: \(reason, privacy: .public)")
    }
}
