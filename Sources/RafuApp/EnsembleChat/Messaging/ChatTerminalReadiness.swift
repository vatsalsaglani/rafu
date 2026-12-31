import Foundation
import RafuCore

/// Tells whether a terminal can take a line for its agent. When it is not
/// sure, the answer is never `ready`: a typed line ends with Return, which
/// runs it in a shell or answers a question.
@MainActor
final class ChatTerminalReadiness {
    enum State: Equatable {
        case ready
        /// The agent runs, and nothing shows that it takes input yet.
        case starting
        /// The agent shows a question at its start, which Rafu cannot answer.
        case question
        case stopped
        /// The terminal is at a shell prompt, which would run the text as a command.
        case noAgent
        /// The agent shows a question.
        case approval
    }

    /// What the visible rows of a Claude Code terminal show.
    enum Screen: Equatable {
        /// Claude takes a line (`ClaudePromptScreen`).
        case inputBox
        /// The channel warning, or the question about the folder.
        case startQuestion
        /// Not known: Claude loads, or shows another question.
        case other

        init(_ rows: [String]) {
            if CanvasChannelPrompt.matches(rows) || CanvasChannelPrompt.isFolderTrust(rows) {
                self = .startQuestion
            } else {
                self = ClaudePromptScreen.showsInputBox(rows) ? .inputBox : .other
            }
        }
    }

    /// What Rafu knows about one terminal now.
    struct Facts {
        var isLive = true
        var isShellInFront = false
        var runsAgent = true
        var asks = false
        /// Rafu watches for a start question of this launch.
        var isWatched = false
        /// The program itself told Rafu that it is past its start.
        var hasStartSign = false
        /// The program is one that can give such a sign.
        var canGiveStartSign = true
        /// How long ago the chat first saw the agent.
        var secondsSeen: TimeInterval = 0
        /// Nil: not Claude Code, or Rafu did not read the rows.
        var screen: Screen?
        /// How long the rows show the same.
        var secondsOnScreen: TimeInterval = 0
        /// Claude Code took a message or ran a turn since its start.
        var isPastStart = false

        /// For the log. States only.
        var summary: String {
            let screen = screen.map { "\($0)" } ?? "not read"
            return
                "watched \(isWatched), start sign \(hasStartSign), past start \(isPastStart), screen \(screen)"
        }
    }

    /// One start of the program in a terminal.
    struct Start: Equatable {
        let firstSeen: Date
        /// `CanvasChannelPromptConfirmer.launchCount` at that time.
        let launch: Int
        var isOver = false
        private(set) var screen: Screen?
        private(set) var screenSince: Date

        init(at date: Date, launch: Int) {
            firstSeen = date
            screenSince = date
            self.launch = launch
        }

        mutating func note(_ new: Screen, at now: Date) {
            guard new != screen else { return }
            screen = new
            screenSince = now
        }
    }

    /// The parts that a test replaces.
    struct Parts {
        var now: @MainActor () -> Date = { Date() }
        var connectedProvider: @MainActor (UUID) -> String? = {
            // The bridge itself does not make its connections observable.
            _ = CanvasLiveBridge.shared.revision
            return CanvasLiveBridge.shared.connectedProvider(controllerID: $0)
        }
        var isWatching: @MainActor (UUID) -> Bool = {
            CanvasChannelPromptConfirmer.shared.isWatching($0)
        }
        var launchCount: @MainActor (UUID) -> Int = {
            CanvasChannelPromptConfirmer.shared.launchCount($0)
        }
        /// In memory only, for one look. Nil when the terminal has no view.
        var rows: @MainActor (WorkspaceTerminalController) -> [String]? = {
            CanvasChannelPromptConfirmer.rows(of: $0)
        }
        var send: @MainActor (WorkspaceTerminalController, String) -> Bool = { $0.sendReply($1) }
    }

    static let shared = ChatTerminalReadiness()
    /// How long a program that gives no sign gets for its start.
    nonisolated static let fallbackInterval: TimeInterval = 30
    /// A connected Claude Code with no input box for this long asks something.
    nonisolated static let questionInterval: TimeInterval = 10
    /// A known start question gets this long, because Rafu can answer one itself.
    nonisolated static let knownQuestionInterval: TimeInterval = 2
    /// For this long after its start, a message waits until the input box stays.
    nonisolated static let newStartInterval: TimeInterval = 10

    private let parts: Parts
    private var starts: [UUID: Start] = [:]
    private var summaries: [UUID: String] = [:]

    init(parts: Parts = Parts()) { self.parts = parts }

    /// - Parameter readsScreen: Only while a message of the user waits for this
    ///   terminal. The rows are read for Claude Code, up to its first message.
    func state(of controller: WorkspaceTerminalController, readsScreen: Bool = false) -> State {
        let facts = facts(controller, readsScreen: readsScreen)
        if readsScreen { summaries[controller.id] = facts.summary }
        return Self.state(for: facts)
    }

