import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Approvals in the chat")
@MainActor
struct ChatApprovalTests {
    /// The answers the shared request view shows: primary, plain deny, menu.
    private func answers(_ request: CanvasAgentRequest) -> [String?] {
        let actions = CompanionRequestActions(request: request)
        return [actions.primaryLabel, actions.deny?.label] + actions.overflow.map(\.label)
    }

    @Test("Each program offers only the answers that it can take")
    func answersOfEachProgram() {
        let claude = CanvasAgentRequest(kind: .toolCall, command: "{}", reason: "Notes: read")
        #expect(answers(claude) == ["Allow", "Deny", "Deny and stop"])
        let codex = CanvasAgentRequest(kind: .command, command: "ls", offersSessionAllow: false)
        #expect(answers(codex) == ["Allow", "Deny", "Deny and stop"])
        // "No" ends the turn of Grok Build, so it has no plain Deny.
        let grok = CanvasAgentRequest(
            kind: .command, command: "ls", offersSessionAllow: false, offersDecline: false)
        #expect(answers(grok) == ["Allow", nil, "Deny and stop"])
        // Antigravity: a prompt that Rafu cannot answer has no answer buttons.
        let antigravity = CanvasAgentRequest(kind: .notice, reason: "Network request")
        #expect(answers(antigravity) == [nil, nil])
        #expect(
            CompanionRequestPresentation(request: antigravity, decision: nil).controls
                == .terminal)
    }

    /// Asks as an agent does, and returns when the question waits.
    private func ask(
        _ center: CanvasAgentCenter, on board: CanvasBoardState, from controller: UUID
    ) async -> Task<CanvasAgentApprovalChoice?, Never> {
        let caller = CanvasAgentCaller.voice(
            session: WorkspaceSession(), board: board, callerID: controller)
        let count = center.approvals.count
        let task = Task {
            await center.ask(
                board: board.id, caller: caller, call: CanvasAgentToolCall(tool: .noteCreate)
            ) { CanvasBridgeResponse(error: "not used") }.choice
        }
        #expect(await waitUntil { center.approvals.count > count })
        return task
    }

    @Test("A question of the open agent shows first, and the others are counted")
    func queueOrder() async throws {
        let center = CanvasAgentCenter()
        let board = CanvasBoardState(document: CanvasDocument(title: "Orb redesign"))
        let (other, open) = (UUID(), UUID())
        let first = await ask(center, on: board, from: other)
        let second = await ask(center, on: board, from: open)
        let approvals = center.approvals(for: board.id)
        let request = CanvasAgentRequest(kind: .command, command: "ls")

        let queue = ChatApprovalQueue(request: request, approvals: approvals, openAgent: open)
        let shown = try #require(queue.approval)
        #expect(shown.controllerID == open)
        #expect(queue.moreApprovals == 1)
        #expect(queue.shownKeys == [request.key, shown.id])
        #expect(
            ChatApprovalQueue(request: nil, approvals: approvals, openAgent: UUID()).approval?
                .controllerID == other)
        #expect(!ChatApprovalQueue(request: nil, approvals: [], openAgent: open).isWaiting)

        for approval in approvals { center.decide(approval.id, .deny) }
        #expect(await first.value == .deny)
        #expect(await second.value == .deny)
    }

    @Test("A question with no request has a card with the open step and no answer")
    func terminalQuestion() async throws {
        let open = UUID()
        let step = ChatStep(callID: "1", toolName: "run_command", summary: "rafu-wait-messages")
        let events = ChatFixtures.events([.agentReply(text: "Hi"), .step(step)])
        let verified = ChatCapabilities.verified(for: .antigravity)
        #expect(ChatTerminalQuestion.openStep(in: events, capabilities: verified) == step)
        // Grok Build records no results, so its last step can be an old one.
        #expect(
            ChatTerminalQuestion.openStep(
                in: events, capabilities: .verified(for: .grokBuild)) == nil)
        let done = ChatStep(
            callID: "1", toolName: "run_command", summary: "ls", result: ChatStepResult(text: ""))
        #expect(
            ChatTerminalQuestion.openStep(
                in: ChatFixtures.events([.step(done)]), capabilities: verified) == nil)

        let question = ChatTerminalQuestion(agentName: "Neon", cli: .antigravity, step: step)
        let waiting = ChatApprovalQueue(
            request: nil, approvals: [], openAgent: open, question: question)
        #expect(waiting.isWaiting)
        #expect(waiting.question == question)
        // The real question takes its place.
        let request = CanvasAgentRequest(kind: .command, command: "ls")
        #expect(
            ChatApprovalQueue(
                request: request, approvals: [], openAgent: open, question: question
            ).question == nil)
    }

    @Test("The card of Antigravity shows the words of its status, never a guessed step")
    func terminalQuestionWords() {
        // Two parallel calls: the newest one is not the one that asks.
        let events = ChatFixtures.events([
            .step(ChatStep(callID: "1", toolName: "run_command", summary: "rafu-wait-messages")),
            .step(ChatStep(callID: "2", toolName: "read_file", summary: "README.md")),
        ])
        func make(
            _ message: String?, cli: ConductorCLIID = .antigravity, on: Bool = true,
            exact: Bool = true
        ) -> ChatTerminalQuestion {
            .make(
                agentName: "Neon", cli: cli,
                status: .init(
                    state: .blocked, kind: .permission, message: message, messageIsExact: exact),
                answersOn: on, events: events, capabilities: .verified(for: .antigravity))
        }
        let known = make("Approve Bash: rafu-wait-messages")
        #expect(known.shownWords == "rafu-wait-messages")
        #expect(known.sentence == AntigravityTerminalOnly.cannotCheck.sentence)
        #expect(
            make("Approve Bash: ls", on: false).sentence == ChatTerminalQuestion.switchOffSentence)
        let edit = make("Approve Edit: a.txt", on: false)
        #expect(edit.shownWords == "Approve Edit: a.txt")
        #expect(edit.sentence == AntigravityTerminalOnly.otherQuestion.sentence)
        #expect(make("Approve Bash: ls", exact: false).shownWords == nil)
        #expect(make(nil).shownWords == nil)
        // The other programs keep the newest step.
        #expect(make(nil, cli: .claudeCode).step?.callID == "2")
        for text in [known.sentence, edit.sentence, ChatTerminalQuestion.switchOffSentence] {
            #expect(!text.contains("Canvas") && !text.contains("Conductor"))
        }
    }

    @Test("An answer goes only to the question it shows, one time, on its board")
    func boardAnswer() async throws {
        let center = CanvasAgentCenter()
        let board = CanvasBoardState(document: CanvasDocument(title: "Orb redesign"))
        let asked = await ask(center, on: board, from: UUID())
        let id = try #require(center.approvals(for: board.id).first?.id)

        #expect(!ChatBoardApprovalAnswer.send(.once, to: UUID(), on: board.id, center: center))
        #expect(!ChatBoardApprovalAnswer.send(.once, to: id, on: CanvasID(), center: center))
        #expect(center.approvals(for: board.id).count == 1)
        #expect(ChatBoardApprovalAnswer.send(.once, to: id, on: board.id, center: center))
        #expect(await asked.value == .once)
        #expect(!ChatBoardApprovalAnswer.send(.deny, to: id, on: board.id, center: center))
    }

    @Test("The request row names the program and the node of the terminal")
    func requestRow() async throws {
        let fixture = try await CanvasAgentProfileBoard()
        let controller = try #require(fixture.session.terminal.sessions.first)
        func row() -> NotchAgentRow? {
            ChatAgentRequestRow.make(
                controller.id, board: fixture.board, session: fixture.session)
        }
        #expect(row() == nil)
        controller.markRunningForTesting()
        controller.updateTitle("claude")
        #expect(row()?.id == controller.id)
        #expect(row()?.cli == .claudeCode)
        #expect(row()?.title == "Lead")
    }

    @Test("The block takes no space until a request of its agent waits")
    func blockHeight() async throws {
        let fixture = try await CanvasAgentProfileBoard()
        let controllerID = try #require(
            fixture.session.terminal.sessions.first?.id)
        let place = try #require(
            ChatApprovalPlace.find(controllerID, board: fixture.board, session: fixture.session))
        #expect(place.card.id == fixture.lead.id)
        #expect(
            ChatApprovalPlace.find(UUID(), board: fixture.board, session: fixture.session) == nil)

        let view = NSHostingView(
            rootView: ChatApprovalBlock(
                controllerID: controllerID, board: fixture.board, session: fixture.session,
                panel: ChatPanelSelection()
            )
            .frame(width: 600))
        view.layoutSubtreeIfNeeded()
        #expect(view.fittingSize.height == 0)

        let request = CanvasAgentRequest(kind: .command, command: "ls")
        #expect(AgentRequestStore.shared.open(request, controllerID: controllerID) == .opened)
        defer { AgentRequestStore.shared.clear(controllerID: controllerID) }
        #expect(
            await waitUntil {
                view.layoutSubtreeIfNeeded()
                return view.fittingSize.height > 20
            })
    }
}
