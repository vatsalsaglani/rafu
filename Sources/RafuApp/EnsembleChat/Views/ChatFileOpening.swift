import AppKit
import Darwin
import Foundation
import RafuCore

/// A link of a reply to a file on this Mac. Agents write such a link as a path with
/// no scheme (`docs/plan.md`, `/Users/me/project/a.swift:45`), which macOS cannot
/// open, or as a `file` address.
nonisolated struct ChatFileLink: Equatable, Sendable {
    /// Absolute, or relative to the project. Not examined.
    let path: String
    var location: SourceLocation?

    init(path: String, location: SourceLocation? = nil) {
        self.path = path
        self.location = location
    }

    /// The path in a row of a view: a name with any character that is no link, with a
    /// line, or a `file` address.
    init(row text: String, home: String = NSHomeDirectory()) {
        if text.lowercased().hasPrefix("file:"), let url = URL(string: text),
            let link = ChatFileLink(url, home: home)
        {
            self = link
            return
        }
        var path = text
        if let match = text.wholeMatch(
            of: /(.+?)(?::|#L)([0-9]{1,7})(?:[:C]([0-9]{1,5}))?(?:-L?[0-9]+)?/),
            let line = Int(match.output.2), line > 0
        {
            path = String(match.output.1)
            location = SourceLocation(
                line: line, column: max(1, match.output.3.flatMap { Int($0) } ?? 1))
        }
        self.path = path.hasPrefix("~/") ? home + path.dropFirst() : path
    }

    /// The link as it is in a file of `folder`.
    func below(_ folder: URL) -> ChatFileLink {
        path.hasPrefix("/")
            ? self
            : ChatFileLink(
                path: folder.appending(path: path).path(percentEncoded: false),
                location: location)
    }

    /// Nil: not a link to a file.
    init?(_ url: URL, home: String = NSHomeDirectory()) {
        let text = url.absoluteString
        var path: String
        if url.isFileURL {
            guard ["", "localhost"].contains(url.host() ?? "") else { return nil }
            path = url.path(percentEncoded: false)
        } else if url.scheme == nil {
            guard url.host() == nil else { return nil }
            path = url.path(percentEncoded: false)
        } else if text.wholeMatch(of: /[^\/:?#]+\.[A-Za-z0-9]+(:[0-9]+){1,2}(-[0-9]+)?/) != nil {
            // `README.md:45`: the name of the file reads as a scheme.
            path = text.removingPercentEncoding ?? text
        } else {
            return nil
        }
        var line: Substring?
        var column: Substring?
        if let match = path.wholeMatch(of: /(.+?):([0-9]{1,7})(?::([0-9]{1,5}))?(?:-[0-9]+)?/) {
            (line, column) = (match.output.2, match.output.3)
            path = String(match.output.1)
        } else if let match = url.fragment()?.prefixMatch(of: /L([0-9]{1,7})(?:C([0-9]{1,5}))?/) {
            (line, column) = (match.output.1, match.output.2)
        }
        if path.hasPrefix("~/") { path = home + path.dropFirst() }
        guard !path.isEmpty else { return nil }
        self.path = path
        if let line = line.flatMap({ Int($0) }), line > 0 {
            location = SourceLocation(line: line, column: max(1, column.flatMap { Int($0) } ?? 1))
        }
    }

    /// The absolute path, with no `.` and `..`. Nil for a relative path with no root.
    func absolutePath(in root: URL?) -> String? {
        if path.hasPrefix("/") { return Self.standard(URL(filePath: path)) }
        return (root?.appending(path: path)).map(Self.standard)
    }

    /// `standardizedFileURL` takes `/private` away from `/private/tmp` and
    /// `/private/var`, but only when the file is there.
    private static func standard(_ url: URL) -> String {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        let isLinkOfSystem = ["/private/tmp/", "/private/var/"].contains(where: path.hasPrefix)
        return isLinkOfSystem ? String(path.dropFirst("/private".count)) : path
    }

    func isBelow(_ folder: String) -> Bool {
        !path(in: URL(filePath: folder, directoryHint: .isDirectory)).hasPrefix("/")
    }

    /// The path below `root`, or as it is when it is not there.
    func path(in root: URL?) -> String {
        guard path.hasPrefix("/"), let root else { return path }
        let base = Self.standard(root)
        let folder = base.hasSuffix("/") ? base : base + "/"
        let full = Self.standard(URL(filePath: path))
        return full.hasPrefix(folder) ? String(full.dropFirst(folder.count)) : full
    }
}

/// Opens a file that an agent names in a reply. The path is text of an agent,
/// so Rafu examines it at the click and not before.
nonisolated enum ChatFileOpening {
    enum Refusal: Error, Equatable {
        case noProject, outsideProject, link, notThere, notAFile

        static let missing = "There is no file or folder at this path on this Mac."

        /// Never the path.
        var message: String {
            switch self {
            case .noProject: "Open a project folder first. Then Rafu can open its files."
            case .outsideProject:
                "This file is outside the open folders. Open its folder in Rafu first."
            case .link: "This path goes through a link, so Rafu does not open it."
            case .notThere:
                "Rafu did not find this file in the project or in its worktrees. Ask the agent for the full path."
            case .notAFile: "This path is not a file."
            }
        }
    }

    /// The user holds Command or Shift.
    @MainActor static var isFinderClick: Bool {
        !NSEvent.modifierFlags.isDisjoint(with: [.command, .shift])
    }

    /// The path of a real file below `root`: the path rule of board views, and
    /// no symbolic link in any part of it.
    @concurrent static func checked(_ path: String, root: URL) async throws -> String {
        guard let relative = CanvasAgentPaths.normalizedRelative(path, allowRoot: false) else {
            throw Refusal.outsideProject
        }
        let parts = relative.split(separator: "/")
        var place = root.path(percentEncoded: false)
        for (index, part) in parts.enumerated() {
            place += (place.hasSuffix("/") ? "" : "/") + part
            var info = stat()
            guard lstat(place, &info) == 0 else { throw Refusal.notThere }
            switch info.st_mode & S_IFMT {
            case S_IFLNK: throw Refusal.link
            case S_IFREG where index == parts.count - 1: return relative
            case S_IFDIR where index < parts.count - 1: continue
            default: throw Refusal.notAFile
            }
        }
        throw Refusal.notAFile
    }

    @concurrent static func exists(_ path: String) async -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    /// Follows no link.
    @concurrent private static func isFolder(_ path: String) async -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    /// A click in the chat: the side panel shows the file and says why when it cannot.
    /// Finder shows a folder, and each file of a click with Command or Shift.
    ///
    /// - Parameter folder: Where the agent worked: see `ChatEvent.folder`.
    @MainActor @discardableResult
    static func openInPanel(
        _ link: ChatFileLink, from folder: String? = nil, in session: WorkspaceSession,
        showsInFinder: Bool = false,
        reveal: @escaping @MainActor (URL) -> Void = {
            NSWorkspace.shared.activateFileViewerSelecting([$0])
        },
        refuse: @escaping @MainActor (String) -> Void,
        preview: @escaping @MainActor (_ file: ChatFoundFile, _ line: Int?) -> Void
    ) -> Task<Void, Never> {
        Task {
            guard
                let file = await ChatFileFinder.find(
                    link, folder: folder, projects: session.roots.map(\.path))
            else { return refuse(Refusal.noProject.message) }
            guard !showsInFinder, await !isFolder(file.path) else {
                await open(
                    link, from: folder, in: session, showsInFinder: true, reveal: reveal,
                    refuse: refuse
                ).value
                return
            }
            preview(file, link.location?.line)
        }
    }

    /// A click on a link to a file. A file of the project opens in the editor, at its
    /// line. Rafu only shows a folder, and a file from another place, in Finder: it
    /// never opens them, because the agent chose the path and it can be a program.
    @MainActor @discardableResult
    static func open(
        _ link: ChatFileLink, from folder: String? = nil, in session: WorkspaceSession,
        showsInFinder: Bool = false,
        reveal: @escaping @MainActor (URL) -> Void = {
            NSWorkspace.shared.activateFileViewerSelecting([$0])
        },
        refuse: @escaping @MainActor (String) -> Void
    ) -> Task<Void, Never> {
        Task {
            guard
                let file = await ChatFileFinder.find(
                    link, folder: folder, projects: session.roots.map(\.path))
            else { return refuse(Refusal.noProject.message) }
            guard file.isThere else {
                return refuse(link.path.hasPrefix("/") ? Refusal.missing : Refusal.notThere.message)
            }
            let url = URL(filePath: file.path)
            do {
                let isInProject = try await openInProject(
                    file.path, at: link.location, in: session, opens: !showsInFinder)
                if !isInProject || showsInFinder { reveal(url) }
            } catch Refusal.notAFile {
                reveal(url)
            } catch {
                refuse((error as? Refusal ?? .notThere).message)
            }
        }
    }

    /// - Parameter opens: False to examine the file only.
    /// - Returns: False when the path is in no open folder.
    @MainActor
    fileprivate static func openInProject(
        _ path: String, at location: SourceLocation?, in session: WorkspaceSession,
        opens: Bool = true
    ) async throws -> Bool {
        for root in session.roots {
            let url = URL(filePath: root.path, directoryHint: .isDirectory)
            let path = ChatFileLink(path: path).path(in: url)
            guard !path.hasPrefix("/") else { continue }
            let relative = try await checked(path, root: url)
            guard opens, session.roots.contains(root) else { return true }
            if root != session.roots.first {
                session.open(
                    WorkspaceFileNode(
                        url: url.appending(path: relative), relativePath: relative,
                        isDirectory: false))
            } else if let location {
                session.openFile(atRelativePath: relative, selecting: location)
            } else {
                session.openFile(atRelativePath: relative)
            }
            return true
        }
        return false
    }
}

/// What the views in the replies of one conversation can do, and the notice
/// when that does not work.
@MainActor
@Observable
final class ChatReplyActions {
    struct Notice: Equatable, Identifiable {
        let id = UUID()
        let message: String
    }

    var notice: Notice?

    func show(_ message: String) { notice = Notice(message: message) }

    /// Opens a file of the project in the editor, at a line.
    @discardableResult
    func edit(_ file: ChatSharedFile, line: Int?, in session: WorkspaceSession)
        -> Task<Void, Never>
    {
        Task {
            do {
                guard
                    try await ChatFileOpening.openInProject(
                        file.path, at: line.map { SourceLocation(line: $0) }, in: session)
                else { throw ChatFileOpening.Refusal.outsideProject }
                notice = nil
            } catch {
                show((error as? ChatFileOpening.Refusal ?? .notThere).message)
            }
        }
    }

    /// Shows a file beside the chat.
    ///
    /// - Parameter folder: Where the agent worked: see `ChatEvent.folder`.
    @discardableResult
    func previewFile(
        _ link: ChatFileLink, from folder: String? = nil, in session: WorkspaceSession,
        panel: ChatPanelSelection,
        sessionID: String = "", conversation: String? = nil,
        showsInFinder: Bool = ChatFileOpening.isFinderClick
    ) -> Task<Void, Never> {
        notice = nil
        return ChatFileOpening.openInPanel(
            link, from: folder, in: session, showsInFinder: showsInFinder,
            refuse: { [weak self] in self?.show($0) },
            preview: { [weak self] found, line in
                guard
                    let file = ChatOpenFile(
                        path: found.path, line: line, sessionID: sessionID,
                        conversation: conversation, worktree: found.worktree)
                else {
                    self?.show("Rafu cannot show a file with this name.")
                    return
                }
                panel.openFile(file)
            })
    }

    /// Writes an answer in the message field, or says why it does not.
    func answer(_ put: () throws(ChatAnswerDraftError) -> Void) {
        do {
            try put()
            notice = nil
        } catch {
            show(error.message)
        }
    }

    /// Opens a web address as a link in the text does. The chat does not show the
    /// notices of the board, so a refusal shows here.
    func openLink(_ open: () -> Void, on board: CanvasBoardState) {
        let old = board.notice?.id
        open()
        if let notice = board.notice, notice.id != old { show(notice.message) }
    }
}
