import AppKit
import Observation
import SwiftUI

/// Which kind of view presents a board's live content.
nonisolated enum CanvasPresenter: Equatable, Sendable {
    /// A board view: it mounts every card, so it can show any terminal.
    case board
    /// The panel at the right of Ensemble Chat: it mounts one card at a time.
    case chatPanel
}

/// Who presents a board's live content, seen from one view.
nonisolated enum CanvasPresenterStanding: Equatable, Sendable {
    case mine
    case free
    case other(CanvasPresenter)
}

/// Resource owners are window scoped and excluded from document persistence.
/// Native text and views stay here; the board exposes only small metadata.
@Observable
final class CanvasBoardResources {
    @ObservationIgnored weak var session: WorkspaceSession?
    @ObservationIgnored weak var board: CanvasBoardState?
    private var owner: UUID?
    private(set) var presenter = CanvasPresenter.board
    @ObservationIgnored private var notes: [CanvasCardID: CanvasNoteBuffer] = [:]
    @ObservationIgnored private(set) var webs: [CanvasCardID: CanvasWebPreviewController] = [:]
    /// Cards the user switched away from their default Markdown face. View
    /// state only: it is never saved, so every reopen starts from the default.
    private(set) var markdownCardShowsSource: [CanvasCardID: Bool] = [:]
    private(set) var isWindowAvailable = true
    /// Images from the web for this Ensemble's generated views (wave 3). It
    /// makes no network session until the first allowed image asks.
    @ObservationIgnored let remoteImages: RemoteImageProvider
    var isPresented: Bool { owner != nil }
    var permitsLiveContent: Bool { isPresented && isWindowAvailable }
    /// A visible board view can mount any card now. False while the chat panel
    /// presents: a request to start "in the card" would then find no card.
    var hostsBoardCards: Bool { permitsLiveContent && presenter == .board }

