import RafuCore

/// What the place of a reply in the conversation says about its views.
nonisolated struct ChatReplyTurn: Equatable, Sendable {
    /// The last reply of the agent, when no message of the user came after it.
    /// Only a question in this reply is open.
    private(set) var openReply: ChatRow.ID?
    /// The replies after the last message of the user whose last block has no end
    /// line. The agent possibly still writes them.
    private(set) var unfinished: Set<ChatRow.ID> = []
    /// The questions that a message of the user answers. The conversation itself
    /// says so, so it is right also after a restart.
    private(set) var answered: [Answered] = []

    struct Answered: Equatable, Sendable {
        let row: ChatRow.ID
        let question: ChatViewBlock
        let id: String
    }
    /// The rich views whose form a message of the user answers. Also from the
    /// conversation itself.
    private(set) var answeredViews: Set<ChatViewName> = []
    /// The replies with no message of the user after them.
    private(set) var current: Set<ChatRow.ID> = []

    init() {}

    init(_ rows: [ChatRow]) {
        (answered, answeredViews) = Self.answered(in: rows)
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

    /// A message answers the last question before it that has this answer: an
    /// agent can ask the same thing again.
    private static func answered(in rows: [ChatRow]) -> ([Answered], Set<ChatViewName>) {
        var asked: [(row: ChatRow.ID, question: ChatViewBlock)] = []
        var answered: [Answered] = []
        var views: [(name: ChatViewName, title: String)] = []
        var answeredViews: Set<ChatViewName> = []
        for row in rows {
            let message: String
            switch row.content {
            case .reply:
                for case .view(let block, _) in row.parts {
                    if case .view(let name) = block.content, let title = block.title {
                        views.append((name, title))
                    } else if block.kind == .choice {
                        asked.append((row.id, block))
                    }
                }
                continue
            case .pending(_, _, _, .notSent): continue
            case .user(let text, _, .user), .pending(let text, _, .user, _): message = text
            default: continue
            }
            answeredViews.formUnion(ChatAnswerDraft.answeredViews(in: message, among: views))
            // One search is all that a message costs which answers nothing.
            guard !asked.isEmpty, message.contains("I choose ") else { continue }
            for index in asked.indices.reversed() {
                let (row, question) = asked[index]
                guard let id = ChatAnswerDraft.answer(in: message, to: question) else { continue }
                answered.append(Answered(row: row, question: question, id: id))
                asked.remove(at: index)
                break
            }
        }
        return (answered, answeredViews)
    }

    /// What the answers of a question in this reply can do.
    ///
    /// - Parameter draft: The answer that is in the message field now.
    func choice(
        _ question: ChatViewBlock, in row: ChatRow.ID, draft: ChatAnswer? = nil
    ) -> ChatViewChoiceState {
        if let sent = answered.first(where: { $0.row == row && $0.question == question }) {
            return .answered(sent.id)
        }
        guard row == openReply else { return .earlier }
        if case .choice(row, question, let id)? = draft?.source { return .open(marked: id) }
        return .open(marked: nil)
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
