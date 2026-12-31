import Foundation
import RafuCore

/// The rules of the replies above the message field: what comes, what is open,
/// what the user saw, and what leaves. Pure: it has no clock and no view. The
/// caller gives the time, and calls again at `nextWake(_:)`.
nonisolated struct CanvasReplyBoard: Equatable, Sendable {
    typealias GroupID = CanvasReplyGroup.ID

    static let pointerRest: TimeInterval = 0.6
    static let typingPause: TimeInterval = 1.5
    /// How long a sheet stays after the user scrolled to its end.
    static let endRest: TimeInterval = 1.5
    static let shortestReading: TimeInterval = 4
    static let longestReading: TimeInterval = 20
    static let absence: TimeInterval = 60
    /// Replies in this time make one sentence for VoiceOver.
    static let announcementWindow: TimeInterval = 0.7
    static let recallCount = 3

    /// A request that is open for less time shows nothing: Rafu, the agent or its
    /// own rules answered it.
    static let requestWait: TimeInterval = 0.7
    static let messageNoticeWait: TimeInterval = 3
    /// What shows stays this long, also when its request closes.
    static let shortestStay: TimeInterval = 1
    /// A reply that the user could read in the terminal comes back when he moves
    /// the board away from it in this time.
    static let hiddenTime: TimeInterval = 10

    static let itemsPerAgent = 20
    static let itemLimit = 64
    static let byteLimit = 256 << 10

    enum Event: Equatable, Sendable {
        /// A new block of an agent that the user addressed.
        case replied(CanvasReplyItem)
        /// The request of each agent that waits now.
        case requests([CanvasCardID: CanvasReplyRequest])
        case problem(CanvasReplyProblem, CanvasCardID)
        /// A new message between two agents.
        case message(CanvasReplyMessage)
        /// A click on a slip, or on the top row of the sheet.
        case toggle(GroupID)
        /// A row of the digest.
        case open(GroupID)
        case next, previous, recall
        /// See `takesEscape`.
        case escape
        /// The close button, and "Later" on a question.
        case dismiss(GroupID)
        case reply(GroupID)
        case showCard(GroupID)
        case openChat(GroupID)
        case pin(GroupID)
        case markAllRead
        /// The list of the agents in the "+ N more agents" slip.
        case showAll(Bool)
        /// The scroll of the open sheet is at its end.
        case reachedEnd(GroupID)
        case measured(GroupID, CanvasReplyGroup.Measure)
        /// The window is key and the board shows.
        case presence(Bool)
        /// Another place marked the replies of this agent read.
        case readElsewhere(CanvasCardID)
        /// The agents that the board has now.
        case cards(Set<CanvasCardID>)
        /// A value of the context changed, or the time of `nextWake(_:)` came.
        case refresh
    }

    struct Context: Equatable, Sendable {
        var now: Date
        var draftIsEmpty = true
        /// The last key in the message field.
        var lastKeyAt: Date?
        var pointerGroup: GroupID?
        var mode = CanvasReplyMode.flow
        var workingCards: Set<CanvasCardID> = []
        /// The terminal card that has the keyboard.
        var keyboardCard: CanvasCardID?
        /// That card is in view, with text that a person can read.
        var isKeyboardCardReadable = true
        /// The names of the agents, for VoiceOver.
        var names: [CanvasCardID: String] = [:]

        /// The card that lost the keyboard because it went out of view: the board
        /// takes the view of such a card away.
        var cardLeftBehind: CanvasCardID?
        /// The agent that the user reads in its terminal.
        var cardInUse: CanvasCardID? { isKeyboardCardReadable ? keyboardCard : nil }

        func agentIsWorking(_ card: CanvasCardID) -> Bool { workingCards.contains(card) }
    }

    enum Effect: Equatable, Sendable {
        /// The user saw all replies of this agent.
        case markRead(CanvasCardID)
        case announce(String, isUrgent: Bool)
        /// The field writes to this agent. The draft and the board stay.
        case address(CanvasCardID)
        case showCard(CanvasCardID)
        case openChat(CanvasCardID)
    }

    /// The time that the front group stays.
    struct ReadingTime: Equatable, Sendable {
        let group: GroupID
        let total: TimeInterval
        fileprivate(set) var left: TimeInterval
        /// Nil while the time stands still.
        fileprivate(set) var runningSince: Date?

        func remaining(at now: Date) -> TimeInterval {
            max(0, left - (runningSince.map(now.timeIntervalSince) ?? 0))
        }
    }

    /// The request of an agent, also while it does not show.
    private struct Asked: Equatable, Sendable {
        var request: CanvasReplyRequest
        let since: Date

        var dueAt: Date {
            since.addingTimeInterval(
                request.isMessageNotice
                    ? CanvasReplyBoard.messageNoticeWait : CanvasReplyBoard.requestWait)
        }
    }

    /// A reply that did not show, because the user could read it in the terminal.
    private struct Hidden: Equatable, Sendable {
        let id: ChatEvent.ID
        let card: CanvasCardID
        let at: Date
    }

    private struct Pointer: Equatable, Sendable {
        let group: GroupID
        var since: Date
    }

    private struct Said: Equatable, Sendable, ChatRedactedDescription {
        let name: String
        let line: String
        let at: Date
        var redactedSummary: String { "Said" }
    }

    /// The messages between agents. They are above the groups.
    private(set) var pairs = CanvasReplyPairs()
    /// Index 0 is next to the field.
    private(set) var groups: [CanvasReplyGroup] = []
    /// The one group that is the open sheet.
    private(set) var open: GroupID?
    private(set) var readingTime: ReadingTime?
    /// Nil while the user is present.
    private(set) var absentSince: Date?

    /// The list of the folded agents is open.
    private(set) var showsAll = false
    private var showsDigest = false
    /// Slips mode: the sheet closes when the pointer leaves it.
    private var isOpenByPointer = false
    private var pointer: Pointer?
    private var cardInUse: CanvasCardID?
    private var asked: [CanvasCardID: Asked] = [:]
    private var hidden: [Hidden] = []
    /// The replies that left, for `recall`. The last three of each agent.
    private var past: [CanvasReplyItem] = []
    /// The questions that the user hid.
    private var later: [CanvasCardID: UUID] = [:]
    private var said: [Said] = []

    /// A sleep can end a moment too early.
    private static let tolerance: TimeInterval = 0.02

    // MARK: Reading

    subscript(id: GroupID) -> CanvasReplyGroup? { groups.first { $0.id == id } }

    private var replyGroups: [CanvasReplyGroup] { groups.filter { $0.kind == .reply } }

    /// It takes the place of the reply groups, not of a question or a problem.
    var digest: CanvasReplyDigest? {
        guard showsDigest else { return nil }
        let rows = replyGroups.compactMap { group -> CanvasReplyDigest.Row? in
            guard !group.isSeen, let last = group.items.last else { return nil }
            return .init(
                id: group.id, count: group.items.count { !$0.isSeen }, line: last.line,
                time: last.time)
        }
        return rows.isEmpty ? nil : CanvasReplyDigest(rows: rows)
    }

    /// The group that Escape, the keys and the reading time are for: the open
    /// sheet, else the newest reply slip.
    var front: GroupID? { showsDigest ? nil : open ?? newest }

    private var newest: GroupID? { groups.last { $0.kind == .reply }?.id }

    var takesEscape: Bool { newest != nil || pairs.open != nil || showsAll }

    var unseenCount: Int { groups.reduce(0) { $0 + $1.items.count { !$0.isSeen } } }

    private var unseenCards: Set<CanvasCardID> {
        Set(groups.filter { !$0.isSeen }.map(\.card))
    }

    var itemCount: Int { past.count + groups.reduce(0) { $0 + $1.items.count } }

    var byteCount: Int {
        past.reduce(0) { $0 + $1.byteCount }
            + groups.reduce(0) { $0 + $1.items.reduce(0) { $0 + $1.byteCount } }
    }

    /// A move of the board away from the terminal with the keyboard, or back to it,
    /// changes what shows.
    func dependsOnBoard(_ context: Context) -> Bool {
        guard let card = context.keyboardCard else { return false }
        return asked[card] != nil || groups.contains { $0.card == card }
            || hidden.contains {
                $0.card == card && context.now.timeIntervalSince($0.at) <= Self.hiddenTime
            }
    }

    /// When to call `apply(.refresh, _:)` again. Nil at rest.
    func nextWake(_ context: Context) -> Date? {
        var wakes: [Date] = []
        if let readingTime {
            if let since = readingTime.runningSince {
                wakes.append(since.addingTimeInterval(readingTime.left))
            } else if absentSince == nil, !isPointerOnObject(context), let key = context.lastKeyAt {
                wakes.append(key.addingTimeInterval(Self.typingPause))
            }
        }
        if let pointer, self[pointer.group]?.isSeen == false {
            wakes.append(pointer.since.addingTimeInterval(Self.pointerRest))
        }
        if let wake = pairs.nextWake {
            wakes.append(wake)
        } else if pairs.waitsForTime, absentSince == nil, !isPointerOnObject(context),
            let key = context.lastKeyAt
        {
            wakes.append(key.addingTimeInterval(Self.typingPause))
        }
        for (card, asked) in asked where isWanted(card, context) && !isShown(asked, card) {
            wakes.append(asked.dueAt)
        }
        for group in groups where group.isClosed && asked[group.card] == nil {
            if let shownAt = group.shownAt {
                wakes.append(shownAt.addingTimeInterval(Self.shortestStay))
            }
        }
        if let first = said.first {
            wakes.append(first.at.addingTimeInterval(Self.announcementWindow))
        }
        return wakes.min()
    }

    // MARK: Changes

    mutating func apply(_ event: Event, _ context: Context) -> [Effect] {
        var effects: [Effect] = []
        /// The agents whose replies are gone from here, but not by a look of the
        /// user here.
        var isNotRead: Set<CanvasCardID> = []
        var unseen = unseenCards
        if case .replied(let item) = event {
            if receive(item, context) { unseen.insert(item.card) }
        } else {
            handle(event, context, &effects, &isNotRead)
        }
        noteKeyboard(context, &unseen)
        updateQuestions(context, &effects)
        notePointer(context)
        trim(&isNotRead)
        if digest == nil { showsDigest = false }
        if showsAll, pairs.all.isEmpty, showsDigest || replyGroups.count < 2 {
            showsAll = false
        }
        updateTime(context, canExpire: event == .refresh)
        pairs.updateTime(
            context.now, isPaused: isTimePaused(context), canExpire: event == .refresh,
            tolerance: Self.tolerance)

        for card in unseen.subtracting(unseenCards).subtracting(isNotRead).sorted(by: Self.isBefore)
        {
            effects.append(.markRead(card))
        }
        if let sentence = dueSentence(context.now) {
            effects.append(.announce(sentence, isUrgent: false))
        }
        return effects
    }

    private static func isBefore(_ first: CanvasCardID, _ second: CanvasCardID) -> Bool {
        first.rawValue.uuidString < second.rawValue.uuidString
    }

    private mutating func handle(
        _ event: Event, _ context: Context, _ effects: inout [Effect],
        _ isNotRead: inout Set<CanvasCardID>
    ) {
        switch event {
        case .requests(let requests): receive(requests, context)
        case .message(let message): pairs.receive(message)
        case .problem(let problem, let card): receive(problem, card, context, &effects)
        case .toggle(let id) where id.kind == .pair, .open(let id) where id.kind == .pair:
            pairs.toggle(id)
            // One open object at a time.
            if pairs.open != nil { close() }
            showsAll = false
        case .toggle(let id):
            if open == id, !isOpenByPointer { close() } else { openByUser(id) }
        case .open(let id): openByUser(id)
        case .next: step(1, context, &effects)
        case .previous: step(-1, context, &effects)
        case .recall: recall(context, &effects)
        case .escape:
            if showsAll {
                showsAll = false
            } else if pairs.open != nil {
                pairs.close()
            } else if showsDigest {
                markAllRead()
            } else if let front {
                dismiss(front)
            }
        case .dismiss(let id) where id.kind == .pair: pairs.dismiss(id)
        case .dismiss(let id): dismiss(id)
        case .reply(let id):
            guard id.kind == .reply, self[id] != nil else { return }
            effects.append(.address(id.card))
            dismiss(id)
        case .showCard(let id):
            guard self[id] != nil else { return }
            effects.append(.showCard(id.card))
            // The terminal shows the rest of the problem.
            if id.kind == .problem { dismiss(id) }
        case .openChat(let id):
            guard self[id] != nil else { return }
            effects.append(.openChat(id.card))
            if id.kind == .reply { dismiss(id) }
        case .pin(let id):
            guard id.kind == .reply else { return }
            update(id) { $0.isPinned.toggle() }
        case .markAllRead: markAllRead()
        case .showAll(let shows): showsAll = shows
        case .reachedEnd(let id):
            guard open == id else { return }
            update(id) { $0.hasReachedEnd = true }
            markSeen(id)
        case .measured(let id, let measure): update(id) { $0.measure = measure }
        case .presence(let isPresent): setPresence(isPresent, context, &effects)
        case .readElsewhere(let card):
            isNotRead.insert(card)
            leave(card, [.reply])
        case .cards(let cards):
            for card in Set(groups.map(\.card)).union(past.map(\.card)).subtracting(cards) {
                isNotRead.insert(card)
                leave(card, [.reply, .question, .problem])
                past.removeAll { $0.card == card }
                later[card] = nil
            }
            asked = asked.filter { cards.contains($0.key) }
            pairs.keep(cards)
        case .replied, .refresh: break
        }
    }

    private mutating func update(_ id: GroupID, _ change: (inout CanvasReplyGroup) -> Void) {
        guard let index = groups.firstIndex(where: { $0.id == id }) else { return }
        change(&groups[index])
    }

    // MARK: Arrivals

    /// - Returns: False when the reply is not new.
    private mutating func receive(_ item: CanvasReplyItem, _ context: Context) -> Bool {
        let id = GroupID(card: item.card, kind: .reply)
        // The agent corrected a view of a reply that is here: no new reply.
        if let index = past.firstIndex(where: { $0.id == item.id && $0.card == item.card }) {
            past[index] = item.corrected(past[index])
            return false
        }
        if let index = self[id]?.items.firstIndex(where: { $0.id == item.id }) {
            update(id) { $0.items[index] = item.corrected($0.items[index]) }
            return false
        }
        // The user looks at the terminal, or read it in Chat.
        guard context.cardInUse != item.card, !item.isSeen else {
            remember([item])
            if !item.isSeen {
                hidden.append(Hidden(id: item.id, card: item.card, at: context.now))
            }
            return !item.isSeen
        }
        if self[id] == nil {
            let isFirst = groups.isEmpty
            groups.append(CanvasReplyGroup(id: id, items: [item]))
            if isFirst, pairs.open == nil, context.draftIsEmpty, absentSince == nil,
                context.mode == .flow
            {
                open = id
                isOpenByPointer = false
            }
        } else {
            let isOpen = open == id
            update(id) { group in
                group.items.append(item)
                group.hasReachedEnd = false
                if isOpen { group.heightLock = group.heightLock ?? group.measure?.height }
            }
            if pointer?.group == id { pointer?.since = context.now }
        }
        if absentSince == nil {
            said.append(Said(name: name(item.card, context), line: item.line, at: context.now))
        }
        return true
    }

    private mutating func receive(
        _ requests: [CanvasCardID: CanvasReplyRequest], _ context: Context
    ) {
        for (card, key) in later where requests[card]?.key != key { later[card] = nil }
        asked = requests.reduce(into: [:]) { result, entry in
            let old = asked[entry.key]
            let isSame =
                old?.request.key == entry.value.key
                || (old?.request.isMessageNotice == true && entry.value.isMessageNotice)
            result[entry.key] = Asked(
                request: entry.value, since: isSame ? old?.since ?? context.now : context.now)
        }
    }

    private func isWanted(_ card: CanvasCardID, _ context: Context) -> Bool {
        asked[card] != nil && later[card] == nil && context.cardInUse != card
    }

    private func isShown(_ asked: Asked, _ card: CanvasCardID) -> Bool {
        guard let group = self[GroupID(card: card, kind: .question)], !group.isClosed else {
            return false
        }
        return group.request?.key == asked.request.key
    }

    /// Shows each request that is open for its time, and takes the others. The
    /// words for VoiceOver come with the slip.
    private mutating func updateQuestions(_ context: Context, _ effects: inout [Effect]) {
        let now = context.now
        for group in groups where group.kind == .question {
            let card = group.card
            if later[card] != nil || context.cardInUse == card {
                groups.removeAll { $0.id == group.id }
                continue
            }
            let request = asked[card]?.request
            if let request, !group.isClosed,
                request.key == group.request?.key
                    || (request.isMessageNotice && group.request?.isMessageNotice == true)
            {
                update(group.id) { $0.request = request }
                continue
            }
            // The next request of the agent comes into the same slip.
            let stay = now.timeIntervalSince(group.shownAt ?? now)
            if request == nil, stay >= Self.shortestStay - Self.tolerance {
                groups.removeAll { $0.id == group.id }
            } else {
                update(group.id) { $0.isClosed = true }
            }
        }
        for card in asked.keys.sorted(by: Self.isBefore) where isWanted(card, context) {
            guard let asked = asked[card], !isShown(asked, card),
                now.timeIntervalSince(asked.dueAt) >= -Self.tolerance
            else { continue }
            let id = GroupID(card: card, kind: .question)
            if self[id] == nil { insertBesideSheet(CanvasReplyGroup(id: id)) }
            update(id) {
                $0.request = asked.request
                $0.shownAt = now
                $0.isClosed = false
            }
            effects.append(
                .announce("\(name(card, context)) asks: \(asked.request.title).", isUrgent: true))
        }
    }

    private mutating func receive(
        _ problem: CanvasReplyProblem, _ card: CanvasCardID, _ context: Context,
        _ effects: inout [Effect]
    ) {
        let id = GroupID(card: card, kind: .problem)
        guard self[id]?.problem != problem else { return }
        if self[id] == nil { insertBesideSheet(CanvasReplyGroup(id: id, problem: problem)) }
        update(id) { $0.problem = problem }
        effects.append(
            .announce(
                "Not delivered to \(name(card, context)). \(problem.reason)", isUrgent: true))
    }

    /// Immediately above the open sheet, or next to the field.
    private mutating func insertBesideSheet(_ group: CanvasReplyGroup) {
        let sheet = groups.firstIndex { $0.id == open }
        groups.insert(group, at: sheet.map { $0 + 1 } ?? 0)
    }

    // MARK: Open and seen

    private mutating func openByUser(_ id: GroupID) {
        guard id.kind == .reply, self[id] != nil else { return }
        setOpen(id)
        isOpenByPointer = false
        showsDigest = false
        showsAll = false
        markSeen(id)
    }

    private mutating func setOpen(_ id: GroupID) {
        guard open != id else { return }
        open = id
        pairs.close()
        update(id) {
            $0.heightLock = nil
            $0.hasReachedEnd = false
        }
    }

    private mutating func close() {
        open = nil
        isOpenByPointer = false
    }

    private mutating func markSeen(_ id: GroupID) {
        update(id) { group in
            for index in group.items.indices { group.items[index].isSeen = true }
        }
    }

    private mutating func step(_ by: Int, _ context: Context, _ effects: inout [Effect]) {
        let ids = replyGroups.map(\.id)
        guard let last = ids.indices.last else { return }
        let index = ids.firstIndex { $0 == front } ?? last
        openByUser(ids[(index + by + ids.count) % ids.count])
        announceFront("", context, &effects)
    }

    private mutating func recall(_ context: Context, _ effects: inout [Effect]) {
        if let id = front ?? newest {
            openByUser(id)
            announceFront("", context, &effects)
            return
        }
        guard let card = past.last?.card else {
            effects.append(.announce("There is no reply yet.", isUrgent: false))
            return
        }
        let id = GroupID(card: card, kind: .reply)
        let items = Array(past.filter { $0.card == card }.suffix(Self.recallCount))
        past.removeAll { $0.card == card }
        groups.append(CanvasReplyGroup(id: id, items: items, isHeld: true))
        openByUser(id)
        announceFront(", last reply", context, &effects)
    }

    private func announceFront(
        _ words: String, _ context: Context, _ effects: inout [Effect]
    ) {
        guard let front, let last = self[front]?.items.last else { return }
        effects.append(
            .announce("\(name(front.card, context))\(words): \(last.line)", isUrgent: false))
    }

    // MARK: Leaving

    private mutating func dismiss(_ id: GroupID) {
        guard let group = self[id] else { return }
        if let request = group.request, !group.isClosed { later[id.card] = request.key }
        remember(group.items)
        groups.removeAll { $0.id == id }
        if open == id { close() }
    }

    /// The groups of an agent go, but not the text that the user reads or keeps.
    private mutating func leave(_ card: CanvasCardID, _ kinds: [CanvasReplyGroup.Kind]) {
        for group in groups where group.card == card && kinds.contains(group.kind) {
            if group.id == open || group.isPinned { markSeen(group.id) } else { dismiss(group.id) }
        }
    }

    private mutating func markAllRead() {
        for group in replyGroups {
            if group.isPinned { markSeen(group.id) } else { dismiss(group.id) }
        }
        showsDigest = false
    }

    private mutating func remember(_ items: [CanvasReplyItem]) {
        guard let card = items.first?.card else { return }
        let seen = items.map { item in
            var item = item
            item.isSeen = true
            return item
        }
        let own = (past.filter { $0.card == card } + seen).suffix(Self.recallCount)
        past.removeAll { $0.card == card }
        past += own
    }

    // MARK: Presence, keyboard and pointer

    private mutating func setPresence(
        _ isPresent: Bool, _ context: Context, _ effects: inout [Effect]
    ) {
        guard isPresent else {
            absentSince = absentSince ?? context.now
            said = []
            return
        }
        guard let since = absentSince else { return }
        absentSince = nil
        guard context.now.timeIntervalSince(since) >= Self.absence, unseenCount >= 2 else { return }
        close()
        showsDigest = true
        guard let digest else { return }
        let agents = digest.rows.count
        effects.append(
            .announce(
                "\(digest.count) replies from \(agents) \(agents == 1 ? "agent" : "agents") "
                    + "while you were away.", isUrgent: false))
    }

    /// The user went to the terminal of an agent, or moved the board from it.
    private mutating func noteKeyboard(_ context: Context, _ unseen: inout Set<CanvasCardID>) {
        hidden.removeAll { context.now.timeIntervalSince($0.at) > Self.hiddenTime }
        guard cardInUse != context.cardInUse else { return }
        let last = cardInUse
        cardInUse = context.cardInUse
        if let cardInUse { leave(cardInUse, [.reply]) }
        let missed = Set(hidden.map(\.id))
        hidden = []
        // Only for a move of the board: a user who went to another place had the
        // reply in view.
        guard let last, last == context.keyboardCard || last == context.cardLeftBehind else {
            return
        }
        let items = past.filter { $0.card == last && missed.contains($0.id) }
        past.removeAll { $0.card == last && missed.contains($0.id) }
        for var item in items {
            item.isSeen = false
            if receive(item, context) { unseen.insert(last) }
        }
    }

    private func isPointerOnGroup(_ context: Context) -> Bool {
        context.pointerGroup.flatMap { self[$0] } != nil
    }

    private func isPointerOnObject(_ context: Context) -> Bool {
        isPointerOnGroup(context) || context.pointerGroup.flatMap { pairs[$0] } != nil
    }

    private mutating func notePointer(_ context: Context) {
        let group = isPointerOnGroup(context) ? context.pointerGroup : nil
        if pointer?.group != group {
            pointer = group.map { Pointer(group: $0, since: context.now) }
        }
        if let pointer,
            context.now.timeIntervalSince(pointer.since) >= Self.pointerRest - Self.tolerance
        {
            markSeen(pointer.group)
        }
        guard context.mode == .slips, !showsDigest else { return }
        if let group, group.kind == .reply {
            guard open != group else { return }
            setOpen(group)
            isOpenByPointer = true
        } else if isOpenByPointer {
            close()
        }
    }

    // MARK: Reading time

    static func readingTime(characters: Int) -> TimeInterval {
        min(max(2.5 + 0.045 * Double(characters), shortestReading), longestReading)
    }

    /// Nil: the front group stays until the user does something.
    private func wantedTime(_ context: Context) -> (group: GroupID, total: TimeInterval)? {
        guard let front, let group = self[front], !group.isPinned, !group.isHeld,
            !context.agentIsWorking(group.card)
        else { return nil }
        if open == front {
            if group.measure?.scrolls == true {
                return group.hasReachedEnd ? (front, Self.endRest) : nil
            }
            let characters = group.items.reduce(0) { $0 + $1.characterCount }
            return (front, Self.readingTime(characters: characters))
        }
        guard group.items.count == 1, let item = group.items.first, item.isLineWhole,
            group.measure?.isLineCut != true
        else { return nil }
        return (front, Self.readingTime(characters: item.characterCount))
    }

    private func isTimePaused(_ context: Context) -> Bool {
        if absentSince != nil || isPointerOnObject(context) { return true }
        guard let key = context.lastKeyAt else { return false }
        return context.now.timeIntervalSince(key) < Self.typingPause - Self.tolerance
    }

    private mutating func updateTime(_ context: Context, canExpire: Bool) {
        let now = context.now
        if canExpire, let time = readingTime, time.runningSince != nil, time.group == front,
            time.remaining(at: now) <= Self.tolerance, !isTimePaused(context),
            wantedTime(context)?.total == time.total
        {
            dismiss(time.group)
        }
        guard let wanted = wantedTime(context) else {
            readingTime = nil
            return
        }
        var time = readingTime ?? ReadingTime(group: wanted.group, total: 0, left: 0)
        if time.group != wanted.group || time.total != wanted.total {
            time = ReadingTime(group: wanted.group, total: wanted.total, left: wanted.total)
        }
        if isTimePaused(context) {
            time.left = time.remaining(at: now)
            time.runningSince = nil
        } else if time.runningSince == nil {
            time.runningSince = now
        }
        readingTime = time
    }

    // MARK: Limits

    /// Seen replies go first, and the text that the user reads goes last.
    private mutating func trim(_ isNotRead: inout Set<CanvasCardID>) {
        for group in replyGroups where group.items.count > Self.itemsPerAgent {
            for _ in Self.itemsPerAgent..<group.items.count {
                let items = self[group.id]?.items ?? []
                let index = items.firstIndex(where: \.isSeen) ?? 0
                remove(index, of: group.id, &isNotRead)
            }
        }
        while itemCount > Self.itemLimit || byteCount > Self.byteLimit {
            if !past.isEmpty {
                past.removeFirst()
                continue
            }
            let candidates = replyGroups.flatMap { group in
                group.items.enumerated().map { index, item in
                    (
                        group: group.id, index: index, date: item.date,
                        rank: !item.isSeen ? 2 : group.id == open ? 1 : 0
                    )
                }
            }
            guard candidates.count > 1,
                let first = candidates.min(by: { ($0.rank, $0.date) < ($1.rank, $1.date) })
            else { return }
            remove(first.index, of: first.group, &isNotRead)
        }
    }

    private mutating func remove(
        _ index: Int, of id: GroupID, _ isNotRead: inout Set<CanvasCardID>
    ) {
        update(id) { group in
            if !group.items.remove(at: index).isSeen { isNotRead.insert(id.card) }
        }
        guard self[id]?.items.isEmpty == true else { return }
        groups.removeAll { $0.id == id }
        if open == id { close() }
    }

    // MARK: Words

    private func name(_ card: CanvasCardID, _ context: Context) -> String {
        context.names[card] ?? "The agent"
    }

    private mutating func dueSentence(_ now: Date) -> String? {
        guard let first = said.first,
            now.timeIntervalSince(first.at) >= Self.announcementWindow - Self.tolerance
        else { return nil }
        let all = said
        said = []
        guard all.count > 1 else { return "\(first.name) replied: \(first.line)" }
        var names: [String] = []
        for name in all.map(\.name) where !names.contains(name) { names.append(name) }
        return "\(all.count) replies: \(names.joined(separator: ", "))."
    }
}

