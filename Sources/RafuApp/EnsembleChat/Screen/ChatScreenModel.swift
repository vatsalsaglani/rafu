import Foundation
import Observation
import RafuCore

/// A row to bring into view. Each request is a new one, also for the same row.
nonisolated struct ChatRowReveal: Equatable, Sendable {
    let row: ChatRow.ID
    let id = UUID()
}

/// The state of one chat screen: the open agent, the composer, and which rows
/// are open. The text of the conversation stays with its provider.
@Observable
@MainActor
final class ChatScreenModel {
    /// The agent the user opened. Read `openAgent(in:)`, because that agent
    /// can be gone.
    private(set) var openCardID: CanvasCardID?

    var draft = "" {
        didSet {
            guard draft != oldValue else { return }
            names = ChatRouting.names(in: draft)
            partialName = ChatRouting.partialName(in: draft)
            if partialName != dismissedName { dismissedName = nil }
            clearRefusal()
            sentElsewhere = nil
            startedCardID = nil
            if !draft.isEmpty { frameNotice = nil }
            // The words are the reference: without them, it is gone.
            if let frameWords, !draft.contains(frameWords) { dropFrame() }
            draftChanged(from: oldValue)
            voiceDraftChanged()
            answerDraftChanged()
        }
    }
    /// The answer from a view that `draft` has now
    /// (`ChatScreenModel+Answer.swift`).
    var answer: ChatAnswer?
    /// The answers that Rafu wrote last. Undo can bring one back.
    @ObservationIgnored var writtenAnswers: [ChatAnswer] = []
    /// Goes up when an answer comes into the field.
    var answerLanding = 0
    /// Goes up with each change of `draft`.
    @ObservationIgnored private(set) var draftRevision = 0
    /// What the voice wrote (`ChatScreenModel+Voice.swift`).
    var voice = ChatVoiceDraft()
    /// The turn of the voice now.
    @ObservationIgnored var voiceTurn: @MainActor () -> Int = { 0 }
    /// The last key of the user in the field.
    @ObservationIgnored private(set) var userTypedAt: Date?
    @ObservationIgnored private var isVoiceWriting = false
    @ObservationIgnored var voiceHoldEnd: ((ChatVoiceDraft.HoldEnd) -> Void)?
    @ObservationIgnored var voiceHoldTimer: Task<Void, Never>?
    /// The files of the message in the composer, in the order of the user. Each
    /// one has its tag in `draft`.
    var attachments: [ChatAttachmentRef] { files.attachments }
    private(set) var files = ChatMessageFiles() {
        didSet {
            guard files.attachments != oldValue.attachments else { return }
            clearRefusal()
            sentElsewhere = nil
            startedCardID = nil
        }
    }
    /// The quotes of the message (`ChatScreenModel+Quotes.swift`). Each one has its tag
    /// in `draft`.
    var quotes = ChatMessageQuotes() {
        didSet {
            guard quotes.quotes != oldValue.quotes else { return }
            clearRefusal()
            sentElsewhere = nil
            startedCardID = nil
            if let number = selection.card?.number,
                !quotes.quotes.contains(where: { $0.number == number })
            {
                selection.card = nil
            }
        }
    }
    /// The selection in the replies, and the marks of the quotes there.
    let selection = ChatReplySelection()
    /// Goes up when a quote comes into the field.
    var quoteLanding = 0
    /// Why a file or a quote is not in the message.
    var attachmentNotice: String?
    /// The pastes, drops and long quotes that Rafu still looks at.
    var addingCount = 0
    /// Why the last message was not sent. The text stays in the composer.
    private(set) var refusal: String?
    /// The agent that did not get it.
    private(set) var refusedCardID: CanvasCardID?
    /// The agent that got the last message, when it is not the open one.
    private(set) var sentElsewhere: CanvasCardID?
    /// The agent that did not run, and that Rafu started for the last message.
    private(set) var startedCardID: CanvasCardID?

