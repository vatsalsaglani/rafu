import Foundation
import RafuCore
import Testing

@testable import RafuApp

private func grokSession(_ names: [String]) throws -> TrackedAgentSession {
    var ledger = AgentSessionLedger()
    for (index, name) in names.enumerated() {
        ledger.apply(
            AgentHookEvent(
                provider: .grok, sessionID: "g", hookEventName: name, cwd: "/repo",
                time: Date(timeIntervalSince1970: Double(index + 1))))
    }
    return try #require(ledger.sessions.first)
}

@MainActor
private func runningController() -> WorkspaceTerminalController {
    let controller = WorkspaceTerminalController(
        index: 1, startingDirectory: "/tmp",
        shell: TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true))
    controller.markRunningForTesting()
    return controller
}

@Suite("Grok Build terminal status in the app")
@MainActor
struct GrokTerminalStatusAppTests {
    @Test("The support query gets one answer and no status; a clear is no status")
    func oscActions() {
        #expect(
            TerminalAgentStatusOSC.action(for: Array("?".utf8))
                == .answer(AntigravityTerminalStatus.supportAnswer))
        #expect(TerminalAgentStatusOSC.action(for: Array("state=clear".utf8)) == .clear)
        #expect(
            TerminalAgentStatusOSC.action(for: Array("state=idle:app=grok".utf8))
                == .status(AntigravityTerminalStatus(state: .idle, app: .grok)))
        #expect(TerminalAgentStatusOSC.action(for: Array("state=idle:app=x".utf8)) == .ignore)
    }

    @Test("A Grok report is accepted only while grok is the agent")
    func acceptanceByApp() throws {
        let controller = runningController()
        controller.noteForeground(.agent(.antigravity))
        controller.acceptAntigravityStatus(AntigravityTerminalStatus(state: .idle, app: .grok))
        #expect(controller.antigravityStatus == nil)

        let grok = runningController()
        grok.noteForeground(.agent(.grokBuild))
        grok.acceptAntigravityStatus(AntigravityTerminalStatus(state: .idle, app: .grok))
        #expect(try #require(grok.antigravityStatus).status.app == .grok)
        // An Antigravity report in a grok terminal is not taken.
        grok.acceptAntigravityStatus(AntigravityTerminalStatus(state: .working))
        #expect(grok.antigravityStatus?.status.state == .idle)
    }

    @Test("Grok's early idle report applies when the sample names grok")
    func earlyReport() throws {
        let controller = runningController()
        let start = Date()
        controller.acceptAntigravityStatus(
            AntigravityTerminalStatus(state: .idle, app: .grok), at: start)
        #expect(controller.antigravityStatus == nil)
        // The sample names another agent: still waiting.
        controller.noteForeground(.agent(.antigravity))
        #expect(controller.antigravityStatus == nil)
        controller.noteForeground(.agent(.grokBuild))
        let snapshot = try #require(controller.antigravityStatus)
        #expect(snapshot.status.app == .grok)
        #expect(snapshot.receivedAt == start)
    }

    @Test("state=clear drops the status")
    func clearDrops() {
        let controller = runningController()
        controller.noteForeground(.agent(.grokBuild))
        controller.acceptAntigravityStatus(AntigravityTerminalStatus(state: .idle, app: .grok))
        #expect(controller.antigravityStatus != nil)
        controller.acceptAgentStatusClear()
        #expect(controller.antigravityStatus == nil)
    }

    @Test("The overlay reads Grok states on a grok session only")
    func overlay() throws {
        let working = try grokSession(["UserPromptSubmit"])
        let question = AntigravityTerminalStatus(
            state: .blocked, kind: .question, message: "Pick a colour", app: .grok)
        let asked = AntigravityStatusOverlay.apply(question, to: working)
        #expect(asked.state == .needsInput)
        #expect(asked.notificationMessage == "Pick a colour")
        let permission = AntigravityTerminalStatus(
            state: .blocked, kind: .permission, message: "Run ls", app: .grok)
        #expect(
            AntigravityStatusOverlay.apply(permission, to: working).state
                == .waitingForPermission)
        let done = AntigravityTerminalStatus(state: .done, app: .grok)
        #expect(AntigravityStatusOverlay.apply(done, to: working).state == .finished)
        // An Antigravity report changes no grok session.
        let agy = AntigravityTerminalStatus(state: .blocked, kind: .permission, message: "x")
        #expect(AntigravityStatusOverlay.apply(agy, to: working) == working)
        #expect(
            AntigravityStatusOverlay.attentionCause(
                previous: .init(state: .working, app: .grok), status: question) == .signal)
    }

    @Test("The typed line names Grok's tool and holds no peer text")
    func typedLine() {
        let line = GrokMessageNote.typedLine(entryName: "rafu-lightning")
        #expect(line.contains("rafu-lightning__receive_messages"))
        #expect(!line.contains("\n"))
        #expect(!line.contains("\r"))
    }

    @Test("The support query gets at most one answer each second")
    func queryAnswerIsLimited() {
        var gate = TerminalStatusQueryGate()
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        let first = gate.allows(at: start)
        let soon = gate.allows(at: start.addingTimeInterval(0.5))
        let later = gate.allows(at: start.addingTimeInterval(1))
        #expect(first)
        #expect(!soon)
        #expect(later)
    }
}
