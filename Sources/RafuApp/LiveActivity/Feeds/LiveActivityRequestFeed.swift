import Foundation
import RafuCore
import RafuWidgetShared

/// The request state: the oldest waiting agent request across Rafu
/// terminals, as one card.
///
/// Safety rules (the decision record draft for the Live Activity, section 4):
/// - The card part is built only with `RafuActivityPresentation.requestPart`
///   (answer buttons only for a command, file change, permissions or tool
///   call that is not terminal-only; Allow only when the one line is the
///   whole request and "Show the request text" is on).
/// - The answer goes only through `AgentRequestStore.choose`, the one answer
///   path of the Up next row and the approval peek.
/// - Slot rule: an App Intent takes no parameter, so each shown request gets
///   the next slot (0, 1, 2, 0, ...) and a tap names its slot. A tap answers
///   only the request in that slot, only after the 0.5 s quiet time of
///   `ApprovalClickGuard` since the card came on screen, and only with an
///   answer the card offers.
/// - Slot reuse: a stale tap from an old card can arrive late, after the
///   slots went round once. A request whose slot a different request used
///   in the last `slotReuseInterval` (5 s) shows no answer button ("Open
///   Rafu" only) until that time passed.
///
/// Request text stays in memory. It leaves Rafu only as the card's one line
/// (at most 120 characters), and only with "Show the request text" on. For a
/// question set that line is the first question's header and text; the
/// question count leaves Rafu also with the setting off.
/// Nothing here logs.
@MainActor
final class LiveActivityRequestFeed: RafuActivityFeeding {
    let kind: RafuActivityScene.Kind = .request

    /// The request a card can show, with what the card needs about its
    /// terminal.
    struct Candidate: Equatable {
        var controllerID: UUID
        var agentID: String
        var terminalTitle: String
        var request: CanvasAgentRequest
        /// The user answered; the agent did not close the request yet.
        var isChosen: Bool
    }

    /// A slot that a different request used this short time ago gives no
    /// answer button.
    static let slotReuseInterval: TimeInterval = 5

    /// The request on the card, with its slot.
    struct Shown: Equatable {
        var candidate: Candidate
        var slot: Int
        /// The slot rule: no answer button before this date (a different
        /// request used `slot` less than `slotReuseInterval` ago).
        var answersBlockedUntil: Date?

        var key: UUID { candidate.request.key }
    }

    private let store: AgentRequestStore
    private let rows: @MainActor () -> [NotchAgentRow]
    private let showsText: @MainActor () -> Bool
    private let clock: any RafuActivityClock
    private var clickGuard: ApprovalClickGuard
    private var onChange: (@MainActor (RafuActivityAlert?) -> Void)?
    private var observation: LiveActivityObservation<Candidate?>?

    private(set) var shown: Shown?
    /// The slot of the last request that was shown. Kept after it closes,
    /// so the next request gets the next slot.
    private var lastSlot: Int?
    /// When each slot's last request stopped being the shown one.
    private var slotReleasedAt: [Int: Date] = [:]
    /// Rebuilds the card when the slot rule's block ends.
    private var unblockTimer: RafuActivityTimer?

    init(
        store: AgentRequestStore = .shared,
        rows: @escaping @MainActor () -> [NotchAgentRow] = {
            NotchCompanionModel.shared.allAgentRows
        },
        showsText: @escaping @MainActor () -> Bool = {
            RafuLiveActivitySettings.shared.showsRequestText
        },
        clock: any RafuActivityClock
    ) {
        self.store = store
        self.rows = rows
        self.showsText = showsText
        self.clock = clock
        clickGuard = ApprovalClickGuard(now: { clock.now })
    }

    // MARK: RafuActivityFeeding

    func hasContent(now: Date) -> Bool { shown != nil }

    func contribute(to state: inout RafuActivityState, now: Date) {
        state.request = shown.map { part(for: $0, showsText: showsText()) }
    }

    func start(onChange: @escaping @MainActor (RafuActivityAlert?) -> Void) {
        self.onChange = onChange
        let observation = LiveActivityObservation(
            read: { [weak self] in self?.readCandidate() },
            apply: { [weak self] candidate in self?.apply(candidate) })
        self.observation = observation
        observation.start()
    }

    func stop() {
        observation?.stop()
        observation = nil
        onChange = nil
        unblockTimer?.cancel()
        unblockTimer = nil
    }

    // MARK: Reading the store

    /// Reads the store and the rows again now, without waiting for the
    /// observation (after an answer, and in tests).
    func refresh() {
        apply(readCandidate())
    }

    /// The oldest waiting request (the first of each terminal, as the Up
    /// next row shows it), or `nil`. The terminal list is read only while a
    /// request waits.
    private func readCandidate() -> Candidate? {
        guard !store.pending.isEmpty else { return nil }
        var best: Candidate?
        for row in rows() {
            guard let request = store.current(for: row.id) else { continue }
            if let best, best.request.receivedAt <= request.receivedAt { continue }
            best = Candidate(
                controllerID: row.id, agentID: row.cli.rawValue, terminalTitle: row.shownTitle,
                request: request,
                isChosen: store.decision(for: row.id, key: request.key) != nil)
        }
        return best
    }

