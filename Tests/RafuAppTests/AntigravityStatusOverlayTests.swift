import Foundation
import RafuCore
import Testing

@testable import RafuApp

private func agySession(_ names: [String], agent: Int32? = nil) throws -> TrackedAgentSession {
    var ledger = AgentSessionLedger()
    for (index, name) in names.enumerated() {
        ledger.apply(
            AgentHookEvent(
                provider: .agy, sessionID: "c", hookEventName: name, cwd: "/repo",
                agentProcessID: agent, time: Date(timeIntervalSince1970: Double(index + 1))))
    }
    return try #require(ledger.sessions.first)
}

private let approve = AntigravityTerminalStatus(
    state: .blocked, kind: .permission, message: "Approve Bash: date > b.txt")

@Suite("Antigravity status overlay")
struct AntigravityStatusOverlayTests {
    @Test("A permission question waits for permission with its message")
    func permission() throws {
        let working = try agySession(["UserPromptSubmit"])
        let shown = AntigravityStatusOverlay.apply(approve, to: working)
        #expect(shown.state == .waitingForPermission)
        #expect(shown.notificationMessage == "Approve Bash: date > b.txt")
        #expect(shown.needsAttention)
        // The Up next hint reads the message, then where to answer.
        #expect(
            CompanionUpNextContent.needsYouHint(
                phase: .needsYou, cli: .antigravity, hasWindow: true,
                claudeAnswersEnabled: false, notificationMessage: shown.notificationMessage)
                == "Approve Bash: date > b.txt. Answer in the terminal")
    }

    @Test("Other blocked kinds need input; the sign-in check changes nothing")
    func otherKinds() throws {
        let working = try agySession(["UserPromptSubmit"])
        let other = AntigravityTerminalStatus(state: .blocked, kind: .other("x"), message: "Pick")
        #expect(AntigravityStatusOverlay.apply(other, to: working).state == .needsInput)
        let auth = AntigravityTerminalStatus(state: .blocked, kind: .auth)
        #expect(AntigravityStatusOverlay.apply(auth, to: working) == working)
    }

    @Test("The start-up sign-in check, then idle, raises no attention; a question does")
    func startupAuthRaisesNothing() {
        // Each `agy` start sends `blocked:kind=auth` ("Sign in required"),
        // also when signed in, then `idle`.
        let auth = AntigravityTerminalStatus(state: .blocked, kind: .auth)
        #expect(AntigravityStatusOverlay.attentionCause(previous: nil, status: auth) == nil)
        #expect(
            AntigravityStatusOverlay.attentionCause(previous: auth, status: .init(state: .idle))
                == nil)
        #expect(
            AntigravityStatusOverlay.attentionCause(previous: .init(state: .idle), status: approve)
                == .signal)
        #expect(
            AntigravityStatusOverlay.attentionCause(
                previous: .init(state: .working), status: .init(state: .done)) == .completion)
        // The same question again raises nothing new.
        #expect(AntigravityStatusOverlay.attentionCause(previous: approve, status: approve) == nil)
    }

    @Test("Working, done, and idle")
    func workingDoneIdle() throws {
        let finished = try agySession(["UserPromptSubmit", "Stop"])
        #expect(
            AntigravityStatusOverlay.apply(.init(state: .working), to: finished).state == .working)
        let working = try agySession(["UserPromptSubmit"])
        #expect(AntigravityStatusOverlay.apply(.init(state: .done), to: working).state == .finished)
        #expect(AntigravityStatusOverlay.apply(.init(state: .idle), to: working).state == .finished)
        // A failed turn stays as the hooks say.
        let failed = try agySession(["UserPromptSubmit", "StopFailure"])
        #expect(AntigravityStatusOverlay.apply(.init(state: .idle), to: failed) == failed)
    }

    @Test("Another provider, an ended session, or no status is not changed")
    func untouched() throws {
        var ledger = AgentSessionLedger()
        ledger.apply(
            AgentHookEvent(provider: .claude, sessionID: "s", hookEventName: "UserPromptSubmit"))
        let claude = try #require(ledger.sessions.first)
        #expect(AntigravityStatusOverlay.apply(approve, to: claude) == claude)
        let ended = try agySession(["UserPromptSubmit", "SessionEnd"])
        #expect(AntigravityStatusOverlay.apply(approve, to: ended) == ended)
        let working = try agySession(["UserPromptSubmit"])
        #expect(AntigravityStatusOverlay.apply(nil, to: working) == working)
    }

    // MARK: A registered message waiter (`rafu-wait-messages`)

    @Test("With a waiter, a leftover working reads as the finished hook session")
    func waiterWorkingFinished() throws {
        let finished = try agySession(["UserPromptSubmit", "Stop"])
        let working = AntigravityTerminalStatus(state: .working)
        #expect(AntigravityStatusOverlay.apply(working, to: finished).state == .working)
        #expect(
            AntigravityStatusOverlay.apply(working, to: finished, waiterHeld: true).state
                == finished.state)
        #expect(finished.state != .working)
    }

    @Test("With a waiter, a real turn still reads working from the hook session")
    func waiterWorkingTurn() throws {
        let turn = try agySession(["UserPromptSubmit"])
        let shown = AntigravityStatusOverlay.apply(
            AntigravityTerminalStatus(state: .working), to: turn, waiterHeld: true)
        #expect(shown.state == .working)
    }

    @Test("With a waiter, a permission question still waits for permission")
    func waiterBlocked() throws {
        let finished = try agySession(["UserPromptSubmit", "Stop"])
        let shown = AntigravityStatusOverlay.apply(approve, to: finished, waiterHeld: true)
        #expect(shown.state == .waitingForPermission)
        #expect(shown.notificationMessage == "Approve Bash: date > b.txt")
    }

    @Test("Grok Build has no waiter: its working status still applies")
    func grokIgnoresWaiter() throws {
        var ledger = AgentSessionLedger()
        ledger.apply(
            AgentHookEvent(
                provider: .grok, sessionID: "g", hookEventName: "Stop", cwd: "/repo",
                time: Date(timeIntervalSince1970: 1)))
        let grok = try #require(ledger.sessions.first)
        #expect(grok.state != .working)
        let shown = AntigravityStatusOverlay.apply(
            AntigravityTerminalStatus(state: .working, app: .grok), to: grok, waiterHeld: true)
        #expect(shown.state == .working)
    }
}