    init(board: CanvasBoardState, session: WorkspaceSession) {
        self.board = board
        self.session = session
        self.remoteImages = RemoteImageProvider(board: board)
        board.stopLiveContent = { [weak self] in self?.leaveInteractiveContent() }
    }
    func canPresent(owner: UUID?) -> Bool { owner != nil && self.owner == owner }
    /// The newest call wins. The view that loses the presentation shows a
    /// notice, so one note or terminal never has two live views.
    func present(owner: UUID, as presenter: CanvasPresenter = .board) {
        self.owner = owner
        self.presenter = presenter
    }
    func standing(of owner: UUID) -> CanvasPresenterStanding {
        guard let current = self.owner else { return .free }
        return current == owner ? .mine : .other(presenter)
    }
    func hide(owner: UUID) {
        Task { [weak self] in
            await Task.yield()
            guard let self, self.owner == owner else { return }
            self.owner = nil
            releasePresentation()
        }
    }
    func note(for card: CanvasCard) -> CanvasNoteBuffer? {
        if let note = notes[card.id] { return note }
        guard case .note(let snapshot) = card.content else { return nil }
        let note = CanvasNoteBuffer(snapshot: snapshot)
        // A copy of a card has the cover file of the first card.
        if case .picture(let path) = CanvasNoteCoverChoice(card: card) {
            CanvasNotePictureFiles.shared.noteHas([path], note: note.id)
        }
        note.edited = { [weak board] in board?.markNoteEdited(card.id) }
        board?.noteSnapshots[card.id] = { [weak note] in try note?.snapshot() ?? snapshot }
        note.closed = { [weak board, weak session] note, text in
            // A note of a board that was not saved keeps its pictures.
            guard let board, !board.isDirty else { return }
            CanvasNotePictureFiles.shared.noteClosed(
                note, text: board.cards.contains { $0.id == card.id } ? text : nil
            ) { await session?.canvasNoteTexts() }
        }
        notes[card.id] = note
        return note
    }
    func web(for card: CanvasCard) -> CanvasWebPreviewController? {
        if let value = webs[card.id] { return value }
        guard case .web(let destination) = card.content else { return nil }
        let value = CanvasWebPreviewController(destination: destination) { [weak session] in
            session?.canvasWebSleeper.now() ?? Date()
        }
        webs[card.id] = value
        return value
    }
    /// Whether a file card draws raw source. A card without a choice uses
    /// `defaultShowsSource` for its path.
    func showsSource(for card: CanvasCardID, path: String) -> Bool {
        markdownCardShowsSource[card] ?? CanvasMarkdownCard.defaultShowsSource(path: path)
    }
    func toggleSource(for card: CanvasCardID, path: String) {
        markdownCardShowsSource[card] = !showsSource(for: card, path: path)
    }
    func prune() {
        guard let board else { return }
        let retained = board.retainedNoteIDs
        for id in Array(notes.keys) where !retained.contains(id) {
            notes[id] = nil
            board.noteSnapshots[id] = nil
        }
        let current = Set(board.cards.map(\.id))
        for id in Array(markdownCardShowsSource.keys) where !current.contains(id) {
            markdownCardShowsSource[id] = nil
        }
        for id in Array(webs.keys) where !current.contains(id) {
            webs[id]?.stop()
            webs[id] = nil
        }
        // Undo, Redo and a reload can give a web card another address.
        for card in board.cards {
            if case .web(let destination) = card.content { webs[card.id]?.adopt(destination) }
        }
        session?.releaseCanvasTerminalLeasesWithoutCards(on: board)
    }
    func stop(cards: Set<CanvasCardID>) {
        for id in cards {
            markdownCardShowsSource[id] = nil
            webs[id]?.stop()
            webs[id] = nil
        }
        leaveInteractiveContent()
    }
    /// The board's window is hidden (another Space, a covering app, the
    /// screen lock). The terminal views go, and web pages stay live until they
    /// are old (`CanvasWebSleeper`); a terminal
    /// card that had the keys is remembered, so `windowBecameAvailable` can
    /// give them back. Without that, the board took the keys and the next
    /// letter typed "into the terminal" ran a board tool.
    func pause() {
        let remembered = board.flatMap { board in
            CanvasContentFocusRestore.remembered(
                contentIsActive: board.contentIsActive, focusedCardID: board.focusedCardID,
                focusedCardIsTerminal: board.focusedCardID.map { isTerminalCard($0, on: board) }
                    ?? false,
                pending: board.contentFocusToRestore)
        }
        isWindowAvailable = false
        releasePresentation()
        board?.contentFocusToRestore = remembered
    }
    /// The window shows again. A terminal card that had the keys when it was
    /// hidden gets them back through the same path as a click on it: the
    /// card claims its lease and makes its terminal the first responder
    /// (`CanvasTerminalCard`, `onChange(of: active)`).
    func windowBecameAvailable() {
        isWindowAvailable = true
        for web in webs.values where web.webView?.window != nil { web.touch() }
        guard let board, let pending = board.contentFocusToRestore else { return }
        board.contentFocusToRestore = nil
        guard
            let id = CanvasContentFocusRestore.restored(
                pending: pending, isTerminalCardOnBoard: isTerminalCard(pending, on: board))
        else { return }
        board.focus(id)
    }
    private func isTerminalCard(_ id: CanvasCardID, on board: CanvasBoardState) -> Bool {
        guard let card = board.cards.first(where: { $0.id == id }) else { return false }
        if case .terminal = card.content { return true }
        return false
    }
    /// The board closes, or its window does: each page goes with its sign-in.
    func stopAll() {
        releasePresentation()
        for web in webs.values { web.stop() }
    }
    /// No view shows the board now. Its web pages stay, and sleep when nobody
    /// uses them (`CanvasWebHibernationPolicy`).
    private func releasePresentation() {
        remoteImages.cancelInFlight()
        if let session, let board {
            let owned = session.canvasTerminalOwners.filter { $0.value == board.id }.map(\.key)
            for id in owned {
                session.canvasTerminalOwners[id] = nil
                // A confirmed group close can precede this deferred Canvas hide.
                guard session.terminal.terminalGroup(id) != nil else { continue }
                session.hideTerminalGroup(id)
            }
        }
        leaveInteractiveContent()
    }
    private func leaveInteractiveContent() {
        guard let session, let board else { return }
        for (id, canvasID) in session.canvasTerminalOwners where canvasID == board.id {
            for pane in session.terminal.terminalGroup(id)?.panes ?? [] {
                session.terminal.terminalController(for: pane.id)?.resignNativeFocus()
            }
        }
        for web in webs.values {
            web.wantsAddressFocus = false
            if let view = web.webView, let first = view.window?.firstResponder as? NSView,
                first.isDescendant(of: view)
            {
                view.window?.makeFirstResponder(nil)
            }
        }
        for note in notes.values {
            if note.textView.window?.firstResponder === note.textView {
                note.textView.window?.makeFirstResponder(nil)
            }
        }
        // Hiding or leaving never sends input and never restarts a resource.
        board.contentIsActive = false
        // Leaving content, or hiding the board, ends a pending restore too
        // (`pause` sets it again after this).
        board.contentFocusToRestore = nil
    }
}

