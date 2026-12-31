import Observation
import RafuCore
import SwiftUI

/// What the panel at the right of the chat shows.
nonisolated enum ChatPanelItem: Hashable, Sendable {
    case card(CanvasCardID)
    /// The live terminal of the agent on this card.
    case terminal(CanvasCardID)
    case links
    case frame(CanvasCardID)
    /// The files of one reply, in `ChatPanelSelection.shared`. No card.
    case shared
    /// The file that the user opened, in `ChatPanelSelection.files`. No card.
    case file
}

/// The files of one reply that the panel shows, and which one of them. Not saved.
nonisolated struct ChatSharedSelection: Equatable, Sendable {
    let shared: ChatSharedFiles
    var index: Int
    /// The agent that shared them.
    let card: CanvasCardID
    let row: ChatRow.ID
    let sessionID: String
    /// See `ChatSharedSource.conversation`.
    var conversation: String?
    /// False after the row left the conversation.
    var isInConversation = true

    var file: ChatSharedFile? {
        shared.files.indices.contains(index) ? shared.files[index] : nil
    }

    /// Stops at the ends.
    ///
    /// - Returns: False when there is no file on that side.
    mutating func step(_ step: Int) -> Bool {
        guard shared.files.indices.contains(index + step) else { return false }
        index += step
        return true
    }
}

/// The keyboard goes back to a tile in the chat. Each request is a new one.
nonisolated struct ChatSharedFocus: Equatable, Sendable {
    let row: ChatRow.ID
    let index: Int
    let id = UUID()
}

/// The state of one chat panel. Each chat view owns its own.
@Observable
@MainActor
final class ChatPanelSelection {
    /// Each chat view owns one of these, so this tells apart the same sound or
    /// video playing in this chat from the same file in another window.
    @ObservationIgnored let windowID = UUID()
    /// Nil when the panel is closed.
    var item: ChatPanelItem? {
        didSet {
            // To open a card brings its tab back.
            if let id = item?.cardID, closed.contains(id) { closed.remove(id) }
            if item != oldValue {
                // A panel that closes can keep its views for its fade: they must not
                // take a press from before.
                mediaStart = nil
                media.releasePanel(window: windowID)
            }
        }
    }
    /// The cards whose tab the user closed. They stay on the board.
    var closed: Set<CanvasCardID> = [] {
        didSet {
            if let board, closed != oldValue {
                ChatPanelClosedTabs.store(closed, for: board, in: .standard)
            }
        }
    }
    /// The tab "Shared files". Nil when it is closed.
    private(set) var shared: ChatSharedSelection? {
        didSet {
            if shared?.file?.path != oldValue?.file?.path {
                media.releasePanel(window: windowID)
            }
        }
    }
    /// The one player of the app. A test gives its own, with an engine double.
    @ObservationIgnored var media = ChatMediaPlayback.shared
    /// The user pressed Play for the file that the panel shows. Nil when the view of
    /// the file took it.
    private(set) var mediaStart: ChatMediaStart?
    /// Goes up when the open shared file must take the keyboard.
    private(set) var sharedKeysRequest = 0
    private(set) var sharedFocus: ChatSharedFocus?
    let sharedStage = ChatSharedStageState()
    let sharedGrants = ChatSharedGrants()
    @ObservationIgnored var sharedFolders = ChatSharedFolderList.shared
    /// The files that the user opened from the chat. Empty while the tab is closed.
    private(set) var files = ChatFileTrail() {
        didSet {
            if files.current?.file.path != oldValue.current?.file.path {
                media.releasePanel(window: windowID)
            }
        }
    }
    /// Goes up when the open file must take the keyboard.
    private(set) var fileKeysRequest = 0
    let filePlaces = ChatFilePlaces()
    /// The board that remembers the closed tabs. Nil remembers nothing.
    @ObservationIgnored private var board: CanvasID?
    /// In points.
    var width: Double
    var isFullSize: Bool
    /// The `+` list is open.
    var isAdding = false

    init(item: ChatPanelItem? = nil, width: Double = 420, isFullSize: Bool = false) {
        self.item = item
        self.width = width
        self.isFullSize = isFullSize
    }

    /// Takes the closed tabs of the last time, and keeps them from now on.
    func remember(for board: CanvasID) {
        closed = ChatPanelClosedTabs.stored(for: board, in: .standard)
        self.board = board
    }