    /// The frame that the message in the composer is about.
    private(set) var frameReference: CanvasCardID?
    /// The words in `draft` that stand for the frame. Nil until the composer puts
    /// them there.
    private var frameWords: String?
    /// Why the message is no longer about a frame.
    private(set) var frameNotice: String?
    /// Goes up when the composer must take the keyboard.
    var focusRequest = 0
    @ObservationIgnored private var answeredFocusRequest = 0

    /// The rows with a hidden part that the user opened.
    private(set) var openRows: Set<ChatRow.ID> = []
    /// The groups of steps that the user opened (true) or closed (false).
    private(set) var groupChoices: [ChatRow.ID: Bool] = [:]

    /// The item of the strip that the user wants to see in the conversation.
    private(set) var reveal: ChatRowReveal?

    /// What the strip at the message field shows, for each agent.
    private(set) var runningWork: [CanvasCardID: ChatRunningWork] = [:]
    /// The strip shows only its head line.
    var isWorkListHidden = false
    /// Goes up when the strip must take the keyboard.
    private(set) var workFocusRequest = 0
    @ObservationIgnored private var answeredWorkFocusRequest = 0

    private(set) var conversations: [CanvasCardID: any ChatConversationViewing] = [:]

    /// The names in `draft`. Kept, so that no view reads the text for them.
    private var names: [String] = []
    private var partialName: String?
    private var dismissedName: String?
    private var chosenCardID: CanvasCardID?

    @ObservationIgnored let store: ChatAttachmentFiles
    /// The text field that shows `draft`, while the user writes in it.
    @ObservationIgnored private weak var fieldHandle: ChatMessageFieldHandle?
    /// Where the texts go that wait for a file or an input method.
    @ObservationIgnored private var places: [UUID: NSRange] = [:]
    /// The change that Rafu makes in the text now.
    @ObservationIgnored private var ownEdit: ChatTextEdit?
    /// The last adding of files. The next one waits for it, so that the numbers
    /// have the order of the user.
    @ObservationIgnored private var lastAdding: Task<Void, Never>?
    /// The message that was sent last: Undo brings its text back in the field.
    @ObservationIgnored private var sentMessage: SentMessage?

    private struct SentMessage {
        let draft: String
        let files: ChatMessageFiles
        let quotes: ChatMessageQuotes
        let places: [Int: ChatQuotePlace]
    }

    init(files: ChatAttachmentFiles = .shared) { store = files }

    // MARK: Agents

    func openAgent(in agents: [ChatAgentEntry]) -> ChatAgentEntry? {
        agents.first { $0.id == openCardID } ?? agents.first
    }

    func open(_ card: CanvasCardID) {
        openCardID = card
        sentElsewhere = nil
        startedCardID = nil
        clearRefusal()
    }

    /// Gets the conversation of each agent. Call it when the agents or their
    /// terminals change.
    func updateConversations(
        agents: [ChatAgentEntry], board: CanvasID, provider: (any ChatConversationProviding)?
    ) {
        var updated: [CanvasCardID: any ChatConversationViewing] = [:]
        if let provider {
            for agent in agents {
                updated[agent.id] = provider.conversation(board: board, card: agent.id)
            }
        }
        conversations = updated
    }

    /// `agents` with the titles of their conversations.
    func titled(_ agents: [ChatAgentEntry]) -> [ChatAgentEntry] {
        agents.map { agent in
            var agent = agent
            agent.conversationTitle = conversations[agent.id]?.title
            return agent
        }
    }

    // MARK: Rows

    func toggleRow(_ id: ChatRow.ID) {
        openRows.formSymmetricDifference([id])
    }

    func setGroup(_ id: ChatRow.ID, isOpen: Bool) {
        groupChoices[id] = isOpen
        reveal = nil
    }

    // MARK: Running work

    func updateRunningWork(_ events: [ChatEvent], of card: CanvasCardID, now: Date) {
        var work = runningWork[card] ?? ChatRunningWork()
        work.update(events, now: now)
        setRunningWork(work, of: card)
    }

