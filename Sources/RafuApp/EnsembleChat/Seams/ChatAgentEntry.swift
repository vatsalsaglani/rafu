import Foundation
import RafuCore

/// Who started an agent.
nonisolated enum ChatAgentOrigin: Hashable, Sendable {
    case user
    case agent(name: String)
    /// The board has no record, for example a board from an older Rafu.
    case unknown
}

/// One agent of an Ensemble, as the chat's agent rail shows it.
nonisolated struct ChatAgentEntry: Identifiable, Equatable, Sendable {
    let cardID: CanvasCardID
    /// Nil when the card has no terminal now.
    let controllerID: UUID?
    let name: String
    /// The name that a message uses to go to this agent.
    let mention: String
    let cli: ConductorCLIID
    /// Nil when the chat cannot read this program's sessions.
    let program: ChatProgram?
    let status: AgentCardStatus?
    let startedBy: ChatAgentOrigin

    var id: CanvasCardID { cardID }
}

@MainActor
protocol ChatAgentDirectory {
    func agents(on board: CanvasBoardState, session: WorkspaceSession) -> [ChatAgentEntry]
}
