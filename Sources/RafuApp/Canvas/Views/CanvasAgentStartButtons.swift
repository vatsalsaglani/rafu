import RafuCore
import SwiftUI

/// The words of an agent start on a terminal card.
nonisolated enum CanvasAgentStartText {
    /// "Resume Codex (Full access)", "Resume Claude Code" or "Start Grok Build".
    static func title(cli: ConductorCLIID, resumes: Bool, hasFullAccess: Bool) -> String {
        let name = cli.displayName
        guard resumes else { return "Start \(name)" }
        // Codex keeps the access of a conversation, so the button says it.
        return cli == .codex && hasFullAccess
            ? "Resume \(name) (\(CanvasAgentFullAccess.badgeText))" : "Resume \(name)"
    }

    /// The word on the button; the tooltip and VoiceOver have the full title.
    static func shortTitle(resumes: Bool, cli: ConductorCLIID, hasFullAccess: Bool) -> String {
        guard resumes else { return "Start" }
        return cli == .codex && hasFullAccess
            ? "Resume (\(CanvasAgentFullAccess.badgeText))" : "Resume"
    }

    @MainActor
    static func title(_ agent: ChatAgentEntry, card: CanvasCard, on board: CanvasBoardState)
        -> String
    {
        title(
            cli: ChatAgentActions.program(agent),
            resumes: ChatAgentActions.resumesLast(agent, on: board),
            hasFullAccess: card.fullAccess == true)
    }
}

/// The start of a terminal card that does not run. A card that was added for
/// an agent, or that ran one, starts that agent; a new conversation and a plain
/// shell are icons beside it. Nothing starts until the user selects one.
struct CanvasAgentStartButtons: View {
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession
    let shellHelp: String
    let startShell: () -> Void

    var body: some View {
        if let agent = ChatBoardAgentDirectory().agent(card, on: board, session: session),
            ChatAgentActions.offersStart(agent)
        {
            let resumes = ChatAgentActions.resumesLast(agent, on: board)
            HStack(spacing: 6) {
                CanvasCardMainButton(
                    title: CanvasAgentStartText.shortTitle(
                        resumes: resumes, cli: ChatAgentActions.program(agent),
                        hasFullAccess: card.fullAccess == true),
                    name: CanvasAgentStartText.title(agent, card: card, on: board),
                    help: ChatAgentActions.startHelp(agent, on: board)
                ) { ChatAgentActions.start(agent, on: board, session: session) }
                .disabled(!ChatAgentActions.canStart(agent))
                if resumes {
                    RafuIconButton(
                        ChatAgentActions.newConversationTitle, icon: "plus.bubble",
                        tooltip:
                            "Start New Conversation. The last one stays on this Mac."
                    ) {
                        ChatAgentActions.start(
                            agent, on: board, session: session, mode: .newConversation)
                    }
                    .disabled(!ChatAgentActions.canStartNew(agent, on: board, session: session))
                }
                RafuIconButton(
                    "Start Shell", icon: "terminal", tooltip: shellHelp, action: startShell)
            }
            .task(id: ChatAgentActions.program(agent)) {
                await ChatAgentActions.prepareStart(agent, on: board)
            }
        } else {
            CanvasCardMainButton(
                title: "Start", name: "Start Shell", help: shellHelp, action: startShell)
        }
    }
}

/// The same two starts in the menu of a terminal card.
struct CanvasAgentStartMenuItems: View {
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession

    var body: some View {
        if let agent = ChatBoardAgentDirectory().agent(card, on: board, session: session) {
            if ChatAgentActions.offersStart(agent) {
                Button(
                    CanvasAgentStartText.title(agent, card: card, on: board),
                    systemImage: "play.fill"
                ) {
                    ChatAgentActions.start(agent, on: board, session: session)
                }
                .disabled(!ChatAgentActions.canStart(agent))
            }
            ChatNewConversationButton(agent: agent, board: board, session: session)
        }
    }
}