    /// An open row is one that the user looks at.
    func noteOpenRows(of card: CanvasCardID, now: Date) {
        guard var work = runningWork[card] else { return }
        work.look(at: openRows, now: now)
        setRunningWork(work, of: card)
    }

    private func setRunningWork(_ work: ChatRunningWork, of card: CanvasCardID) {
        if work != runningWork[card] { runningWork[card] = work }
    }

    /// Opens the row of `item` and brings it into view.
    func show(_ item: ChatRunningWork.Item, on card: CanvasCardID, now: Date) {
        openRows.insert(item.row)
        reveal = ChatRowReveal(row: item.row)
        noteOpenRows(of: card, now: now)
    }

    /// Brings a row into view.
    func show(_ row: ChatRow.ID) { reveal = ChatRowReveal(row: row) }

    /// Up in the empty message field: the keyboard goes to the strip of `card`.
    ///
    /// - Returns: False when nothing shows there.
    func enterRunningWork(of card: CanvasCardID) -> Bool {
        guard draft.isEmpty, runningWork[card]?.isEmpty == false else { return false }
        isWorkListHidden = false
        workFocusRequest += 1
        return true
    }

    /// - Returns: True one time for each request.
    func answerWorkFocusRequest() -> Bool {
        guard workFocusRequest != answeredWorkFocusRequest else { return false }
        answeredWorkFocusRequest = workFocusRequest
        return true
    }

    // MARK: Composer

    /// True also when the draft has only the words for a frame.
    var isDraftEmpty: Bool {
        guard let frameWords, let range = draft.range(of: frameWords) else {
            return draft.allSatisfy(\.isWhitespace)
        }
        return draft[..<range.lowerBound].allSatisfy(\.isWhitespace)
            && draft[range.upperBound...].allSatisfy(\.isWhitespace)
    }

    func route(in agents: [ChatAgentEntry]) -> ChatRoute {
        if let agent = answerAgent(in: agents) {
            return agent.id == openAgent(in: agents)?.id ? .openAgent(agent) : .direct(agent)
        }
        let choices = agents.filter { voice.choices.contains($0.id) }
        if choices.count > 1 { return .ambiguous(choices) }
        let named = agents.first { $0.id == voice.target }
        let route = ChatRouting.route(
            names: names, agents: agents, open: named ?? openAgent(in: agents),
            chosen: chosenCardID)
        if let named, route == .openAgent(named) { return .direct(named) }
        return route
    }

    /// The answer to an ambiguous name. It is for this message only.
    func choose(_ card: CanvasCardID) {
        guard voice.choices.isEmpty else { return address(card) }
        chosenCardID = card
    }

    /// The message goes to this agent, also when another one is open. Nil: to
    /// the open one.
    func address(_ card: CanvasCardID?) {
        // The user chose another agent, so the text is no answer now.
        if let answer, answer.card != card ?? openCardID { forgetAnswers() }
        voice.choices = []
        voice.target = card
        if voice.written?.revision == draftRevision { voice.written?.card = card ?? openCardID }
    }

    func suggestions(in agents: [ChatAgentEntry]) -> [ChatAgentEntry] {
        guard dismissedName == nil else { return [] }
        return ChatRouting.suggestions(for: partialName, agents: agents)
    }

    func accept(_ suggestion: ChatAgentEntry) {
        draft = ChatRouting.completing(draft, with: suggestion)
        chosenCardID = suggestion.id
    }

    /// Call it also when the reason is no longer true.
    func clearRefusal() {
        refusal = nil
        refusedCardID = nil
    }

    func dismissSuggestions() {
        dismissedName = partialName
    }

    /// The user wants to write to the open agent about this frame.
    func ask(aboutFrame frame: CanvasCardID) {
        frameReference = frame
        focusRequest += 1
    }

    /// Puts the words for the frame before the text of the user. The composer
    /// calls it when it shows, because only it has the board.
    ///
    /// - Returns: False when the composer answered the last request already.
    func answerFocusRequest(on board: CanvasBoardState) -> Bool {
        guard focusRequest != answeredFocusRequest else { return false }
        answeredFocusRequest = focusRequest
        guard let frameReference else { return true }
        guard let frame = Self.frame(frameReference, on: board) else {
            removeFrame()
            return true
        }
        setFrame(frame.id, words: ChatFrameLine.reference(title: frame.title))
        return true
    }