    static func state(for facts: Facts) -> State {
        guard facts.isLive else { return .stopped }
        guard facts.runsAgent, !facts.isShellInFront else { return .noAgent }
        let isAtInput = facts.isPastStart || facts.screen == .inputBox
        if facts.isWatched, !isAtInput { return startState(facts) }
        if facts.asks { return .approval }
        // A connection is no proof that no question shows, so the box must show
        // too when Rafu can read the rows.
        if facts.hasStartSign {
            return isAtInput || facts.screen == nil ? .ready : startState(facts)
        }
        // The programs that can give a sign also ask at the start whether they
        // may use the folder, so time alone proves nothing for them.
        return !facts.canGiveStartSign && facts.secondsSeen >= fallbackInterval
            ? .ready : startState(facts)
    }

    private static func startState(_ facts: Facts) -> State {
        let limit: TimeInterval? =
            switch facts.screen {
            case .startQuestion: knownQuestionInterval
            case .other: facts.hasStartSign ? questionInterval : nil
            case .inputBox, nil: nil
            }
        return limit.map { facts.secondsOnScreen >= $0 } == true ? .question : .starting
    }

    /// Claude Code started a moment ago. Its first screen can change, so a
    /// message goes through `ChatSendQueue`, which waits until it stays.
    func isNewStart(_ controller: WorkspaceTerminalController) -> Bool {
        guard let start = starts[controller.id], start.screen != nil, !start.isOver
        else { return false }
        return parts.now().timeIntervalSince(start.firstSeen) < Self.newStartInterval
    }

    /// Types a message. After it, the start of the program is over.
    func type(_ line: String, into controller: WorkspaceTerminalController) -> Bool {
        guard parts.send(controller, line) else { return false }
        starts[controller.id]?.isOver = true
        return true
    }

    /// Why the last look for a message gave its state. States only.
    func summary(of controller: WorkspaceTerminalController) -> String {
        summaries[controller.id] ?? "no look"
    }

    private func facts(_ controller: WorkspaceTerminalController, readsScreen: Bool) -> Facts {
        let store = AgentActivityStore.shared
        let id = controller.id
        let provider = controller.resolvedAgentProvider
        let connected = parts.connectedProvider(id)
        var facts = Facts()
        facts.isLive = controller.hasLiveProcess
        facts.isShellInFront = controller.agentIdentity.foreground == .shell
        facts.runsAgent = provider != nil || connected != nil
        guard facts.isLive, facts.runsAgent, !facts.isShellInFront else {
            // The next agent in this terminal has its own start.
            starts[id] = nil
            return facts
        }
        let now = parts.now()
        let launch = parts.launchCount(id)
        var start =
            starts[id].flatMap { $0.launch == launch ? $0 : nil }
            ?? Start(at: now, launch: launch)
        facts.secondsSeen = now.timeIntervalSince(start.firstSeen)
        facts.isWatched = parts.isWatching(id)
        facts.canGiveStartSign =
            connected != nil || provider.flatMap(AgentHookProvider.init) != nil

        let session = store.trackedSession(for: controller)
        let status = controller.antigravityStatus
        facts.asks =
            AgentRequestStore.shared.current(for: id) != nil
            || status?.status.state == .blocked
            || session.map { Self.asks($0, lastKey: controller.lastUserKeyDate, now: store.now) }
                == true
        // A session that only shares the folder can be the one of another agent.
        // A background conversation is not below the shell, but the session that
        // shows it is.
        let ownSession = controller.shellProcessID.flatMap { shell in
            store.ownSession(for: controller).flatMap {
                $0.ancestorProcessIDs.contains(shell) ? $0 : nil
            }
        }
        facts.hasStartSign =
            connected != nil || ownSession != nil || status.map(Self.hadTurn) == true

        if provider == .claudeCode || connected == "claude" {
            if let ownSession, Self.hadTurn(ownSession, since: start.firstSeen) {
                start.isOver = true
            }
            facts.isPastStart = start.isOver
            if readsScreen, !start.isOver, let rows = parts.rows(controller) {
                start.note(Screen(rows), at: now)
                facts.screen = start.screen
                facts.secondsOnScreen = now.timeIntervalSince(start.screenSince)
            }
        }
        starts[id] = start
        return facts
    }

    /// A session of an earlier start of Claude Code can still have its row.
    static func hadTurn(_ session: TrackedAgentSession, since start: Date) -> Bool {
        if let reply = session.replyAt, reply > start { return true }
        return session.state == .working && session.updatedAt > start
    }

    /// True while a question can be on the screen. After "No" in the terminal
    /// Claude Code sends no event, so an old question ends only when the user
    /// also pressed a key there since.
    static func asks(_ session: TrackedAgentSession, lastKey: Date?, now: Date) -> Bool {
        // After a failed turn the program is at its prompt.
        guard session.needsAttention, session.lastEventName != "StopFailure" else { return false }
        guard session.isAttentionStale(at: now), let lastKey else { return true }
        return lastKey <= session.updatedAt
    }

    /// At its start Antigravity reports a sign-in check and one `idle`. What it
    /// reports at its folder question is not verified, so only a turn counts.
    static func hadTurn(_ snapshot: AntigravityStatusSnapshot) -> Bool {
        switch snapshot.status.state {
        case .working, .done: true
        case .idle: snapshot.sequence > 2
        case .blocked: false
        }
    }
}