@MainActor
@Suite("Antigravity session end by process")
struct AntigravityProcessEndTests {
    private func makeStore(alive: Set<Int32>) -> (AgentActivityStore, String) {
        let suite = TestDefaultsSuite.name("dev.rafu.tests.agy-process")
        let root = FileManager.default.temporaryDirectory
            .appending(path: "rafu-agy-\(UUID().uuidString)/AgentTracking")
        let store = AgentActivityStore(
            paths: AgentTrackingPaths(root: root),
            defaults: UserDefaults(suiteName: suite) ?? .standard,
            isProcessAlive: { alive.contains($0) })
        return (store, suite)
    }

    private func event(_ name: String, at seconds: TimeInterval, agent: Int32?) -> AgentHookEvent {
        AgentHookEvent(
            provider: .agy, sessionID: "c", hookEventName: name, cwd: "/repo",
            agentProcessID: agent, time: Date(timeIntervalSince1970: seconds))
    }

    @Test("A gone agy process ends its session; a live one does not")
    func endsWhenGone() {
        let (store, suite) = makeStore(alive: [500])
        defer { TestDefaultsSuite.remove(suite) }
        store.apply(
            [event("UserPromptSubmit", at: 1, agent: 500)], at: Date(timeIntervalSince1970: 2))
        #expect(store.sessions.first?.state == .working)
        store.apply(
            [event("UserPromptSubmit", at: 3, agent: 600)], at: Date(timeIntervalSince1970: 4))
        #expect(store.sessions.first?.state == .ended)
        store.stop()
    }

