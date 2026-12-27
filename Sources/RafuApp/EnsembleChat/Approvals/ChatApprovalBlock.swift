import RafuCore
import SwiftUI

/// What waits for the user below the conversation: the request of the open
/// agent, then the first change to the board that an agent asked for. It takes
/// no space when nothing waits.
struct ChatApprovalBlock: View {
    let controllerID: UUID
    let board: CanvasBoardState
    let session: WorkspaceSession
    let panel: ChatPanelSelection
    /// The agents of the board, for the names in a question.
    var agents: [ChatAgentEntry] = []
    /// The agent asks something, by its state.
    var question: ChatTerminalQuestion?

    /// Why the last answer did not go out.
    @State private var feedback: String?
    @State private var clickGuard = ApprovalClickGuard()

    var body: some View {
        let queue = ChatApprovalQueue(
            request: AgentRequestStore.shared.current(for: controllerID),
            approvals: CanvasAgentCenter.shared.approvals(for: board.id), openAgent: controllerID,
            question: question)
        if queue.isWaiting || feedback != nil {
            VStack(alignment: .leading, spacing: RafuMetrics.space2) {
                if let feedback {
                    ChatApprovalFeedback(text: feedback) { self.feedback = nil }
                }
                if let request = queue.request {
                    ChatAgentRequestCard(
                        controllerID: controllerID, request: request, board: board,
                        session: session,
                        openTerminal: openTerminal, report: { feedback = $0 },
                        allowsClick: { clickGuard.allowsClick }
                    )
                    .id(request.key)
                }
                if let question = queue.question {
                    ChatTerminalQuestionCard(question: question, openTerminal: openTerminal)
                }
                if let approval = queue.approval {
                    card(for: approval, moreCount: queue.moreApprovals).id(approval.id)
                }
            }
            .onChange(of: queue.shownKeys, initial: true) { _, keys in clickGuard.noteRows(keys) }
            .onChange(of: controllerID) { feedback = nil }
        }
    }

    @ViewBuilder
    private func card(for approval: CanvasAgentApproval, moreCount: Int) -> some View {
        if approval.call.tool == .diagramBuild {
            ChatDiagramApprovalCard(
                approval: approval,
                agent: agents.first { $0.controllerID == approval.controllerID },
                addsToDiagram: ChatBoardChangeLog.hasDiagram(
                    approval.call.frameID, in: board.cards),
                moreCount: moreCount
            ) { answer(approval, $0) }
        } else {
            ChatBoardApprovalCard(approval: approval, moreCount: moreCount) {
                answer(approval, $0)
            }
        }
    }

    private func answer(_ approval: CanvasAgentApproval, _ choice: CanvasAgentApprovalChoice) {
        guard clickGuard.allowsClick,
            ChatBoardApprovalAnswer.send(choice, to: approval.id, on: board.id)
        else { return }
        // The user sees the diagram come into the frame.
        if choice != .deny, approval.call.tool == .diagramBuild,
            let id = approval.call.frameID.flatMap(UUID.init(uuidString:))
        {
            panel.item = .frame(CanvasCardID(rawValue: id))
        }
    }

    private func openTerminal() {
        guard let card = ChatApprovalPlace.find(controllerID, board: board, session: session)?.card
        else { return }
        panel.item = .terminal(card.id)
    }
}

/// Which of the waiting questions show now. Pure.
@MainActor
struct ChatApprovalQueue {
    let request: CanvasAgentRequest?
    /// One at a time, so that the conversation keeps its space. A question of
    /// the open agent goes first. Each card names its agent.
    let approval: CanvasAgentApproval?
    let moreApprovals: Int
    /// The question that Rafu cannot show. Nil when a card shows the real one.
    let question: ChatTerminalQuestion?

    init(
        request: CanvasAgentRequest?, approvals: [CanvasAgentApproval], openAgent: UUID,
        question: ChatTerminalQuestion? = nil
    ) {
        self.request = request
        let isShown =
            request != nil || approvals.contains { $0.controllerID == openAgent }
        self.question = isShown ? nil : question
        approval = approvals.first { $0.controllerID == openAgent } ?? approvals.first
        moreApprovals = max(approvals.count - 1, 0)
    }

    var isWaiting: Bool { !shownKeys.isEmpty || question != nil }

    /// A change of this list starts the time in which clicks do nothing.
    var shownKeys: [UUID] { [request?.key, approval?.id].compactMap { $0 } }
}

/// The node behind a terminal controller.
@MainActor
struct ChatApprovalPlace {
    let card: CanvasCard
    let paneID: TerminalPaneID

    static func find(_ controllerID: UUID, board: CanvasBoardState, session: WorkspaceSession)
        -> ChatApprovalPlace?
    {
        for card in board.cards {
            guard case .terminal(let groupID) = card.content,
                let pane = session.terminal.terminalGroup(groupID)?.panes.first(where: {
                    $0.sessionID == controllerID
                })
            else { continue }
            return ChatApprovalPlace(card: card, paneID: pane.id)
        }
        return nil
    }
}

private struct ChatApprovalFeedback: View {
    let text: String
    let dismiss: () -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: RafuMetrics.space2) {
            Label(text, systemImage: "exclamationmark.triangle")
                .font(.rafu(12))
                .foregroundStyle(theme.palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly)
                .buttonStyle(RafuIconButtonStyle(size: 22, iconSize: 10))
                .help("Dismiss")
        }
    }
}
