import Foundation
import RafuCore

/// Types a message of the user into an agent's visible terminal, also while
/// the agent works. It starts a stopped agent, and holds a message that the
/// terminal cannot take yet (`ChatSendQueue`). It never logs the text.
@MainActor
struct ChatMessageSender: ChatMessageSending {
    nonisolated static let maximumBytes = ChatAttachmentLine.maximumBytes

    /// The programs that get the line without tags. The tags are not proven with
    /// each program: add one here when it does not take them.
    nonisolated static let programsWithoutTags: Set<ConductorCLIID> = []

    nonisolated static let countReason =
        "One message can have \(ChatAttachmentLimits.countPerMessage) files."
    nonisolated static let emptyReason = "Write a message first."
    nonisolated static let lineReason = "A message cannot contain tabs or other control characters."
    nonisolated static let sizeReason = "The message is too long. The limit is 4,096 bytes."
    nonisolated static let stoppedReason =
        "The terminal of this agent is not running."
    nonisolated static let noAgentReason =
        "Rafu does not see an agent in this terminal yet. Look at the terminal, then send again."
    nonisolated static let fullReason =
        "8 messages already wait for this agent. Look at its terminal."

    var now: @MainActor () -> Date = { Date() }
    var readiness: @MainActor (WorkspaceTerminalController) -> ChatTerminalReadiness.State = {
        ChatTerminalReadiness.shared.state(of: $0, readsScreen: true)
    }
    var isNewStart: @MainActor (WorkspaceTerminalController) -> Bool = {
        ChatTerminalReadiness.shared.isNewStart($0)
    }
    var owesReturn: @MainActor (WorkspaceTerminalController) -> Bool = { $0.isReturnPending }
    var isChangingSettings: @MainActor (CanvasCardID) -> Bool = {
        ChatAgentSettingsStore.shared.isChanging($0)
    }
    var type: @MainActor (WorkspaceTerminalController, String) -> Bool = {
        ChatTerminalReadiness.shared.type($1, into: $0)
    }
    var start: @MainActor (ChatAgentEntry, CanvasBoardState, WorkspaceSession) -> Bool = {
        ChatAgentActions.start($0, on: $1, session: $2)
    }
    var records: ChatStartRecords = .shared
    var queue: ChatSendQueue = .shared
    /// The rich views of the agent do not change after a message of the user.
    var closeViews: @MainActor (CanvasCardID, CanvasID) -> Void = ChatRichViews.closeLive

    /// The one way for each message of the user: the chat, the message field of
    /// the board, and the voice.
    func send(
        _ text: String, attachments: [ChatAttachmentRef], quotes: [ChatQuote],
        frame: CanvasCardID?, to card: CanvasCardID, on board: CanvasBoardState,
        session: WorkspaceSession
    ) -> ChatSendResult {
        let result = deliver(
            text, attachments: attachments, quotes: quotes, frame: frame, to: card, on: board,
            session: session)
        switch result {
        // The chat shows a held message below the reply too, so the view in that
        // reply is an earlier one now. The queue closes a view that comes while
        // the message waits.
        case .sent, .held: closeViews(card, board.id)
        case .refused: break
        }
        return result
    }

    private func deliver(
        _ text: String, attachments: [ChatAttachmentRef], quotes: [ChatQuote],
        frame: CanvasCardID?, to card: CanvasCardID, on board: CanvasBoardState,
        session: WorkspaceSession
    ) -> ChatSendResult {
        guard attachments.count <= ChatAttachmentLimits.countPerMessage else {
            return .refused(Self.countReason)
        }
        guard let target = board.cards.first(where: { $0.id == card }),
            case .terminal = target.content
        else { return .refused(Self.stoppedReason) }
        let agents = ChatBoardAgentDirectory().agents(on: board, session: session)
        let words = Self.typedLine(
            text, quotes: quotes, frame: frame,
            target: CanvasBridgePeer.mention(for: target.title), agents: Set(agents.map(\.mention)))
        let cli = agents.first { $0.id == card }?.cli
        if let reason = Self.refusal(
            for: words, attachments: attachments, quoteCount: quotes.count, cli: cli)
        {
            return .refused(reason)
        }
        let line = Self.line(words, attachments: attachments, cli: cli)
        func message(_ state: ChatPendingMessage.State) -> ChatPendingMessage {
            ChatPendingMessage(
                text: line, displayText: text.trimmingCharacters(in: .whitespacesAndNewlines),
                attachments: attachments, quotes: quotes, sentAt: now(), state: state)
        }

        let controller = ChatSendQueue.controller(of: card, on: board, session: session)
        let state = controller.map(readiness) ?? .stopped
        let waiting = queue.count(for: card)
        // Another line of Rafu is not complete, so this one waits for its turn. A
        // change of the model can also show a question, which a Return answers.
        let isFree =
            waiting == 0 && controller.map(owesReturn) == false
            && board.pendingTerminalLineCount(for: card) == 0 && !isChangingSettings(card)
        if state == .ready, isFree, let controller, !isNewStart(controller) {
            guard type(controller, line) else { return .refused(Self.stoppedReason) }
            return .sent(message(.waiting))
        }
        guard waiting < ChatSendQueue.limit else { return .refused(Self.fullReason) }
        let reason: ChatPendingMessage.HoldReason
        switch state {
        case .ready: reason = isFree ? .starting : .otherLine
        case .starting: reason = .starting
        case .question: reason = .question
        case .approval: reason = .approval
        case .noAgent:
            // At a shell prompt with no start on its way, nothing would come.
            guard isStarting(card, on: board) else { return .refused(Self.noAgentReason) }
            reason = .starting
        case .stopped:
            if records.isStarting(card) {
                reason = .starting
            } else {
                guard let agent = agents.first(where: { $0.id == card }),
                    ChatAgentActions.offersStart(agent)
                else { return .refused(Self.stoppedReason) }
                guard start(agent, board, session) else {
                    return .refused(ChatAgentActions.cannotStart(agent))
                }
                reason = .stopped
            }
        }
        let held = message(.held(reason))
        queue.add(held, to: card, on: board, session: session)
        return .held(held)
    }