    /// Takes the frame and its words out of the message when the board has the
    /// frame no longer. The text of the user stays.
    ///
    /// - Returns: True when it did that.
    @discardableResult
    func checkFrame(on board: CanvasBoardState) -> Bool {
        guard focusRequest == answeredFocusRequest, let frameReference,
            Self.frame(frameReference, on: board) == nil
        else { return false }
        removeFrame()
        frameNotice = "The frame is no longer in this Ensemble, so the message is not about it."
        return true
    }

    static func frame(_ id: CanvasCardID, on board: CanvasBoardState) -> CanvasCard? {
        board.cards.first { $0.id == id && $0.content.diagramFrame != nil }
    }

    private func setFrame(_ frame: CanvasCardID, words: String) {
        let rest = draftWithoutFrame()
        dropFrame()
        draft = words + " " + rest
        frameReference = frame
        frameWords = words
    }

    private func removeFrame() {
        let rest = draftWithoutFrame()
        dropFrame()
        draft = rest
    }

    private func dropFrame() {
        frameReference = nil
        frameWords = nil
    }

    private func draftWithoutFrame() -> String {
        guard let frameWords, let range = draft.range(of: frameWords) else { return draft }
        return String(draft[..<range.lowerBound])
            + draft[range.upperBound...].drop { $0 == " " }
    }

    // MARK: Text at the insertion point

    /// The field of the composer that the user writes in now.
    func setField(_ handle: ChatMessageFieldHandle) {
        fieldHandle = handle
        handle.owner = self
    }

    /// Nil when no field with the keyboard shows this draft.
    private var field: ChatMessageFieldHandle? {
        fieldHandle.flatMap { $0.owner === self ? $0 : nil }
    }

    /// Puts `text` in the message at the insertion point, with the spaces that it
    /// needs. It takes the place of the selection. Without the keyboard in the
    /// field it goes to the end of the text.
    ///
    /// It is one undo step in a field that has the keyboard; a field without it
    /// has no undo steps. It never goes inside the tag of a file. While an input
    /// method composes text it waits, and it keeps its place.
    func insert(_ text: String) {
        let id = keepPlace()
        whenTextIsComplete { self.insert(text, at: id, endsWithSpace: false) }
    }

    /// As `insert(_:)`, with a space after the tag, so that the user can write on.
    func insertTag(_ tag: String) {
        let id = keepPlace()
        whenTextIsComplete { self.insert(tag, at: id, endsWithSpace: true) }
    }

    /// Changes the text as one undo step.
    func changeDraft(_ change: @escaping @MainActor (String) -> String) {
        whenTextIsComplete { [self] in
            let text = change(draft)
            let edit = ChatTextEdit(from: draft, to: text)
            guard edit.range.length > 0 || edit.length > 0 else { return }
            replace(
                edit.range,
                with: (text as NSString).substring(
                    with: NSRange(location: edit.range.location, length: edit.length)))
        }
    }

    /// The place stays right while the user writes on.
    private func keepPlace() -> UUID {
        let id = UUID()
        places[id] =
            field?.selection ?? NSRange(location: (draft as NSString).length, length: 0)
        return id
    }

    /// Writes a text of Rafu at `range`.
    func writeByVoice(_ text: String, at range: NSRange) {
        isVoiceWriting = true
        defer { isVoiceWriting = false }
        write(text, at: range)
    }

    /// Writes `text` at `range`. The text is the user's from now on.
    func write(_ text: String, at range: NSRange) {
        let id = UUID()
        places[id] = range
        insert(text, at: id, endsWithSpace: false)
    }

    /// The field takes the keyboard now, so that the next change is an undo step.
    func focusField() {
        if let fieldHandle, fieldHandle.owner === self { fieldHandle.focusNow() }
    }

