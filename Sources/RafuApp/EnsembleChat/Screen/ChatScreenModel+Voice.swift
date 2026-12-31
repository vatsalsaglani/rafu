import Foundation
import RafuCore

/// How the voice writes and sends in the field. Each change of the text goes
/// through the same path as `insert(_:)`, so it is one undo step.
extension ChatScreenModel {
    /// Rafu's message is in the field as Rafu wrote it.
    var isVoiceDraft: Bool {
        !isDraftEmpty && voice.written?.revision == draftRevision
    }

    // MARK: Write

    struct VoiceWrite {
        let text: String
        let mode: VoiceChatDraftRequest.Mode
        let position: Int
        /// Nil when the name fits more than one agent.
        let card: CanvasCardID?
        var choices: [CanvasCardID] = []
        /// The turn of the voice now.
        let turn: Int
        /// A window shows the field now.
        let isVisible: Bool
        var now = Date()
    }

    /// Puts the message in the field, or beside it when the text there is the
    /// user's. It never changes a text of the user.
    func write(_ message: VoiceWrite) -> ChatVoiceDraft.Place {
        let isWritten = isVoiceDraft
        let waiting = ChatWaitingMessage.Kind.next(position: max(2, message.position))
        let place = ChatVoiceDraft.place(
            .init(
                isEmpty: draft.allSatisfy(\.isWhitespace), isWritten: isWritten,
                isEdited: voice.isEdited, isComposing: isComposing,
                sinceTyped: userTypedAt.map { message.now.timeIntervalSince($0) },
                isForOtherAgentInTurn: isWritten && voice.written?.shownAt == message.turn
                    && message.card != nil && voice.written?.card != nil
                    && voice.written?.card != message.card,
                waitingCount: voice.waiting.count,
                replacesWaiting: message.position > 1
                    && voice.waiting.contains { $0.kind == waiting }),
            mode: message.mode, position: message.position)
        let shownAt = message.isVisible ? message.turn : nil
        switch place {
        case .field:
            writeInField(
                message.text, appends: message.mode == .append && isWritten, card: message.card,
                choices: message.choices, shownAt: shownAt)
        case .next, .held:
            // With no agent there is nothing that a slip can name.
            guard let card = message.card else { return .edited }
            if place == .next, message.position > 1 {
                voice.waiting.removeAll { $0.kind == waiting }
            }
            voice.waiting.append(
                ChatWaitingMessage(
                    kind: place == .held ? .held : waiting, text: message.text, card: card,
                    shownAt: shownAt))
        case .edited, .full: break
        }
        return place
    }

    private func writeInField(
        _ text: String, appends: Bool, card: CanvasCardID?, choices: [CanvasCardID], shownAt: Int?
    ) {
        endVoiceHold(.changed)
        let before = ChatVoiceDraft.Before(
            text: draft, target: voice.target, choices: voice.choices,
            written: isVoiceDraft ? voice.written : nil)
        let end = (draft as NSString).length
        writeByVoice(
            text,
            at: appends ? NSRange(location: end, length: 0) : NSRange(location: 0, length: end))
        voice.before = before
        voice.target = card
        voice.choices = choices
        voice.isEdited = false
        voice.written = .init(revision: draftRevision, card: card, shownAt: shownAt)
        voice.note = nil
        voice.landing += 1
    }

    /// Puts back the text from before the last write of Rafu.
    func undoVoice() {
        guard let before = voice.before else { return }
        writeByVoice(before.text, at: NSRange(location: 0, length: (draft as NSString).length))
        voice.before = nil
        voice.taken = nil
        voice.isEdited = false
        voice.target = before.target
        voice.choices = before.choices
        voice.written = before.written.map {
            .init(revision: draftRevision, card: $0.card, shownAt: $0.shownAt)
        }
    }

    /// Removes what Rafu wrote. Nil when only text of the user is there.
    func clearVoice() -> Int? {
        var removed = voice.waiting.count
        voice.waiting = []
        if isVoiceDraft {
            writeByVoice("", at: NSRange(location: 0, length: (draft as NSString).length))
            removed += 1
        }
        return removed == 0 && !isDraftEmpty ? nil : removed
    }

    // MARK: Waiting messages

    func removeWaiting(_ message: ChatWaitingMessage) {
        voice.waiting.removeAll { $0.id == message.id }
    }