/// The keys of a terminal card across a hidden window. Before this, after a
/// Space or app switch the terminal no longer had the keys, and letters ran
/// board tools. See `docs/references/ensemble-terminal-focus-restore.md`.
nonisolated enum CanvasContentFocusRestore {
    /// The card `pause` remembers: the focused terminal card while its
    /// content has the keys, else the card a previous `pause` remembered
    /// (a second hide notification must not forget it).
    static func remembered(
        contentIsActive: Bool, focusedCardID: CanvasCardID?, focusedCardIsTerminal: Bool,
        pending: CanvasCardID?
    ) -> CanvasCardID? {
        if contentIsActive, focusedCardIsTerminal, let focusedCardID { return focusedCardID }
        return pending
    }

    /// The card to focus when the window shows again: the remembered card
    /// while it is still a terminal card on the board.
    static func restored(pending: CanvasCardID?, isTerminalCardOnBoard: Bool) -> CanvasCardID? {
        isTerminalCardOnBoard ? pending : nil
    }

    /// Card content has the keys, or a terminal card is about to get them
    /// back. The board's own keys (letters, Return, arrows, Delete, Tab)
    /// stay off while this is true.
    static func contentHoldsKeys(contentIsActive: Bool, pending: CanvasCardID?) -> Bool {
        contentIsActive || pending != nil
    }
}

extension WorkspaceSession {
    /// The lease follows the card, so a card view going away never releases
    /// it. A card that leaves the board (an undo of its add, a delete, a
    /// reload) does: this drops every lease `board` holds for a group with no
    /// terminal card on it, so the group can show in an editor tab again.
    func releaseCanvasTerminalLeasesWithoutCards(on board: CanvasBoardState) {
        let onBoard = Set(
            board.cards.compactMap { card -> TerminalGroupID? in
                if case .terminal(let id) = card.content { id } else { nil }
            })
        for (groupID, owner) in canvasTerminalOwners
        where owner == board.id && !onBoard.contains(groupID) {
            canvasTerminalOwners[groupID] = nil
        }
    }

    func installCanvasResources(for board: CanvasBoardState) {
        if canvasResources[board.id]?.board === board { return }
        // A board opens: stored profile choices of cards it no longer has go.
        CanvasAgentProfiles.current.prune(board)
        canvasResources[board.id]?.stopAll()
        canvasResources[board.id] = CanvasBoardResources(board: board, session: self)
        canvasWebSleeper.session = self
        canvas.onBoardHidden = { [weak self] id in self?.canvasResources[id]?.stopAll() }
        canvas.prepareResourceSnapshot = { [weak self] document in
            let ids = Set(
                document.cards.compactMap { card -> TerminalGroupID? in
                    if case .terminal(let id) = card.content { id } else { nil }
                })
            document.terminalGroups = self?.canvasTerminalRestoration(ids)
        }
    }
    /// Loads the page that an agent added after the user approved this exact
    /// address: that answer is the user action. A page of an app on this Mac got
    /// no question, so it stays unloaded.
    func connectApprovedCanvasWeb(_ id: CanvasCardID, board boardID: CanvasID) {
        guard
            case .web(let destination)? = canvas.boards[boardID]?.cards
                .first(where: { $0.id == id })?.content, destination.staysOnSite
        else { return }
        connectCanvasWeb(id, board: boardID)
    }

