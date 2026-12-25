import Foundation

/// The background pull of Ensemble messages for Antigravity (`agy`).
///
/// `agy` has no channel push. The agent starts Rafu's `rafu-wait-messages`
/// command as an `agy` background task. The command asks the Ensemble bridge,
/// with the terminal's own token, in requests that the app holds at most
/// `holdSeconds`. It exits when a message waits for its own route (one fixed
/// line, exit 0), and `agy` then continues by itself with no typed line. The
/// typed line, Deliver and the turn-end note stay as the backup (the decision
/// record about Antigravity pulling Ensemble messages with a background wait
/// task, ADR 0064).
///
/// No message text, count, token or path is ever printed or logged: the
/// answer is one of the fixed `Code` words, and the output is one of two
/// fixed lines.
public nonisolated enum CanvasBridgeMessageWait {
    /// The bridge operation. Token only: it is answered before the tool
    /// server's `clientID` check, with the waiter's own client id.
    public static let operation = "wait_messages"

    /// The command name in each Ensemble terminal's private wrapper folder.
    public static let commandName = "rafu-wait-messages"

    /// The hidden mode of the `rafu` CLI that the wrapper runs.
    public static let cliMode = "_canvas-wait-messages"

    /// The fixed answers of the bridge, in `CanvasBridgeResponse.code`.
    public enum Code: String, CaseIterable, Sendable {
        /// A message waits on a live link for this terminal.
        case messages
        /// The hold ended with no message: ask again.
        case none
        /// Each message link of the terminal is paused.
        case stopPaused = "stop_paused"
        /// The terminal has no message link.
        case stopNoLink = "stop_no_link"
        /// Another waiter holds this route, or the app has `maximumWaiters`.
        case stopOtherWaiter = "stop_other_waiter"
        /// No connected `agy` tool server owns the route, or it changed.
        case stopNotAgent = "stop_not_agent"

        /// Every code but `none` ends the waiter.
        public var isFinal: Bool { self != .none }
    }

    /// The `receive` answer code that asks the tool server to add
    /// `receiveArmText` to "No message waits.". Only for `agy`, and only
    /// when no waiter is registered and the arm budget permits.
    public static let armCode = "arm"

    // MARK: - Limits

    /// The longest time the app holds one request before it answers `none`.
    /// Below the bridge client's 20 s socket limit.
    public static let holdSeconds: TimeInterval = 12
    /// A waiter is registered while a request is held, and for this long
    /// after its last request. A killed waiter is then lost.
    public static let freshSeconds: TimeInterval = 20
    /// The total limit of one waiter. Below any limit that `agy` may set
    /// (none seen in 20 minutes on `agy` 1.5.32; release check R5).
    public static let totalLimit: TimeInterval = 6 * 60 * 60
    /// At most this many registered waiters in the app (the launcher socket
    /// permits 24 connections).
    public static let maximumWaiters = 8
    /// After a transport error the client tries once more after this delay.
    static let retryDelay: TimeInterval = 2
    /// A `none` that came back faster than this is followed by a pause, so a
    /// misbehaving answer never makes a busy loop.
    static let minimumRound: TimeInterval = 1

    /// Whether Rafu asks an `agy` agent to start a waiter (the arm marker
    /// and the `arm` code). The release switch: `false` turns the pull off
    /// and leaves the typed line, Deliver and the turn-end note as they are.
    public static let armsWaiter = true

    // MARK: - Fixed texts

    /// The output when a message waits.
    public static let messagesLine =
        "Rafu: Ensemble messages wait. Call receive_messages now, one message for each call until none waits."
    /// The output for every other end: a stop, the time limit or an error.
    public static let endLine =
        "Rafu: the message wait ended. Do not start it again in this turn."

    /// The output when `agy`'s command sandbox refused the connection to
    /// Rafu (`connect` gives `EPERM`). The agent may start the waiter once
    /// more, outside the sandbox. Verified on `agy` 1.5.32: a sandboxed
    /// start fails, a start with `BypassSandbox` true registers, and it
    /// asked the user nothing. `agy` 1.6.3 does ask the user for approval of
    /// that start (seen 2026-12-23), and the turn waits until the answer.
    public static let sandboxLine =
        "Rafu: the message wait cannot reach Rafu from the sandbox. Start `rafu-wait-messages` again as a background task with BypassSandbox set to true."

    /// The sentence the `Stop` hook adds (the arm marker). It ends a turn,
    /// so it may say "end your turn". The waiter needs the Rafu socket,
    /// which `agy`'s command sandbox blocks, so it names `BypassSandbox`.
    public static let armText =
        "Rafu: start `rafu-wait-messages` as a background task with BypassSandbox set to true now, then end your turn. Do not wait for it."

    /// The sentence the `receive_messages` answer adds. It can come in the
    /// middle of a task, so it does not end the turn.
    public static let receiveArmText =
        "Start `rafu-wait-messages` as a background task with BypassSandbox set to true now. Do not wait for it."

    /// The one clause in the `agy` server instructions. Short: the
    /// instructions must stay below 4,000 bytes.
    public static let instructionClause = "Run `rafu-wait-messages` only when Rafu asks."

    /// The output line for a final answer.
    public static func line(for code: Code) -> String {
        code == .messages ? messagesLine : endLine
    }

    // MARK: - Client loop

    /// The waiter's request. The waiter keeps one `clientID` for its life;
    /// it is not the tool server's.
    public static func request(token: String, clientID: String) -> CanvasBridgeRequest {
        CanvasBridgeRequest(token: token, operation: operation, clientID: clientID, provider: "agy")
    }

    /// The client loop. Asks again on `none`; on a transport error tries
    /// once more after `retryDelay`; ends on a final answer, an error
    /// answer, a second transport error, a dead parent, or `totalLimit`.
    /// Returns the one line to print. Pure apart from its seams.
    ///
    /// - `now`: monotonic seconds.
    /// - `parentAlive`: `false` when the parent process is gone (`getppid() == 1`).
    /// - `pause`: blocks for the given seconds.
    public static func run(
        token: String, clientID: String = UUID().uuidString,
        exchange: (CanvasBridgeRequest) throws -> CanvasBridgeResponse,
        now: () -> TimeInterval, parentAlive: () -> Bool, pause: (TimeInterval) -> Void,
        limit: TimeInterval = totalLimit, report: (String) -> Void = { _ in }
    ) -> String {
        let start = now()
        let request = request(token: token, clientID: clientID)
        var failedOnce = false
        while parentAlive(), now() - start < limit {
            let asked = now()
            let response: CanvasBridgeResponse
            do {
                response = try exchange(request)
            } catch {
                report("transport \(transportWord(error))")
                if isSandboxRefusal(error) { return sandboxLine }
                guard !failedOnce else { return endLine }
                failedOnce = true
                pause(retryDelay)
                continue
            }
            failedOnce = false
            if let error = response.error {
                report("error_answer \(String(error.prefix(80)))")
                return endLine
            }
            guard let word = response.code, let code = Code(rawValue: word) else {
                report("bad_code")
                return endLine
            }
            if code.isFinal {
                report("final \(code.rawValue)")
                return line(for: code)
            }
            let round = now() - asked
            if round < minimumRound { pause(minimumRound - round) }
        }
        report(parentAlive() ? "limit" : "parent_gone")
        return endLine
    }

    /// `connect` refused with `EPERM`: a sandbox blocks the socket. A retry
    /// in the same process cannot succeed.
    static func isSandboxRefusal(_ error: any Error) -> Bool {
        error as? LauncherIPCClientError == .systemCall(name: "connect", code: EPERM)
    }

    /// Fixed words for a transport error, for the diagnostic log. No path,
    /// no token.
    static func transportWord(_ error: any Error) -> String {
        switch error as? LauncherIPCClientError {
        case .disconnected: "disconnected"
        case .rejected(let reason): "rejected:\(reason.prefix(60))"
        case .systemCall(let name, let code): "\(name):\(code)"
        case nil: "other"
        }
    }

    // MARK: - Arm budget

    /// How often Rafu may ask one route's agent to start a waiter, and when
    /// it stops asking. Pure; the bridge keeps one for each terminal token.
    ///
    /// - At most 1 arm request in 10 minutes and 3 in 1 hour (the marker and
    ///   the `arm` code together).
    /// - A normal end (a `messages` wake, a stop word, the time limit) clears
    ///   the arm history: that request did its work.
    /// - An end with no final answer (a kill, `/clear`, a compaction) is an
    ///   early loss. After 2 early losses in 1 hour the route uses the typed
    ///   line only, until the agent connects again (a new tool-server client).
    public struct ArmBudget: Equatable, Sendable {
        public static let shortWindow: TimeInterval = 10 * 60
        public static let shortLimit = 1
        public static let longWindow: TimeInterval = 60 * 60
        public static let longLimit = 3
        public static let lossLimit = 2

        public private(set) var arms: [Date] = []
        public private(set) var losses: [Date] = []
        /// The tool-server client that the route stopped asking for.
        public private(set) var typedOnlyClient: String?

        public init() {}

        /// True after 2 early losses, for the same tool-server client.
        public func isTypedOnly(agentClientID: String?) -> Bool {
            typedOnlyClient != nil && typedOnlyClient == agentClientID
        }

        public func permitsArm(at date: Date, agentClientID: String?) -> Bool {
            guard !isTypedOnly(agentClientID: agentClientID) else { return false }
            let short = arms.count { date.timeIntervalSince($0) < Self.shortWindow }
            let long = arms.count { date.timeIntervalSince($0) < Self.longWindow }
            return short < Self.shortLimit && long < Self.longLimit
        }

        public mutating func noteArm(at date: Date) {
            arms = arms.filter { date.timeIntervalSince($0) < Self.longWindow } + [date]
        }

        public mutating func noteNormalEnd() {
            arms = []
        }

        /// Records an early loss. Returns `true` when the route now uses the
        /// typed line only.
        @discardableResult
        public mutating func noteLoss(at date: Date, agentClientID: String?) -> Bool {
            losses = losses.filter { date.timeIntervalSince($0) < Self.longWindow } + [date]
            guard losses.count >= Self.lossLimit, let agentClientID else { return false }
            typedOnlyClient = agentClientID
            return true
        }

        /// A new tool-server client ends the typed-only state.
        public mutating func noteAgent(_ clientID: String?) {
            guard let typedOnlyClient, typedOnlyClient != clientID else { return }
            self.typedOnlyClient = nil
            losses = []
        }
    }
}
