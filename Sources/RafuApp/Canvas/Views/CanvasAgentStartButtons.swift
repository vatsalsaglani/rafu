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

/// The start buttons of a terminal card that does not run. A card that was
/// added for an agent, or that ran one, starts that agent first; its plain
/// shell start stays beside it. Nothing starts until the user selects one.
struct CanvasAgentStartButtons<ShellButton: View>: View {
    let card: CanvasCard
    let board: CanvasBoardState
    let session: WorkspaceSession
    @ViewBuilder let shellButton: ShellButton

    var body: some View {
        if let agent = ChatBoardAgentDirectory().agent(card, on: board, session: session),
            ChatAgentActions.offersStart(agent)
        {
            VStack(spacing: 8) {
                Button(CanvasAgentStartText.title(agent, card: card, on: board)) {
                    ChatAgentActions.start(agent, on: board, session: session)
                }
                .buttonStyle(RafuProminentButtonStyle())
                .disabled(!ChatAgentActions.canStart(agent))
                .help(ChatAgentActions.startHelp(agent, on: board))
                HStack(spacing: 8) {
                    if ChatAgentActions.resumesLast(agent, on: board) {
                        ChatNewConversationButton(agent: agent, board: board, session: session)
                            .labelStyle(.titleOnly)
                    }
                    shellButton
                }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
            }
            .task(id: ChatAgentActions.program(agent)) {
                await ChatAgentActions.prepareStart(agent, on: board)
            }
        } else {
            shellButton.buttonStyle(RafuProminentButtonStyle())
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
