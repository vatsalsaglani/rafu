import Foundation
import RafuCore

/// A file that the side panel shows because the user opened it in the chat.
nonisolated struct ChatOpenFile: Identifiable, Equatable, Sendable {
    struct ID: Hashable, Sendable {
        let path: String
        /// Each click is a new one, so that a second click on the same line shows that
        /// line again. Nil in the tab "Shared Files".
        let click: UUID?
    }

    let id: ID
    let file: ChatSharedFile
    /// From the link, starting at 1.
    let line: Int?
    /// The conversation whose "Show" counts for this file.
    let sessionID: String
    /// See `ChatSharedSource.conversation`.
    let conversation: String?
    /// The checkout that has the file, when it is not the open folder itself.
    let worktree: ChatWorktree?

    /// Nil when the path cannot be in a label or on the pasteboard.
    init?(
        path: String, line: Int? = nil, sessionID: String = "", conversation: String? = nil,
        worktree: ChatWorktree? = nil
    ) {
        guard let file = ChatSharedFile(path: path, kind: ChatAttachmentRef.kind(ofPath: path))
        else { return nil }
        id = ID(path: path, click: UUID())
        self.file = file
        self.line = line
        self.sessionID = sessionID
        self.conversation = conversation
        self.worktree = worktree
    }

    /// A file of the tab "Shared Files".
    init(shared file: ChatSharedFile, sessionID: String, conversation: String?) {
        id = ID(path: file.path, click: nil)
        self.file = file
        line = nil
        worktree = nil
        self.sessionID = sessionID
        self.conversation = conversation
    }
}

/// The files that the user opened, one after the other, as the pages of a browser.
/// It has their names only: the text of one file at most is in memory.
nonisolated struct ChatFileTrail: Equatable, Sendable {
    static let limit = 20

    private(set) var files: [ChatOpenFile] = []
    private(set) var index = 0

    var current: ChatOpenFile? { neighbour(0) }

    /// The file on that side of the open one. Nil at the ends.
    func neighbour(_ step: Int) -> ChatOpenFile? {
        files.indices.contains(index + step) ? files[index + step] : nil
    }

    /// The files after the open one go away. Another line of the open file takes its
    /// place, so that "back" always shows another file.
    mutating func open(_ file: ChatOpenFile) {
        files = Array(files.prefix(index + 1))
        if files.last?.file.path == file.file.path { files.removeLast() }
        files.append(file)
        files = files.suffix(Self.limit)
        index = files.count - 1
    }

    mutating func step(_ step: Int) {
        if neighbour(step) != nil { index += step }
    }
}

/// Where the user was in each file.
@MainActor
final class ChatFilePlaces {
    struct Place: Equatable {
        /// The line at the top, starting at 1.
        var line: Int?
        var isSource = false
    }

    private var places: [ChatOpenFile.ID: Place] = [:]

    subscript(id: ChatOpenFile.ID) -> Place? {
        get { places[id] }
        set { places[id] = newValue }
    }

    func setLine(_ line: Int?, for id: ChatOpenFile.ID) {
        guard let line else { return }
        places[id, default: Place()].line = line
    }

    func keep(only files: [ChatOpenFile]) {
        let ids = Set(files.map(\.id))
        places = places.filter { ids.contains($0.key) }
    }
}
