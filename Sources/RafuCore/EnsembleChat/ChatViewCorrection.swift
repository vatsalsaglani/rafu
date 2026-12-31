import Foundation

/// What a reply knows about the views that Rafu asked the agent to write again.
public enum ChatViewCheckState: Equatable, Sendable {
    /// The agent did not answer yet. The numbers of the blocks, from 1.
    case asked(blocks: [Int])
    /// The reply has the new blocks. The first text of each one, by its number.
    /// A new block can be wrong too.
    case corrected(first: [Int: String])

    /// The first text of a block that the agent wrote again.
    public func firstText(ofBlock block: Int) -> String? {
        guard case .corrected(let first) = self else { return nil }
        return first[block]
    }

    public func isAsked(block: Int) -> Bool {
        guard case .asked(let blocks) = self else { return false }
        return blocks.contains(block)
    }
}

extension ChatViewCheckState: ChatRedactedDescription {
    public var redactedSummary: String {
        switch self {
        case .asked(let blocks): "ChatViewCheckState.asked(\(blocks.count) blocks)"
        case .corrected(let first): "ChatViewCheckState.corrected(\(first.count) blocks)"
        }
    }
}

/// Puts corrected `rafu` blocks in the place of the wrong ones.
///
/// A program records three things: the reply, the note of Rafu, and a new reply
/// that is only the corrected blocks. This makes one reply of them. It uses only
/// the session file, so an old conversation reads the same after a restart.
public enum ChatViewCorrection {
    /// A model can write a short sentence before the block. More text is a reply of
    /// its own, and Rafu never hides that.
    static let otherTextBytes = 200

    /// The events with the corrections in their replies, and with no `viewCheck`
    /// event. The same array when there is none.
    public static func applied(to events: [ChatEvent]) -> [ChatEvent] {
        guard events.contains(where: \.isViewCheck) else { return events }
        var result: [ChatEvent] = []
        result.reserveCapacity(events.count)
        /// The reply that a note can name.
        var reply: Int?
        /// The note that no reply answered yet, and the state before it.
        var open: (blocks: [Int], before: ChatViewCheckState?)?

        func giveUp() {
            guard let index = reply, let old = open else { return }
            result[index] = result[index].with(kind: result[index].kind, viewCheck: old.before)
            open = nil
        }

        for event in events {
            switch event.kind {
            case .viewCheck(let blocks):
                giveUp()
                guard let index = reply, names(blocks, wrongBlocksIn: result[index]) else {
                    continue
                }
                open = (blocks, result[index].viewCheck)
                result[index] = result[index].with(
                    kind: result[index].kind, viewCheck: .asked(blocks: blocks))
            case .agentReply:
                if let index = reply, let asked = open,
                    let whole = merged(result[index], with: event, asked)
                {
                    result[index] = whole
                    open = nil
                } else {
                    giveUp()
                    reply = result.count
                    result.append(event)
                }
            // What the agent writes next is an answer to it.
            case .userMessage, .peerMessage, .sessionBoundary:
                giveUp()
                reply = nil
                result.append(event)
            default: result.append(event)
            }
        }
        return result
    }

    private static func names(_ blocks: [Int], wrongBlocksIn event: ChatEvent) -> Bool {
        guard case .agentReply(let text) = event.kind else { return false }
        let all = Self.blocks(of: ChatReplySplitter.pieces(of: text))
        return blocks.allSatisfy { $0 >= 1 && $0 <= all.count && all[$0 - 1].isWrong }
    }

    private struct Block {
        let source: String
        let range: Range<Int>
        let isWrong: Bool
        let isOpen: Bool
    }

    private static func blocks(of pieces: [ChatReplySplitter.Piece]) -> [Block] {
        pieces.compactMap { piece in
            switch piece.part {
            case .text: nil
            case .view(_, let source):
                Block(source: source, range: piece.range, isWrong: false, isOpen: false)
            case .notAView(let source, let reason, _):
                Block(
                    source: source, range: piece.range, isWrong: true,
                    isOpen: reason == .noEndLine)
            }
        }
    }

    /// Nil when the new reply is not exactly the blocks that the note named.
    private static func merged(
        _ event: ChatEvent, with new: ChatEvent,
        _ asked: (blocks: [Int], before: ChatViewCheckState?)
    ) -> ChatEvent? {
        guard case .agentReply(let text) = event.kind, case .agentReply(let answer) = new.kind
        else { return nil }
        let pieces = ChatReplySplitter.pieces(of: answer)
        let answers = blocks(of: pieces)
        let otherBytes = pieces.reduce(0) { sum, piece in
            if case .text(let text) = piece.part { sum + text.utf8.count } else { sum }
        }
        guard answers.count == asked.blocks.count, otherBytes <= otherTextBytes else { return nil }

        let old = blocks(of: ChatReplySplitter.pieces(of: text))
        var first: [Int: String] = [:]
        if case .corrected(let before) = asked.before { first = before }
        var bytes = Array(text.utf8)
        // From the end, so that the ranges before stay right.
        for (number, answer) in zip(asked.blocks, answers).reversed() {
            let block = old[number - 1]
            let source = answer.isOpen ? answer.source + "\n```" : answer.source
            bytes.replaceSubrange(block.range, with: Array(source.utf8))
            if first[number] == nil { first[number] = block.source }
        }
        let whole = String(decoding: bytes, as: UTF8.self)
        guard blocks(of: ChatReplySplitter.pieces(of: whole)).count == old.count else { return nil }
        return event.with(kind: .agentReply(text: whole), viewCheck: .corrected(first: first))
    }
}

extension ChatEvent {
    fileprivate var isViewCheck: Bool {
        if case .viewCheck = kind { true } else { false }
    }
}