// MARK: - No text in a description

extension CanvasReplyBoard: ChatRedactedDescription {
    var redactedSummary: String {
        "CanvasReplyBoard(\(groups.count) groups, \(itemCount) items, \(byteCount) bytes)"
    }
}

extension CanvasReplyBoard.Event: ChatRedactedDescription {
    var redactedSummary: String {
        switch self {
        case .replied(let item): "replied(\(item.redactedSummary))"
        case .requests(let requests): "requests(\(requests.count))"
        case .problem: "problem"
        case .message: "message"
        case .toggle: "toggle"
        case .open: "open"
        case .next: "next"
        case .previous: "previous"
        case .recall: "recall"
        case .escape: "escape"
        case .dismiss: "dismiss"
        case .reply: "reply"
        case .showCard: "showCard"
        case .openChat: "openChat"
        case .pin: "pin"
        case .markAllRead: "markAllRead"
        case .showAll(let shows): "showAll(\(shows))"
        case .reachedEnd: "reachedEnd"
        case .measured: "measured"
        case .presence(let isPresent): "presence(\(isPresent))"
        case .readElsewhere: "readElsewhere"
        case .cards(let cards): "cards(\(cards.count))"
        case .refresh: "refresh"
        }
    }
}

extension CanvasReplyBoard.Context: ChatRedactedDescription {
    var redactedSummary: String { "CanvasReplyBoard.Context" }
}

extension CanvasReplyBoard.Effect: ChatRedactedDescription {
    var redactedSummary: String {
        switch self {
        case .markRead: "markRead"
        case .announce(let text, _): "announce(\(text.utf8.count) bytes)"
        case .address: "address"
        case .showCard: "showCard"
        case .openChat: "openChat"
        }
    }
}