    /// Opens the tab "Shared files" on a file of a reply. A picture of a pair that
    /// the agent marked opens beside the other one.
    ///
    /// - Parameter plays: Starts a video. Only for a press of the user on it.
    func openShared(_ selection: ChatSharedSelection, plays: Bool = false) {
        guard selection.file != nil else { return }
        let index = selection.index
        if selection.shared.pairs.contains(where: { $0.first == index || $0.second == index }) {
            sharedStage.compare(true)
        } else if selection.row != shared?.row || !selection.shared.pairs.isEmpty {
            sharedStage.compare(false)
        }
        shared = selection
        item = .shared
        sharedKeysRequest += 1
        mediaStart = nil
        if plays, let path = selection.file?.path { startMedia(path) }
    }

    /// The user pressed Play for the open file.
    func startMedia(_ path: String, canPause: Bool = false) {
        mediaStart = ChatMediaStart(path: path, canPause: canPause)
    }

    /// The view of the file has the press now.
    func answerMediaStart() { mediaStart = nil }

    func mediaKey(_ path: String, sessionID: String) -> ChatMediaKey {
        ChatMediaKey(window: windowID, sessionID: sessionID, place: .panel, path: path)
    }

    /// Opens the tab for one file. The keyboard stays where it is, because the user
    /// can be in the message field.
    func openFile(_ file: ChatOpenFile) {
        mediaStart = nil
        files.open(file)
        filePlaces.keep(only: files.files)
        item = .file
    }

    /// Back or forward in the opened files.
    func stepFile(_ step: Int) {
        mediaStart = nil
        files.step(step)
    }

    func focusFileKeys() { fileKeysRequest += 1 }

    func showShared(_ index: Int) {
        guard shared?.shared.files.indices.contains(index) == true else { return }
        mediaStart = nil
        shared?.index = index
    }

    func stepShared(_ step: Int) {
        guard var next = shared, next.step(step) else { return }
        mediaStart = nil
        shared = next
    }

    /// The rows of the conversation of `card` changed.
    func checkShared(of card: CanvasCardID, in rows: [ChatRow]) {
        guard let shared, shared.card == card else { return }
        let isThere = rows.contains { $0.id == shared.row }
        if isThere != shared.isInConversation { self.shared?.isInConversation = isThere }
    }

    /// The tile has the keyboard now.
    func answerSharedFocus() { sharedFocus = nil }

    func focusSharedKeys() { sharedKeysRequest += 1 }

    /// Escape in the panel: the keyboard goes to the tile in the chat.
    func focusSharedTile() {
        guard let shared else { return }
        isFullSize = false
        sharedFocus = ChatSharedFocus(row: shared.row, index: shared.index)
    }

    /// The cards that the panel opens on by itself.
    func cardsWithTab(_ cards: [CanvasCard]) -> [CanvasCard] {
        cards.filter { !closed.contains($0.id) }
    }

    /// Closes tabs. The open one gives its place to a tab beside it. The
    /// message links always stay.
    func closeTabs(_ tabs: Set<ChatPanelItem>, in items: [ChatPanelItem]) {
        let ids = tabs.compactMap(\.cardID)
        guard !ids.isEmpty || !tabs.isDisjoint(with: [.shared, .file]) else { return }
        if let item, tabs.contains(item) {
            self.item = ChatPanelTabs.afterClosing(tabs, open: item, in: items)
        }
        if tabs.contains(.shared) { shared = nil }
        if tabs.contains(.file) {
            files = ChatFileTrail()
            filePlaces.keep(only: [])
        }
        closed.formUnion(ids)
    }
}

/// What the message to the open agent is about.
nonisolated enum ChatSharedAsk: Equatable, Sendable {
    /// The files go with the message.
    case about(paths: [String])
    /// The file is not there now.
    case makeAgain(name: String)
}

private struct ChatAskAboutFrameKey: EnvironmentKey {
    static let defaultValue: (@MainActor (CanvasCardID) -> Void)? = nil
}

private struct ChatAskAboutFileKey: EnvironmentKey {
    static let defaultValue: (@MainActor (ChatSharedAsk) -> Void)? = nil
}

extension EnvironmentValues {
    /// Starts a message to the open agent about a shared file. The host sets it.
    var chatAskAboutFile: (@MainActor (ChatSharedAsk) -> Void)? {
        get { self[ChatAskAboutFileKey.self] }
        set { self[ChatAskAboutFileKey.self] = newValue }
    }

    /// Starts a message to the open agent about this frame. The host of the
    /// chat sets it; while it is nil, the panel has no "Ask" button.
    var chatAskAboutFrame: (@MainActor (CanvasCardID) -> Void)? {
        get { self[ChatAskAboutFrameKey.self] }
        set { self[ChatAskAboutFrameKey.self] = newValue }
    }
}