    func whenFieldTextIsComplete(_ edit: @escaping @MainActor () -> Void) {
        whenTextIsComplete(edit)
    }

    /// An input method composes text in the field.
    var isComposing: Bool { field?.isComposing ?? false }

    /// A window shows the field, so the user can read the draft.
    var isFieldVisible: Bool { field?.isVisible ?? false }

    /// The user changed the text in the field.
    func noteTyped(now: Date = Date()) {
        guard !isVoiceWriting else { return }
        userTypedAt = now
    }

    private func voiceDraftChanged() {
        draftRevision += 1
        guard !isVoiceWriting else { return }
        endVoiceHold(.changed)
        var changed = voice
        if changed.written != nil { changed.isEdited = true }
        changed.written = nil
        changed.before = nil
        changed.taken = nil
        if draft.isEmpty {
            changed.isEdited = false
            changed.target = nil
            changed.choices = []
        }
        if changed != voice { voice = changed }
    }

    private func whenTextIsComplete(_ edit: @escaping @MainActor () -> Void) {
        if let field { field.whenTextIsComplete(edit) } else { edit() }
    }

    private func insert(_ text: String, at id: UUID, endsWithSpace: Bool) {
        guard let place = places.removeValue(forKey: id) else { return }
        let end = (draft as NSString).length
        let start = min(place.location, end)
        let range = quotes.widened(
            files.widened(
                NSRange(location: start, length: min(place.length, end - start)), in: draft),
            in: draft)
        let words = ChatTextEdit.spaced(
            text, replacing: range, in: draft, endsWithSpace: endsWithSpace)
        ownEdit = ChatTextEdit(range: range, length: (words as NSString).length)
        defer { ownEdit = nil }
        replace(range, with: words)
    }

    private func replace(_ range: NSRange, with text: String) {
        guard field?.replace(range, with: text, in: draft) != true else { return }
        draft = (draft as NSString).replacingCharacters(in: range, with: text)
    }

    private func draftChanged(from old: String) {
        if let sentMessage, draft == sentMessage.draft, attachments.isEmpty,
            quotes.quotes.isEmpty, field?.isUndoing == true
        {
            files = sentMessage.files
            selection.places = sentMessage.places
            quotes = sentMessage.quotes
            return
        }
        guard !places.isEmpty || !files.given.isEmpty || !quotes.given.isEmpty else { return }
        if !places.isEmpty {
            // The next text for the same place comes after the text of Rafu.
            let edit = ownEdit ?? ChatTextEdit(from: old, to: draft)
            places = places.mapValues { edit.moved($0, movesAtEdge: ownEdit != nil) }
        }
        var changed = files
        changed.textChanged(from: old, to: draft)
        if changed != files { files = changed }
        var changedQuotes = quotes
        changedQuotes.textChanged(from: old, to: draft)
        if changedQuotes != quotes { quotes = changedQuotes }
    }

    // MARK: Files

    func add(_ item: ChatPasteboard.Item) {
        switch item {
        case .files(let urls): addFiles(urls)
        case .picture(let data): addPicture(data)
        }
    }

    /// Puts the tags of the files at the insertion point. A file that the message
    /// has already gets a second mention.
    @discardableResult
    func addFiles(_ urls: [URL]) -> Task<Void, Never> {
        adding(paths: urls.map(ChatAttachmentIntake.path)) { [existing = attachments] in
            await ChatAttachmentIntake.check(urls, existing: existing)
        }
    }

    /// Saves the picture as a file of Rafu.
    @discardableResult
    func addPicture(_ data: Data) -> Task<Void, Never> {
        guard attachments.count < ChatAttachmentLimits.countPerMessage else {
            attachmentNotice = ChatAttachmentIntake.notice([.tooMany(count: 1)])
            return Task {}
        }
        return adding { [store] in
            do {
                return .init(refs: [try await store.save(picture: data)])
            } catch {
                return .init(problems: [.picture(reason: ChatAttachmentFiles.reason(error))])
            }
        }
    }