    @Test("A session with no agent process id is never ended by the check")
    func noProcessID() {
        let (store, suite) = makeStore(alive: [])
        defer { TestDefaultsSuite.remove(suite) }
        store.apply(
            [event("UserPromptSubmit", at: 1, agent: nil)], at: Date(timeIntervalSince1970: 2))
        #expect(store.sessions.first?.state == .working)
        store.stop()
    }

    @Test("A Claude session is never ended by the check")
    func otherProviders() {
        let (store, suite) = makeStore(alive: [])
        defer { TestDefaultsSuite.remove(suite) }
        store.apply(
            [
                AgentHookEvent(
                    provider: .claude, sessionID: "s", hookEventName: "UserPromptSubmit",
                    agentProcessID: 9, time: Date(timeIntervalSince1970: 1))
            ], at: Date(timeIntervalSince1970: 2))
        #expect(store.sessions.first?.state == .working)
        store.stop()
    }

    @Test("The default process check: this process runs; an impossible id does not")
    func defaultCheck() {
        #expect(AgentActivityStore.processExists(ProcessInfo.processInfo.processIdentifier))
        #expect(!AgentActivityStore.processExists(0))
        #expect(!AgentActivityStore.processExists(Int32.max))
    }

    @Test("Settings lists Antigravity last in Activity tracking")
    func settingsRow() {
        let rows = AgentHookSetupModel.providers
        #expect(rows == [.claude, .codex, .grok, .agy])
        #expect(
            AgentHookSetupModel.explanation(.unexpectedStructure, provider: .agy)
                == "The Antigravity hooks have a shape Rafu does not recognise; nothing was changed."
        )
    }

    @Test("A terminal with no live process ignores an OSC 7501 report")
    func controllerIgnoresWithoutProcess() {
        let controller = WorkspaceTerminalController(
            index: 1, startingDirectory: "/tmp",
            shell: TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true))
        controller.acceptAntigravityStatus(approve)
        #expect(controller.antigravityStatus == nil)
    }

    /// A typed `agy` reports `idle` once at start, before the foreground
    /// sample names it. That report must not be lost: without it the idle
    /// line and Deliver never work until `agy` runs a turn.
    @Test("An early idle report applies when the sample names agy")
    func earlyReportAppliesAfterSample() throws {
        let controller = WorkspaceTerminalController(
            index: 1, startingDirectory: "/tmp",
            shell: TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true))
        controller.markRunningForTesting()
        let start = Date()
        controller.acceptAntigravityStatus(AntigravityTerminalStatus(state: .idle), at: start)
        #expect(controller.antigravityStatus == nil)

        controller.noteForeground(.agent(.antigravity))
        let snapshot = try #require(controller.antigravityStatus)
        #expect(snapshot.status.state == .idle)
        #expect(snapshot.receivedAt == start)
    }

    @Test("An early report is dropped when the shell is in front")
    func earlyReportDroppedAtShell() {
        let controller = WorkspaceTerminalController(
            index: 1, startingDirectory: "/tmp",
            shell: TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true))
        controller.markRunningForTesting()
        controller.acceptAntigravityStatus(AntigravityTerminalStatus(state: .idle))
        controller.noteForeground(.shell)
        controller.noteForeground(.agent(.antigravity))
        #expect(controller.antigravityStatus == nil)
    }

    @Test("An early report older than the limit is dropped")
    func earlyReportExpires() {
        let controller = WorkspaceTerminalController(
            index: 1, startingDirectory: "/tmp",
            shell: TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true))
        controller.markRunningForTesting()
        let old = Date().addingTimeInterval(-WorkspaceTerminalController.pendingStatusLimit - 1)
        controller.acceptAntigravityStatus(AntigravityTerminalStatus(state: .idle), at: old)
        controller.noteForeground(.agent(.antigravity))
        #expect(controller.antigravityStatus == nil)
    }
}
