import Foundation

/// A live feed of one agent's conversation.
public protocol ChatSource: Sendable {
    var program: ChatProgram { get }
    var capabilities: ChatCapabilities { get }
    /// The conversation from now on. The stream ends when the source stops;
    /// a consumer stops the source when it cancels its task.
    func updates() -> AsyncStream<ChatSourceUpdate>
}

public enum ChatSourceUpdate: Equatable, Sendable {
    /// New events, in `order`.
    case appended([ChatEvent])
    case sessionChanged(ChatSessionRef, ChatSessionChange)
    /// The events so far are not valid (for example, the file was replaced).
    /// Remove them; the source sends the conversation again.
    case reset
    case problem(ChatSourceProblem)
}

/// Why a source cannot show the conversation. No case carries file text.
public enum ChatSourceProblem: Error, Hashable, Sendable {
    /// No session file is known for the agent.
    case sessionNotFound
    /// Claude Code's hooks are not connected. They are the only way Rafu knows
    /// its session, so the user must connect them first.
    case claudeCodeHooksNotConnected
    case fileUnreadable
    /// The file does not have the form that Rafu knows, for example after an
    /// update of the program.
    case formatNotRecognized
}

/// Finds the session that a running agent holds. It uses the process, never a
/// title or a guess from the folder.
public protocol ChatSessionLocator: Sendable {
    /// Nil when the session is not known.
    func currentSession(agentProcessID: Int32) async -> ChatSessionRef?
}
