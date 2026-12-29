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
        }
    }
    /// The files of the message in the composer, in the order of the user.
    private(set) var attachments: [ChatAttachmentRef] = [] {
        didSet {
            guard attachments != oldValue else { return }
            clearRefusal()
            sentElsewhere = nil
            startedCardID = nil
        }
    }
    /// Why a file is not in the message.
    private(set) var attachmentNotice: String?
    /// The pastes and drops that Rafu still looks at.
    private(set) var addingCount = 0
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

    @ObservationIgnored private let files: ChatAttachmentFiles

    init(files: ChatAttachmentFiles = .shared) { self.files = files }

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
        ChatRouting.route(
            names: names, agents: agents, open: openAgent(in: agents), chosen: chosenCardID)
    }

    /// The answer to an ambiguous name. It is for this message only.
    func choose(_ card: CanvasCardID) {
        chosenCardID = card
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

    // MARK: Files

    func add(_ item: ChatPasteboard.Item) {
        switch item {
        case .files(let urls): addFiles(urls)
        case .picture(let data): addPicture(data)
        }
    }

    @discardableResult
    func addFiles(_ urls: [URL]) -> Task<Void, Never> {
        adding { [existing = attachments] in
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
        return adding { [files] in
            do {
                return .init(refs: [try await files.save(picture: data)])
            } catch {
                return .init(problems: [.picture(reason: ChatAttachmentFiles.reason(error))])
            }
        }
    }

    private func adding(
        _ look: @escaping @MainActor () async -> ChatAttachmentIntake.Checked
    ) -> Task<Void, Never> {
        files.keepFiles(of: self)
        attachmentNotice = nil
        addingCount += 1
        return Task {
            let checked = await look()
            addingCount -= 1
            // Another paste can have ended in the meantime.
            let new = checked.refs.filter { ref in !attachments.contains { $0.path == ref.path } }
            let room = ChatAttachmentLimits.countPerMessage - attachments.count
            attachments += new.prefix(room)
            var problems = checked.problems
            if new.count > room { problems.append(.tooMany(count: new.count - room)) }
            if let notice = ChatAttachmentIntake.notice(problems) { attachmentNotice = notice }
        }
    }

    func removeAttachment(_ attachment: ChatAttachmentRef) {
        attachments.removeAll { $0 == attachment }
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
        return putBack(text, attachments: files, frame: row.frame)
    }

    /// Puts the parts of a message in the composer again, below the text that is
    /// there now.
    @discardableResult
    func putBack(
        _ text: String, attachments: [ChatAttachmentRef], frame: CanvasCardID? = nil
    ) -> Task<Void, Never> {
        if !text.isEmpty { draft = isDraftEmpty ? text : draft + "\n" + text }
        // One message is about one frame.
        if let frame, frameReference == nil, let words = ChatFrameLine.reference(in: text) {
            frameReference = frame
            frameWords = words
        }
        guard !attachments.isEmpty else { return Task {} }
        return addFiles(attachments.map { URL(filePath: $0.path, directoryHint: .notDirectory) })
    }

    /// Why the text and the files do not fit in one line. The Send button is off
    /// then. A text with no files gets its reason at the send.
    func sizeProblem(in agents: [ChatAgentEntry]) -> String? {
        guard !attachments.isEmpty else { return nil }
        // No need to look for names in a text that is much too long.
        let isLong = draft.utf8.count > ChatMessageSender.maximumBytes * 4
        let words =
            isLong
            ? draft
            : ChatMessageSender.typedLine(
                draft, frame: frameReference, target: route(in: agents).target?.mention ?? "",
                agents: Set(agents.map(\.mention)))
        let byteCount = ChatAttachmentLine.make(text: words, attachments: attachments).utf8.count
        guard byteCount > ChatMessageSender.maximumBytes else { return nil }
        return ChatMessageSender.sizeReason(byteCount, files: attachments.count)
    }

    func canSend(in agents: [ChatAgentEntry]) -> Bool {
        route(in: agents).target != nil && addingCount == 0
            && (!isDraftEmpty || !attachments.isEmpty) && sizeProblem(in: agents) == nil
    }

    /// Removes the old pictures of Rafu, one time for each run.
    func sweepFiles() { files.sweepOnce() }

    /// Does nothing when the message is empty, the name is ambiguous, or Rafu
    /// still looks at a file.
    func send(
        agents: [ChatAgentEntry], board: CanvasBoardState, session: WorkspaceSession,
        sender: (any ChatMessageSending)?
    ) {
        // The user reads first that the message is not about the frame now.
        if checkFrame(on: board) { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isDraftEmpty || !attachments.isEmpty, addingCount == 0,
            let target = route(in: agents).target
        else { return }
        guard let sender else {
            refusal = "Rafu cannot send messages at this time."
            return
        }
        switch sender.send(
            text, attachments: attachments, frame: frameReference, to: target.cardID, on: board,
            session: session)
        {
        case .sent(let message), .held(let message):
            conversations[target.id]?.addPending(message)
            draft = ""
            attachments = []
            attachmentNotice = nil
            chosenCardID = nil
            sentElsewhere = target.id == openAgent(in: agents)?.id ? nil : target.id
            startedCardID = message.state == .held(.stopped) ? target.id : nil
        case .refused(let reason):
            refusal = reason
            refusedCardID = target.id
        }
    }
}