    /// The shell runs, and the line that starts the agent waits or was just typed.
    private func isStarting(_ card: CanvasCardID, on board: CanvasBoardState) -> Bool {
        let hasLines = board.pendingTerminalLineCount(for: card) > 0
        return hasLines
            || ChatStartHealth.resolve(
                record: records[card], runState: .running, isStarting: records.isStarting(card),
                isAgentSeen: false, hasPendingLines: hasLines, now: now()) == .starting
    }

    /// The complete line for one program. Each other part of Rafu gets it here.
    nonisolated static func line(
        _ words: String, attachments: [ChatAttachmentRef], cli: ConductorCLIID?,
        withoutTags: Set<ConductorCLIID> = programsWithoutTags
    ) -> String {
        let form: ChatAttachmentLine.Form =
            cli.map(withoutTags.contains) == true ? .plain : .tagged
        return ChatAttachmentLine.make(text: words, attachments: attachments, form: form)
    }

    /// `typedLine(_:target:agents:)` with the quotes in it and the node ID of the
    /// frame at the end. The mentions come first: a quote is not text of the user, and
    /// one with an "@" of an agent is a file.
    static func typedLine(
        _ text: String, quotes: [ChatQuote] = [], frame: CanvasCardID?, target: String,
        agents: Set<String>
    ) -> String {
        let words = ChatQuoteLine.make(
            text: typedLine(text, target: target, agents: agents), quotes: quotes)
        return frame.map { ChatFrameLine.make(text: words, frameID: $0.rawValue) } ?? words
    }

    /// The one line to type: line breaks become one space, a leading mention of
    /// the target goes away, and each other mention of an agent loses its "@".
    /// An agent program opens its own file list for a typed "@"; every other "@"
    /// is the user's own and stays. Mentions are lowercase (`CanvasBridgePeer`).
    static func typedLine(_ text: String, target: String, agents: Set<String>) -> String {
        let breaks: Set<Character> = ["\n", "\r", "\r\n", "\u{85}", "\u{2028}", "\u{2029}"]
        var rest = text.split(whereSeparator: breaks.contains)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " ")) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")[...]
        if let handle = mention(at: rest.startIndex, in: rest), handle.lowercased() == target {
            rest = rest.dropFirst(handle.count)
            if let next = rest.first, next == "," || next == ":" { rest = rest.dropFirst() }
            rest = rest.drop { $0 == " " }
        }
        let known = agents.union([target])
        var result = ""
        var index = rest.startIndex
        while index < rest.endIndex {
            if let handle = mention(at: index, in: rest), known.contains(handle.lowercased()) {
                result += handle.dropFirst()
                index = handle.endIndex
            } else {
                result.append(rest[index])
                index = rest.index(after: index)
            }
        }
        return result
    }

    /// The whole word `@handle` that starts at `index`. `nil` inside an address
    /// (`me@lead`) and for a path (`@lead/a.swift`, `@lead.swift`).
    private static func mention(at index: String.Index, in text: Substring) -> Substring? {
        func isWord(_ character: Character) -> Bool { character.isLetter || character.isNumber }
        guard index < text.endIndex, text[index] == "@" else { return nil }
        if index > text.startIndex {
            let before = text[text.index(before: index)]
            guard !isWord(before), !"._-/@".contains(before) else { return nil }
        }
        let start = text.index(after: index)
        let end = text[start...].firstIndex { !isWord($0) && $0 != "-" } ?? text.endIndex
        guard end > start else { return nil }
        if end < text.endIndex {
            guard !"/_@".contains(text[end]) else { return nil }
            let after = text.index(after: end)
            if text[end] == ".", after < text.endIndex, isWord(text[after]) { return nil }
        }
        return text[index..<end]
    }

    /// Why the line cannot be typed, or `nil`. Format characters are allowed:
    /// an emoji can contain one. A message can have files and no text.
    static func refusal(
        for text: String, attachments: [ChatAttachmentRef] = [], quoteCount: Int = 0,
        cli: ConductorCLIID? = nil
    ) -> String? {
        guard !attachments.isEmpty || !text.allSatisfy(\.isWhitespace) else { return emptyReason }
        let byteCount = line(text, attachments: attachments, cli: cli).utf8.count
        guard byteCount <= maximumBytes else {
            return attachments.isEmpty && quoteCount == 0
                ? sizeReason
                : sizeReason(byteCount, files: attachments.count, quotes: quoteCount)
        }
        let hasBreak = text.unicodeScalars.contains {
            switch $0.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: true
            default: false
            }
        }
        return hasBreak ? lineReason : nil
    }

    static func sizeReason(_ byteCount: Int, files: Int, quotes: Int = 0) -> String {
        let bytes = byteCount.formatted(.number.locale(Locale(identifier: "en_US")))
        let paths = files == 1 ? "its file path" : "its \(files) file paths"
        let texts = quotes == 1 ? "its quote" : "its \(quotes) quotes"
        let parts =
            files == 0
            ? "The message and \(texts)"
            : quotes == 0 ? "The message and \(paths)" : "The message, \(texts) and \(paths)"
        let less = files == 0 ? "a quote" : quotes == 0 ? "a file" : "a quote or a file"
        return
            "\(parts) are \(bytes) of 4,096 bytes. Remove \(less) or make the text shorter."
    }
}
