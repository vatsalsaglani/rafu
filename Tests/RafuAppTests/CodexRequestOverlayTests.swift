import Foundation
import RafuCore
import Testing

@testable import RafuApp

private func time(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

/// The hook events of the case that the user saw: a turn, a command, and the
/// hook of a permission request that the reviewer of Codex then decides.
private func reviewed(
    provider: AgentHookProvider = .codex, then names: [String] = []
) throws -> TrackedAgentSession {
    var ledger = AgentSessionLedger()
    let events = ["UserPromptSubmit", "PreToolUse", "PermissionRequest"] + names
    for (index, name) in events.enumerated() {
        ledger.apply(
            AgentHookEvent(
                provider: provider, sessionID: "s", turnID: "t1", hookEventName: name,
                cwd: "/repo", toolName: name == "PreToolUse" ? "exec" : nil,
                time: time(100 + Double(index))))
    }
    return try #require(ledger.sessions.first)
}

private func command() -> CanvasAgentRequest {
    CanvasAgentRequest(kind: .command, command: "ls", cwd: "/repo")
}

private let questions = CanvasAgentRequest(
    kind: .userInput,
    questions: [
        .init(id: "a", header: "", text: "A?", choices: [.init(label: "Yes", detail: "")])
    ])

@MainActor
@Suite("Codex request overlay")
struct CodexRequestOverlayTests {
    @Test("A review of Codex reads as work for each surface, 21 seconds after its hook")
    func review() throws {
        let session = try reviewed()
        #expect(session.state == .waitingForPermission)
        let shown = CodexRequestOverlay.apply(to: session, trustedSince: time(50), request: nil)
        let now = time(123)
        #expect(shown.state == .working)
        #expect(card(shown, now: now) == .working)
        #expect(
            AgentTrackedPhase.terminalPhase(session: shown, status: .running, now: now) == .working)
        #expect(!ChatTerminalReadiness.asks(shown, lastKey: nil, now: now))
    }

    @Test("In a plain terminal the hook decides, as before")
    func plainTerminal() throws {
        let session = try reviewed()
        let shown = CodexRequestOverlay.apply(to: session, trustedSince: nil, request: nil)
        #expect(shown == session)
        #expect(card(shown, now: time(123)) == .needsYou(.approval))
        #expect(ChatTerminalReadiness.asks(shown, lastKey: nil, now: time(123)))
    }

    @Test("A request decides the state, also after the end of the parent's turn")
    func requests() throws {
        for session in [try reviewed(), try reviewed(then: ["PostToolUse", "Stop"])] {
            func shown(_ request: CanvasAgentRequest) -> AgentSessionState {
                CodexRequestOverlay.apply(to: session, trustedSince: time(50), request: request)
                    .state
            }
            #expect(shown(command()) == .waitingForPermission)
            #expect(shown(questions) == .needsInput)
        }
    }

    /// Rafu can have missed the request of such a wait: it came before the link
    /// was back, or while the table was full.
    @Test("A wait that is not newer than the trust stays visible")
    func earlierWait() throws {
        let session = try reviewed()
        for since in [102.0, 110.0] {
            #expect(
                CodexRequestOverlay.apply(to: session, trustedSince: time(since), request: nil)
                    .state == .waitingForPermission)
        }
    }

    @Test("Ended and failed sessions and other agents do not change")
    func unchanged() throws {
        for session in [
            try reviewed(provider: .claude), try reviewed(then: ["SessionEnd"]),
            try reviewed(then: ["StopFailure"]), try reviewed(then: ["PostToolUse", "Stop"]),
        ] {
            #expect(
                CodexRequestOverlay.apply(to: session, trustedSince: time(50), request: nil)
                    == session)
        }
        let claude = try reviewed(provider: .claude)
        #expect(
            CodexRequestOverlay.apply(to: claude, trustedSince: time(50), request: questions)
                == claude)
    }

    private func card(_ session: TrackedAgentSession, now: Date) -> AgentCardStatus? {
        AgentCardStatus.resolve(
            session: session, terminalStatus: .running, paneStatus: .live, ranAgent: true,
            isReplyAcknowledged: true, now: now)
    }
}

@MainActor
@Suite("Codex requests in the activity store")
struct CodexRequestStoreTests {
    @Test("The store reads the table of the terminal, and a full table hides nothing")
    func store() throws {
        let suite = TestDefaultsSuite.name("dev.rafu.tests.codex-requests")
        defer { TestDefaultsSuite.remove(suite) }
        let root = FileManager.default.temporaryDirectory
            .appending(path: "rafu-codex-requests-\(UUID().uuidString)/AgentTracking")
        let requests = AgentRequestStore()
        let linked = UUID()
        let store = AgentActivityStore(
            paths: AgentTrackingPaths(root: root),
            defaults: UserDefaults(suiteName: suite) ?? .standard, agentRequests: requests,
            terminals: { [] }, codexRequestsSince: { $0 == linked ? time(50) : nil })
        defer { store.stop() }
        let session = try reviewed()
        func state(_ id: UUID) -> AgentSessionState {
            store.withCodexRequests(session, controllerID: id).state
        }
        #expect(state(linked) == .working)
        #expect(state(UUID()) == .waitingForPermission)
        let request = command()
        #expect(requests.open(request, controllerID: linked) == .opened)
        #expect(state(linked) == .waitingForPermission)
        requests.close(controllerID: linked, key: request.key)
        #expect(state(linked) == .working)

        // The relay gives Rafu no ninth request. After the user answered the
        // eight, the terminal can still wait for an answer to it.
        let eight = (0..<AgentRequestStore.perTerminalLimit).map { _ in command() }
        for request in eight { #expect(requests.open(request, controllerID: linked) == .opened) }
        for request in eight {
            requests.close(controllerID: linked, key: request.key, at: time(110))
        }
        #expect(requests.current(for: linked) == nil)
        #expect(state(linked) == .waitingForPermission)
        // A new route starts with nothing missed.
        requests.clear(controllerID: linked)
        #expect(state(linked) == .working)
    }

    /// Rafu Voice wakes on this: the hook comes before the request, and by then
    /// the agent still reads "working".
    @Test("The revision moves when a request opens or goes, and only then")
    func revision() {
        let requests = AgentRequestStore()
        let id = UUID()
        let request = command()
        #expect(requests.revision == 0)
        _ = requests.open(request, controllerID: id)
        #expect(requests.revision == 1)
        _ = requests.open(request, controllerID: id)
        requests.close(controllerID: id, key: UUID())
        #expect(requests.revision == 1)
        requests.close(controllerID: id, key: request.key)
        #expect(requests.revision == 2)
        requests.clear(controllerID: id)
        #expect(requests.revision == 2)
        _ = requests.open(command(), controllerID: id)
        requests.clear(controllerID: id)
        #expect(requests.revision == 4)
    }
}