    /// - Parameters:
    ///   - paths: The files in the order of the user, also those that the message
    ///     has. Empty for a new picture.
    ///   - returned: The files of a message that comes back. The text has their
    ///     tags already.
    private func adding(
        paths: [String] = [], returned: [String: Int] = [:],
        _ look: @escaping @MainActor () async -> ChatAttachmentIntake.Checked
    ) -> Task<Void, Never> {
        store.keepFiles(of: self)
        attachmentNotice = nil
        addingCount += 1
        let id = keepPlace()
        let task = Task { [previous = lastAdding] in
            let checked = await look()
            await previous?.value
            whenTextIsComplete {
                self.added(checked, paths: paths, returned: returned, at: id)
            }
        }
        lastAdding = task
        return task
    }

    private func added(
        _ checked: ChatAttachmentIntake.Checked, paths: [String], returned: [String: Int],
        at id: UUID
    ) {
        addingCount -= 1
        var tags: [String] = []
        var count = attachments.count
        var tooMany = 0
        for path in paths.isEmpty ? checked.refs.map(\.path) : paths {
            // Another paste can have ended in the meantime.
            if let tag = attachments.first(where: { $0.path == path })?.token?.text {
                if !tags.contains(tag) { tags.append(tag) }
                continue
            }
            guard let ref = checked.refs.first(where: { $0.path == path }) else { continue }
            guard count < ChatAttachmentLimits.countPerMessage else {
                tooMany += 1
                continue
            }
            guard let new = files.add(ref.numbered(returned[path]), in: draft) else { continue }
            count += 1
            if returned[path] == nil, let tag = new.token?.text { tags.append(tag) }
        }
        if tags.isEmpty {
            places[id] = nil
        } else {
            insert(tags.joined(separator: " "), at: id, endsWithSpace: true)
        }
        var problems = checked.problems
        if tooMany > 0 { problems.append(.tooMany(count: tooMany)) }
        if let notice = ChatAttachmentIntake.notice(problems) { attachmentNotice = notice }
    }

    /// Takes each tag of the file out of the text, and the file with them.
    func removeAttachment(_ attachment: ChatAttachmentRef) {
        changeDraft { [self] in files.removing(attachment, from: $0) }
        attachmentNotice = nil
    }

    /// Moves a message that was not sent from the conversation to the composer. It
    /// stays in the conversation too when the composer has no room for its files.
    @discardableResult
    func takeBack(_ row: ChatRow, of agent: CanvasCardID) -> Task<Void, Never> {
        guard case .pending(let id) = row.id,
            case .pending(let text, let files, _, let delivery) = row.content,
            delivery.offersPutBack
        else { return Task {} }
        let paths = Set(attachments.map(\.path)).union(files.map(\.path))
        if paths.count <= ChatAttachmentLimits.countPerMessage {
            conversations[agent]?.removePending(id: id)
        }
        return putBack(text, attachments: files, quotes: row.quotes, frame: row.frame)
    }

    /// Puts the parts of a message in the composer again, below the text that is
    /// there now. The files keep their numbers when these are free.
    @discardableResult
    func putBack(
        _ text: String, attachments: [ChatAttachmentRef], quotes returnedQuotes: [ChatQuote] = [],
        frame: CanvasCardID? = nil
    ) -> Task<Void, Never> {
        var kept = files
        var (text, returned) = kept.takeBack(text, files: attachments)
        files = kept
        let back = quotes.takeBack(text, quotes: returnedQuotes)
        if let back { text = back.text }
        defer {
            for quote in back?.quotes ?? [] {
                selection.places[quote.number] = selection.knownPlace(of: quote)
                quotes.add(quote, in: draft)
            }
            if !returnedQuotes.isEmpty { store.keepFiles(of: self) }
        }
        if !text.isEmpty { draft = isDraftEmpty ? text : draft + "\n" + text }
        // One message is about one frame.
        if let frame, frameReference == nil, let words = ChatFrameLine.reference(in: text) {
            frameReference = frame
            frameWords = words
        }
        guard !returned.isEmpty else { return Task {} }
        let numbers = returned.compactMap { ref in ref.number.map { (ref.path, $0) } }
        return adding(
            paths: returned.map(\.path),
            returned: Dictionary(numbers, uniquingKeysWith: { first, _ in first })
        ) { [existing = self.attachments] in
            await ChatAttachmentIntake.check(
                returned.map { URL(filePath: $0.path, directoryHint: .notDirectory) },
                existing: existing)
        }
    }