    /// The user puts a waiting message below the text of the field.
    func take(_ message: ChatWaitingMessage) {
        guard voice.waiting.contains(message) else { return }
        whenFieldTextIsComplete { [self] in
            removeWaiting(message)
            guard !draft.allSatisfy(\.isWhitespace) else {
                writeInField(
                    message.text, appends: false, card: message.card, choices: [],
                    shownAt: message.shownAt)
                return
            }
            let before = ChatVoiceDraft.Before(
                text: draft, target: voice.target, choices: voice.choices,
                written: isVoiceDraft ? voice.written : nil)
            let end = (draft as NSString).length
            writeByVoice("\n" + message.text, at: NSRange(location: end, length: 0))
            let start = (draft as NSString).length - (message.text as NSString).length
            // A text with a part of the user is the user's: only he sends it.
            voice.written = nil
            voice.isEdited = true
            voice.before = before
            voice.target = message.card
            voice.choices = []
            voice.taken = NSRange(location: start, length: (message.text as NSString).length)
        }
    }

    /// After a send, the first message that waits for its turn is next.
    func showNextWaiting() {
        guard draft.isEmpty,
            let next = voice.waiting.first(where: { $0.kind != .held })
        else { return }
        removeWaiting(next)
        writeInField(
            next.text, appends: false, card: next.card, choices: [],
            shownAt: isFieldVisible ? voiceTurn() : nil)
        // The text from before is a message that is sent.
        voice.before = nil
    }

    // MARK: Send

    enum VoiceSendGuard: Equatable {
        case ready
        case nothing
        /// The user did not speak after the text was in view.
        case notHeard
        case changed
        case notShown
    }

    /// The first two guards of a send by voice: the user spoke after he could
    /// read the message, and the message is still the same.
    func voiceSendGuard(
        turn: Int, isVisible: Bool, agents: [ChatAgentEntry]
    ) -> VoiceSendGuard {
        // The user chose the answer, so it is a text of the user.
        guard answer == nil else { return .nothing }
        guard let written = voice.written, !isDraftEmpty else {
            return voice.isEdited && !isDraftEmpty ? .changed : .nothing
        }
        guard written.revision == draftRevision, attachments.isEmpty,
            quotes.quotes.isEmpty, frameReference == nil, !isComposing, let card = written.card,
            route(in: agents).target?.id == card
        else { return .changed }
        guard isVisible else { return .notShown }
        guard let shownAt = written.shownAt else {
            voice.written?.shownAt = turn
            return .notHeard
        }
        return turn > shownAt ? .ready : .notHeard
    }

    /// The third guard: the time in which the user can stop the send.
    func holdVoiceSend(
        sleep: @escaping @MainActor (Duration) async throws -> Void
    ) async -> ChatVoiceDraft.HoldEnd {
        endVoiceHold(.changed)
        let hold = ChatVoiceDraft.Hold()
        voice.hold = hold
        voice.note = ChatVoiceDraft.sendNote
        return await withCheckedContinuation { continuation in
            voiceHoldEnd = { continuation.resume(returning: $0) }
            voiceHoldTimer = Task(name: "Time to stop a send by voice") { [weak self] in
                do { try await sleep(ChatVoiceDraft.sendHold) } catch { return }
                guard !Task.isCancelled, self?.voice.hold == hold else { return }
                self?.endVoiceHold(.done)
            }
        }
    }

    /// Ends the time to stop. It does nothing when no send waits.
    func endVoiceHold(_ end: ChatVoiceDraft.HoldEnd) {
        guard let resume = voiceHoldEnd else { return }
        voiceHoldEnd = nil
        voiceHoldTimer?.cancel()
        voiceHoldTimer = nil
        voice.hold = nil
        voice.note =
            switch end {
            case .done, .sentByHand: nil
            case .stopped, .ended: "Not sent. The message waits."
            case .changed: "Not sent. You changed the text."
            }
        resume(end)
    }

    /// Any key in the field stops a send that waits. Return sends at once.
    ///
    /// - Returns: True when the key did only that.
    func stopVoiceSend(isEscape: Bool, isReturn: Bool) -> Bool {
        guard voice.hold != nil, !isReturn else { return false }
        endVoiceHold(.stopped)
        return isEscape
    }

    func noteVoice(_ text: String?) { voice.note = text }
}
