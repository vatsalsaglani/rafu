import Foundation

/// One item of a conversation, in a form that is the same for each program.
///
/// Not `Codable` on purpose: message text is never written to disk.
public struct ChatEvent: Identifiable, Equatable, Sendable {
    /// Where the event is in its session. The same line always gives the same
    /// id, so a second read of a file does not make new items.
    public struct ID: Hashable, Sendable {
        public let sessionID: String
        /// The zero-based number of the line in the session file.
        public let line: UInt64
        /// Tells apart the events that come from one line, from zero.
        public let part: Int

        public init(sessionID: String, line: UInt64, part: Int = 0) {
            self.sessionID = sessionID
            self.line = line
            self.part = part
        }
    }

    public enum Kind: Equatable, Sendable {
        /// Text the user sent. A message from another agent is `peerMessage`,
        /// and a compaction summary is `compaction`, also when the program
        /// records them as a user line.
        case userMessage(text: String, attachments: [ChatAttachmentRef])
        /// A whole reply block. No program records partial text.
        case agentReply(text: String)
        /// `text` is nil when the program records an empty thinking block.
        case thinking(text: String?)
        case step(ChatStep)
        /// A report about a subagent of the same program.
        case subagent(ChatSubagent)
        /// A report about a command or a monitor that runs in the background. It
        /// takes the place of the step that started it.
        case backgroundTask(ChatBackgroundTask)
        /// Files that the agent gave to the user. It takes the place of the step
        /// that shared them.
        case sharedFiles(ChatSharedFiles)
        case taskList([ChatTask])
        case peerMessage(ChatPeerMessage)
        /// A diagram that the agent asked for. It comes from Rafu, not from a file.
        case boardChange(ChatBoardChange)
        case compaction(summary: String?)
        case sessionBoundary(ChatSessionChange)
        case usage(ChatUsage)
        /// The model changed. `ChatConversationViewing.settings` keeps the newest
        /// one, and the event itself does not go in the list of events.
        case settings(ChatAgentSettings)
        /// A new title of the conversation. As `settings`, it does not go in the
        /// list of events: `ChatConversationViewing.title` keeps it.
        case title(ChatSessionTitle)
        case notice(String)
        /// Rafu asked the agent to write these `rafu` blocks of its last reply again
        /// (1 is the first): see `ChatViewCheckNote`. `ChatViewCorrection` takes it
        /// out of the list, so no list for the user has it.
        case viewCheck(blocks: [Int])
    }

    public let id: ID
    /// The position in the conversation. Always set and always rising, also
    /// across a `/clear`. Sort by this and not by `timestamp`.
    public let order: UInt64
    /// Nil when the program records no time (Grok Build).
    public let timestamp: Date?
    public let kind: Kind
    /// Where the program worked when it wrote a reply: its relative paths start there.
    /// Nil for each other kind, and when the program does not record it in its lines
    /// (Antigravity and Grok Build).
    public let folder: String?
    /// Only for a reply with a view that Rafu asked the agent to write again.
    public let viewCheck: ChatViewCheckState?

    public init(
        id: ID, order: UInt64, timestamp: Date?, kind: Kind, folder: String? = nil,
        viewCheck: ChatViewCheckState? = nil
    ) {
        self.folder = folder
        self.viewCheck = viewCheck
        self.id = id
        self.order = order
        self.timestamp = timestamp
        self.kind = kind
    }

    /// The same event with another text or another state.
    public func with(kind: Kind, viewCheck: ChatViewCheckState?) -> ChatEvent {
        ChatEvent(
            id: id, order: order, timestamp: timestamp, kind: kind, folder: folder,
            viewCheck: viewCheck)
    }

    /// The UTF-8 size of all text in the event, for the buffer limit.
    public var textByteCount: Int { kind.textByteCount }
}

extension ChatEvent: ChatRedactedDescription {
    public var redactedSummary: String { "ChatEvent(\(kind.redactedSummary))" }
}

extension ChatEvent.Kind: ChatRedactedDescription {
    public var textByteCount: Int {
        switch self {
        case .userMessage(let text, let attachments):
            text.utf8.count + attachments.reduce(0) { $0 + $1.path.utf8.count }
        case .agentReply(let text), .notice(let text): text.utf8.count
        case .thinking(let text), .compaction(let text): text?.utf8.count ?? 0
        case .step(let step): step.textByteCount
        case .subagent(let subagent): subagent.textByteCount
        case .backgroundTask(let task): task.textByteCount
        case .sharedFiles(let shared): shared.textByteCount
        case .taskList(let tasks): tasks.reduce(0) { $0 + $1.title.utf8.count }
        case .peerMessage(let message): message.textByteCount
        case .boardChange(let change): change.textByteCount
        case .sessionBoundary, .usage, .settings, .title, .viewCheck: 0
        }
    }

    public var redactedSummary: String {
        switch self {
        case .userMessage(_, let attachments):
            "userMessage, \(textByteCount) bytes, \(attachments.count) attachments"
        case .agentReply: "agentReply, \(textByteCount) bytes"
        case .thinking: "thinking, \(textByteCount) bytes"
        case .step: "step, \(textByteCount) bytes"
        case .subagent: "subagent, \(textByteCount) bytes"
        case .backgroundTask: "backgroundTask, \(textByteCount) bytes"
        case .sharedFiles(let shared): shared.redactedSummary
        case .taskList(let tasks): "taskList, \(tasks.count) tasks"
        case .peerMessage: "peerMessage, \(textByteCount) bytes"
        case .boardChange: "boardChange, \(textByteCount) bytes"
        case .compaction: "compaction, \(textByteCount) bytes"
        case .sessionBoundary: "sessionBoundary"
        case .usage: "usage"
        case .settings: "settings"
        case .title: "title"
        case .notice: "notice, \(textByteCount) bytes"
        case .viewCheck(let blocks): "viewCheck, \(blocks.count) blocks"
        }
    }
}

/// One entry of an agent's task list.
public struct ChatTask: Equatable, Sendable {
    public enum State: Hashable, Sendable {
        case pending
        case inProgress
        case completed
        /// The program recorded a state that Rafu does not know.
        case other
    }

    public let title: String
    public let state: State

    public init(title: String, state: State) {
        self.title = title
        self.state = state
    }
}

extension ChatTask: ChatRedactedDescription {
    public var redactedSummary: String { "ChatTask(\(title.utf8.count) bytes)" }
}
