import Foundation
import RafuCore

/// Who started an agent.
nonisolated enum ChatAgentOrigin: Hashable, Sendable {
    case user
    case agent(name: String)
    /// The board has no record, for example a board from an older Rafu.
    case unknown
}

/// What the terminal of an agent does now.
nonisolated enum ChatAgentRunState: Hashable, Sendable {
    case running
    /// Rafu can start the terminal again.
    case stopped
    case cannotStart
    /// The card is there, its terminal is not: it was closed, or the board
    /// came from a file.
    case noTerminal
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
    let runState: ChatAgentRunState
    /// The program that the node was added for. Nil when the board has no record.
    let startedProgram: ConductorCLIID?
    /// Rafu sees an agent in the terminal, not only a shell.
    let isAgentSeen: Bool
    /// The agent runs or its start line waits, and it cannot take a message yet.
    var isStarting = false
    /// It has no card yet: the first message from the board adds it. A choice of
    /// a model is then for that start.
    var isNew = false
    /// The title of the conversation that the terminal shows, for the user only.
    /// A message and an agent never get it.
    var conversationTitle: String?

    var id: CanvasCardID { cardID }

    func startedBy(_ origin: ChatAgentOrigin) -> ChatAgentEntry {
        ChatAgentEntry(
            cardID: cardID, controllerID: controllerID, name: name, mention: mention, cli: cli,
            program: program, status: status, startedBy: origin, runState: runState,
            startedProgram: startedProgram, isAgentSeen: isAgentSeen, isStarting: isStarting,
            isNew: isNew)
    }
}

@MainActor
protocol ChatAgentDirectory {
    func agents(on board: CanvasBoardState, session: WorkspaceSession) -> [ChatAgentEntry]
}