    private func apply(_ candidate: Candidate?) {
        let previous = shown
        let now = clock.now
        var alert: RafuActivityAlert?
        if let candidate {
            if candidate.request.key == previous?.key, let previous {
                shown = Shown(
                    candidate: candidate, slot: previous.slot,
                    answersBlockedUntil: previous.answersBlockedUntil)
            } else {
                if let previous { slotReleasedAt[previous.slot] = now }
                let slot = lastSlot.map(RafuActivityState.RequestPart.nextSlot(after:)) ?? 0
                lastSlot = slot
                let blockedUntil = slotReleasedAt[slot]
                    .map { $0.addingTimeInterval(Self.slotReuseInterval) }
                    .flatMap { $0 > now ? $0 : nil }
                let next = Shown(
                    candidate: candidate, slot: slot, answersBlockedUntil: blockedUntil)
                shown = next
                scheduleUnblock(blockedUntil)
                if !candidate.isChosen {
                    alert = RafuActivityPresentation.requestAlert(
                        part(for: next, showsText: false))
                }
            }
        } else {
            if let previous { slotReleasedAt[previous.slot] = now }
            shown = nil
            scheduleUnblock(nil)
        }
        guard shown != previous else { return }
        onChange?(alert)
    }

    /// One timer: when the slot rule's block of the shown card ends, the
    /// card is built again, now with its answer buttons. The buttons appear
    /// under the pointer, so the quiet time starts again too (the rebuild's
    /// `noteOnScreen` notes the card as new).
    private func scheduleUnblock(_ date: Date?) {
        unblockTimer?.cancel()
        unblockTimer = nil
        guard let date else { return }
        unblockTimer = clock.schedule(after: date.timeIntervalSince(clock.now)) { [weak self] in
            guard let self else { return }
            self.unblockTimer = nil
            self.clickGuard.noteRows([])
            self.onChange?(nil)
        }
    }

    /// `false` while the slot rule blocks the answers of `shown`.
    private func allowsAnswers(_ shown: Shown) -> Bool {
        guard let until = shown.answersBlockedUntil else { return true }
        return clock.now >= until
    }

    // MARK: The card

    /// Called by the controller after each rebuild: `true` while the card is
    /// the scene on screen. A new card on screen starts the quiet time.
    func noteOnScreen(_ onScreen: Bool) {
        clickGuard.noteRows(onScreen ? shown.map { [$0.key] } ?? [] : [])
    }

    func part(for shown: Shown, showsText: Bool) -> RafuActivityState.RequestPart {
        RafuActivityPresentation.requestPart(
            Self.facts(for: shown.candidate), slot: shown.slot, showsText: showsText,
            sending: shown.candidate.isChosen, allowsAnswers: allowsAnswers(shown))
    }

    /// What the island may know about a request. `text` is the whole of what
    /// an Allow would allow: the command and its extra facts (a network
    /// target) on their own lines, the grants (one for each line), or the
    /// tool and its arguments on one line. More than one line is never
    /// whole, so such a card offers no Allow. A question set gives the first
    /// question's header and text ("Next work · What should I work on
    /// next?") and the count, never an answer. A file change, a plan and a
    /// notice give no text.
    static func facts(for candidate: Candidate) -> RafuActivityPresentation.RequestFacts {
        let request = candidate.request
        let kind: RafuActivityState.RequestPart.Kind
        let parts: [String?]
        var separator = "\n"
        var questionCount: Int?
        switch request.kind {
        case .command:
            kind = .command
            parts = [request.command] + request.permissions
        case .permissions:
            kind = .permissions
            parts = request.permissions
        case .toolCall:
            kind = .toolCall
            parts = [request.reason, request.command]
            separator = " "
        case .fileChange:
            kind = .fileChange
            parts = []
        case .userInput where !request.questions.isEmpty:
            kind = .questions
            questionCount = request.questions.count
            let first = request.questions[0]
            parts = [first.header, first.text]
            separator = " · "
        case .userInput, .plan, .notice:
            kind = .needsYou
            parts = []
        }
        let lines = parts.compactMap { $0 }.filter {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return RafuActivityPresentation.RequestFacts(
            agentID: candidate.agentID, terminalTitle: candidate.terminalTitle, kind: kind,
            text: lines.isEmpty ? nil : lines.joined(separator: separator),
            terminalOnly: request.terminalOnly, permitsAccept: request.permits(.accept),
            permitsAcceptForSession: request.permits(.acceptForSession),
            permitsDecline: request.permits(.decline), questionCount: questionCount)
    }

    // MARK: Answers

    /// Answers the request on the card in `slot` through
    /// `AgentRequestStore.choose`. Does nothing (returns `false`) when the
    /// slot is not the slot on the card, during the quiet time, while the
    /// slot rule blocks the card, after an answer, or when the card does
    /// not offer `answer`. The controller
    /// checks the scene, the state switch and `showsControls` first.
    func answer(_ answer: RafuActivityRequestAnswer, slot: Int) -> Bool {
        guard let shown, shown.slot == slot, !shown.candidate.isChosen,
            allowsAnswers(shown), clickGuard.allowsClick
        else { return false }
        let part = part(for: shown, showsText: showsText())
        let decision: CanvasAgentRequestDecision
        switch answer {
        case .allow:
            guard part.offersAllow else { return false }
            decision = .accept
        case .allowForSession:
            guard part.offersAllow, part.offersSession else { return false }
            decision = .acceptForSession
        case .deny:
            guard part.offersDeny else { return false }
            decision = .decline
        }
        let result = store.choose(
            controllerID: shown.candidate.controllerID, key: shown.key, decision: decision)
        guard result == .chosen else { return false }
        refresh()
        return true
    }
}
