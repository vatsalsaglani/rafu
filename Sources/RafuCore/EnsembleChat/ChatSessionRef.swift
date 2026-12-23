import Foundation

/// One session of one program, and the local file that records it.
public struct ChatSessionRef: Hashable, Sendable {
    public let program: ChatProgram
    /// The program's own session id.
    public let sessionID: String
    public let fileURL: URL

    public init(program: ChatProgram, sessionID: String, fileURL: URL) {
        self.program = program
        self.sessionID = sessionID
        self.fileURL = fileURL
    }
}

/// Why a terminal now has this session.
public enum ChatSessionChange: Hashable, Sendable {
    case started
    /// `/clear` made a new session. `previous` is nil when the new file does
    /// not name the old session. No program is known to name it: Claude Code's
    /// `derived-from` record was seen only after a compaction, so that record
    /// alone does not prove a `/clear`.
    case cleared(previous: String?)
    /// The same session id and file, with new lines appended.
    case resumed
}