    /// Why the text and the files do not fit in one line. The Send button is off
    /// then. A text with no files gets its reason at the send.
    func sizeProblem(in agents: [ChatAgentEntry]) -> String? {
        guard !attachments.isEmpty || !quotes.quotes.isEmpty else { return nil }
        // No need to look for names in a text that is much too long.
        let route = route(in: agents)
        let isLong = draft.utf8.count > ChatMessageSender.maximumBytes * 4
        let words =
            isLong
            ? draft
            : ChatMessageSender.typedLine(
                draft, quotes: quotes.quotes, frame: frameReference,
                target: route.target?.mention ?? "",
                agents: Set(agents.map(\.mention)))
        let byteCount = ChatMessageSender.line(
            words, attachments: attachments, cli: route.target?.cli
        ).utf8.count
        guard byteCount > ChatMessageSender.maximumBytes else { return nil }
        return ChatMessageSender.sizeReason(
            byteCount, files: attachments.count, quotes: quotes.quotes.count)
    }

    func canSend(in agents: [ChatAgentEntry]) -> Bool {
        route(in: agents).target != nil && addingCount == 0
            && (!isDraftEmpty || !attachments.isEmpty) && sizeProblem(in: agents) == nil
    }

    /// Removes the old pictures of Rafu, one time for each run.
    func sweepFiles() { store.sweepOnce() }

    /// Asks an agent to write the wrong views of its last reply again. The message
    /// field keeps its text.
    ///
    /// - Returns: The reason when Rafu cannot send it.
    func askToFix(
        _ note: String, agent: CanvasCardID, board: CanvasBoardState, session: WorkspaceSession,
        sender: any ChatMessageSending
    ) -> String? {
        switch sender.send(note, attachments: [], to: agent, on: board, session: session) {
        case .sent(let message), .held(let message):
            conversations[agent]?.addPending(message)
            return nil
        case .refused(let reason): return reason
        }
    }

    /// Does nothing when the message is empty, the name is ambiguous, or Rafu
    /// still looks at a file.
    @discardableResult
    func send(
        agents: [ChatAgentEntry], board: CanvasBoardState, session: WorkspaceSession,
        sender: (any ChatMessageSending)?
    ) -> ChatSendResult? {
        endVoiceHold(.sentByHand)
        // The user reads first that the message is not about the frame now.
        if checkFrame(on: board) { return nil }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isDraftEmpty || !attachments.isEmpty, addingCount == 0,
            let target = route(in: agents).target
        else { return nil }
        guard let sender else {
            let reason = "Rafu cannot send messages at this time."
            refusal = reason
            return .refused(reason)
        }
        let result = sender.send(
            text, attachments: attachments, quotes: quotes.quotes, frame: frameReference,
            to: target.cardID, on: board, session: session)
        switch result {
        case .sent(let message), .held(let message):
            conversations[target.id]?.addPending(message)
            sentMessage = SentMessage(
                draft: draft, files: files, quotes: quotes, places: selection.places)
            files = ChatMessageFiles()
            quotes = ChatMessageQuotes()
            selection.places = [:]
            selection.hot = nil
            selection.viewBar = nil
            draft = ""
            attachmentNotice = nil
            chosenCardID = nil
            sentElsewhere = target.id == openAgent(in: agents)?.id ? nil : target.id
            startedCardID = message.state == .held(.stopped) ? target.id : nil
            userTypedAt = nil
            showNextWaiting()
        case .refused(let reason):
            refusal = reason
            refusedCardID = target.id
        }
        return result
    }
}