    /// Loads the card's saved address, or wakes its page. Only a user action
    /// comes here, or the approval of the address (`connectApprovedCanvasWeb`).
    func connectCanvasWeb(_ id: CanvasCardID, board boardID: CanvasID) {
        guard let web = presentedCanvasWeb(id, board: boardID) else { return }
        web.connect()
        canvasWebSleeper.pageLoaded(web)
    }

    /// Goes to the address that the user typed in the card's address bar, and
    /// saves it. This is the only way to a site that is not on this Mac.
    func openCanvasWeb(_ id: CanvasCardID, board boardID: CanvasID, typed text: String) throws {
        guard let web = presentedCanvasWeb(id, board: boardID),
            let board = canvas.boards[boardID]
        else { throw CanvasError.unavailable }
        let destination = try CanvasWebDestination(typed: text)
        if destination != web.destination {
            let old = web.destination
            try board.edit { value in
                guard let index = value.cards.firstIndex(where: { $0.id == id }) else { return }
                value.cards[index].content = .web(destination: destination)
                if old.isAutomaticTitle(value.cards[index].title) {
                    value.cards[index].title = String(destination.siteLabel.prefix(120))
                }
            }
        }
        web.open(destination)
        canvasWebSleeper.pageLoaded(web)
    }

    private func presentedCanvasWeb(_ id: CanvasCardID, board boardID: CanvasID)
        -> CanvasWebPreviewController?
    {
        guard let resources = canvasResources[boardID], resources.permitsLiveContent,
            let card = canvas.boards[boardID]?.cards.first(where: { $0.id == id })
        else { return nil }
        return resources.web(for: card)
    }

    /// Adds a web card with no address. Its address bar takes the keyboard.
    func addCanvasWebPage(_ id: CanvasID) {
        guard let board = canvas.boards[id] else { return }
        performCanvasEdit(board) {
            let card = try board.add(
                title: CanvasWebDestination.blankTitle, content: .web(destination: .blank))
            focusCanvasWebAddress(card, on: board)
        }
    }

    /// Command-L, and a new web card: shows the card and puts the keyboard in
    /// its address bar.
    func focusCanvasWebAddress(_ id: CanvasCardID, on board: CanvasBoardState) {
        guard let card = board.cards.first(where: { $0.id == id }) else { return }
        if EnsembleViewSwitching.mode(for: board.id, in: .ensemble) == .chat {
            EnsembleChatViewStates.shared.state(for: board).panel.item = .card(id)
        } else if !CanvasZoomFace(scale: board.viewport.scale).showsLiveContent {
            board.zoomToCard(id)
        }
        board.focus(id)
        canvasResources[board.id]?.web(for: card)?.wantsAddressFocus = true
    }

    /// The web card that Command-L is for: the one that the side panel of the
    /// chat shows, or the focused or selected one on the board.
    func canvasWebAddressCard(on board: CanvasBoardState, viewMode: CanvasViewMode)
        -> CanvasCardID?
    {
        let id =
            viewMode == .chat
            ? EnsembleChatViewStates.shared.state(for: board).panel.item?.cardID
            : board.focusedCardID ?? (board.selection.count == 1 ? board.selection.first : nil)
        guard let card = board.cards.first(where: { $0.id == id }), case .web = card.content else {
            return nil
        }
        return card.id
    }
}
