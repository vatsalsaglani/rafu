import AppKit
import Foundation
import RafuCore

/// An answer of the user from a view in a reply, as the text for the message
/// field.
nonisolated struct ChatAnswer: Equatable, Sendable {
    enum Source: Equatable, Sendable {
        /// One answer of a question in the reply `row`.
        case choice(row: ChatRow.ID, question: ChatViewBlock, id: String)
        /// The form of a rich view.
        case view(ChatViewName)
        /// The number of a sound of a reply.
        case sound
    }

    /// From `ChatAnswerDraft`.
    let text: String
    /// The question, or the title of the view.
    let title: String
    let source: Source
    /// The agent that asked. It gets the answer, whatever chat is open.
    let card: CanvasCardID
}

extension ChatAnswer: ChatRedactedDescription {
    var redactedSummary: String { "ChatAnswer(\(text.utf8.count) bytes)" }
}

/// How an answer from a view gets into the message field. It is a draft: only
/// the user sends it. The text is the text of the user, also for the voice.
extension ChatScreenModel {
    private static let writtenLimit = 8

    /// Puts an answer in the message field as one undo step, and gives the field
    /// the keyboard. It sends nothing and starts no agent.
    ///
    /// The answer that is there now goes, while its text is as Rafu wrote it. It
    /// goes below any other text.
    func putAnswer(_ answer: ChatAnswer) throws(ChatAnswerDraftError) {
        try ChatAnswerDraft.check(answer.text)
        focusField()
        whenFieldTextIsComplete { [self] in
            let all = NSRange(location: 0, length: (draft as NSString).length)
            let old = self.answer.map { (draft as NSString).range(of: $0.text) }
            writtenAnswers.removeAll { $0.text == answer.text }
            writtenAnswers.append(answer)
            if writtenAnswers.count > Self.writtenLimit { writtenAnswers.removeFirst() }
            if let old, old.location != NSNotFound {
                if self.answer?.text != answer.text { write(answer.text, at: old) }
            } else if draft.allSatisfy(\.isWhitespace) {
                write(answer.text, at: all)
            } else {
                write(
                    (draft.last?.isNewline == true ? "" : "\n") + answer.text,
                    at: NSRange(location: all.length, length: 0))
            }
            answerDraftChanged()
            answerLanding += 1
        }
    }

    /// Puts the answer to a question of a reply in the message field.
    func putAnswer(
        _ choice: ChatViewBlock.Answer, to question: ChatViewBlock, in row: ChatRow.ID,
        of card: CanvasCardID
    ) throws(ChatAnswerDraftError) {
        let title = question.title ?? ""
        try putAnswer(
            ChatAnswer(
                text: ChatAnswerDraft.text(question: title, answer: choice), title: title,
                source: .choice(row: row, question: question, id: choice.id), card: card))
    }

    /// Takes the answer out of the message. The other text stays.
    func removeAnswer() {
        focusField()
        whenFieldTextIsComplete { [self] in
            guard let answer else { return }
            let text = draft as NSString
            var range = text.range(of: answer.text)
            guard range.location != NSNotFound else { return }
            // Its line goes too.
            if range.location > 0 {
                let before = text.rangeOfComposedCharacterSequence(at: range.location - 1)
                if text.substring(with: before) == "\n" { range = NSUnionRange(before, range) }
            } else if NSMaxRange(range) < text.length {
                let after = text.rangeOfComposedCharacterSequence(at: NSMaxRange(range))
                if text.substring(with: after).allSatisfy(\.isWhitespace) {
                    range = NSUnionRange(range, after)
                }
            }
            write("", at: range)
        }
    }

    /// Return in an answer, or in a comment, moves the keyboard to the field. When the user holds
    /// the key, its repeats come to the field, and they must not send.
    ///
    /// - Returns: True when the field does not get the key.
    func stopsRepeatedReturn(_ event: NSEvent) -> Bool {
        (answer != nil || !quotes.quotes.isEmpty) && event.isARepeat
            && [36, 76].contains(event.keyCode)
            && !event.modifierFlags.contains(.shift)
    }

    func forgetAnswers() {
        writtenAnswers = []
        answer = nil
    }

    /// The text decides, so that it is right also after Undo and Redo, and after
    /// a message that was not sent came back.
    func answerDraftChanged() {
        guard !writtenAnswers.isEmpty else { return }
        let shown = writtenAnswers.last { draft.contains($0.text) }
        if shown != answer { answer = shown }
    }

    func answerAgent(in agents: [ChatAgentEntry]) -> ChatAgentEntry? {
        answer.flatMap { answer in agents.first { $0.id == answer.card } }
    }
}
