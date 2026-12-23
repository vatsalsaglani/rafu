import Foundation
import RafuCore

/// Types a message of the user into an agent's visible terminal, also while
/// the agent works. It never logs or keeps the text.
@MainActor
struct ChatMessageSender: ChatMessageSending {
    nonisolated static let maximumBytes = 4_096

    nonisolated static let attachmentsReason = "Attachments are not available yet"
    nonisolated static let emptyReason = "Write a message first."
    nonisolated static let lineReason = "A message cannot contain tabs or other control characters."
    nonisolated static let sizeReason = "The message is too long. The limit is 4,096 bytes."
    nonisolated static let stoppedReason =
        "This agent's terminal is stopped. Start it, then send again."
    nonisolated static let noAgentReason =
        "No agent runs in this terminal. Start the agent, then send again."
    nonisolated static let approvalReason =
        "The agent waits for an approval. Answer it first, then send the message."

    /// What the terminal can take now.
    enum Readiness {
        case ready
        case stopped
        /// The terminal is at a shell prompt, which would run the text as a command.
        case noAgent
        /// The agent shows an approval question. The Return after a message
        /// would answer it.
        case approval
    }

    var now: @MainActor () -> Date = { Date() }
    var readiness: @MainActor (WorkspaceTerminalController) -> Readiness = Self.liveReadiness
    var type: @MainActor (WorkspaceTerminalController, String) -> Bool = { $0.sendReply($1) }

    func send(
        _ text: String, attachments: [ChatAttachmentRef], to card: CanvasCardID,
        on board: CanvasBoardState, session: WorkspaceSession
    ) -> ChatSendResult {
        guard attachments.isEmpty else { return .refused(Self.attachmentsReason) }
        guard let target = board.cards.first(where: { $0.id == card }),
            case .terminal(let groupID) = target.content
        else { return .refused(Self.stoppedReason) }
        let agents = ChatBoardAgentDirectory().agents(on: board, session: session)
        let line = Self.typedLine(
            text, target: CanvasBridgePeer.mention(for: target.title),
            agents: Set(agents.map(\.mention)))
        if let reason = Self.refusal(for: line) { return .refused(reason) }
        guard
            let pane = session.terminal.terminalGroup(groupID)?.panes.first,
            let controller = session.terminal.terminalController(for: pane.id)
        else { return .refused(Self.stoppedReason) }
        switch readiness(controller) {
        case .ready: break
        case .stopped: return .refused(Self.stoppedReason)
        case .noAgent: return .refused(Self.noAgentReason)
        case .approval: return .refused(Self.approvalReason)
        }
        guard type(controller, line) else { return .refused(Self.stoppedReason) }
        return .sent(ChatPendingMessage(text: line, sentAt: now()))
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
    /// an emoji can contain one.
    static func refusal(for text: String) -> String? {
        guard !text.allSatisfy(\.isWhitespace) else { return emptyReason }
        guard text.utf8.count <= maximumBytes else { return sizeReason }
        let hasBreak = text.unicodeScalars.contains {
            switch $0.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: true
            default: false
            }
        }
        return hasBreak ? lineReason : nil
    }

    private static func liveReadiness(_ controller: WorkspaceTerminalController) -> Readiness {
        let tracked = AgentActivityStore.shared.trackedSession(for: controller)
        let waits =
            tracked?.state == .waitingForPermission
            && tracked?.isAttentionStale(at: AgentActivityStore.shared.now) == false
        return readiness(
            isLive: controller.hasLiveProcess,
            runsAgent: controller.resolvedAgentProvider != nil
                || CanvasLiveBridge.shared.connectedProvider(controllerID: controller.id) != nil,
            waitsForApproval: waits
                || AgentRequestStore.shared.current(for: controller.id) != nil)
    }

    static func readiness(isLive: Bool, runsAgent: Bool, waitsForApproval: Bool) -> Readiness {
        guard isLive else { return .stopped }
        guard runsAgent else { return .noAgent }
        return waitsForApproval ? .approval : .ready
    }
}
