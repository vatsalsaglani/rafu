import RafuCore

/// What the place of a reply in the conversation says about its views.
nonisolated struct ChatReplyTurn: Equatable, Sendable {
    /// The last reply of the agent, when no message of the user came after it.
    /// Only a question in this reply is open.
    private(set) var openReply: ChatRow.ID?
    /// The replies after the last message of the user whose last block has no end
    /// line. The agent possibly still writes them.
    private(set) var unfinished: Set<ChatRow.ID> = []
    /// The replies with no message of the user after them.
    private(set) var current: Set<ChatRow.ID> = []

    init() {}

    init(_ rows: [ChatRow]) {
        for row in rows.reversed() {
            switch row.content {
            // It did not reach the agent.
            case .pending(_, _, _, .notSent): continue
            case .user, .pending: return
            case .reply:
                if openReply == nil { openReply = row.id }
                current.insert(row.id)
                if case .notAView(_, .noEndLine, _)? = row.parts.last { unfinished.insert(row.id) }
            default: continue
            }
        }
    }

    /// What the answers of a question in this reply can do. The lane for choice
    /// drafts gives the marked and the sent answer here.
    func choice(in row: ChatRow.ID) -> ChatViewChoiceState {
        row == openReply ? .open(marked: nil) : .earlier
    }
}

nonisolated extension AgentCardStatus {
    /// The agent still works on its answer, or waits for the user in it.
    var isInTurn: Bool {
        switch self {
        case .working, .needsYou: true
        case .failed, .background, .doneUnread, .done, .inactive, .stopped: false
        }
    }
}
