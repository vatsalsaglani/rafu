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

    /// The path below `root`, or as it is when it is not there.
    func path(in root: URL?) -> String {
        guard path.hasPrefix("/"), let root else { return path }
        let base = root.standardizedFileURL.path(percentEncoded: false)
        let folder = base.hasSuffix("/") ? base : base + "/"
        let full = URL(filePath: path).standardizedFileURL.path(percentEncoded: false)
        return full.hasPrefix(folder) ? String(full.dropFirst(folder.count)) : full
    }
}

/// Opens a file that an agent names in a reply. The path is text of an agent,
/// so Rafu examines it at the click and not before.
nonisolated enum ChatFileOpening {
    enum Refusal: Error, Equatable {
        case noProject, outsideProject, link, notThere, notAFile

        static let missing = "This file or folder is not on this Mac."

        /// Never the path.
        var message: String {
            switch self {
            case .noProject: "Open a project folder first. Then Rafu can open its files."
            case .outsideProject: "Rafu opens only files in the project."
            case .link: "This path goes through a link, so Rafu does not open it."
            case .notThere: "This file is not in the project."
            case .notAFile: "This path is not a file."
            }
        }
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

    /// A click on a link to a file. A file of the project opens in the editor, at its
    /// line. Rafu only shows a folder, and a file from another place, in Finder: it
    /// never opens them, because the agent chose the path and it can be a program.
    @MainActor @discardableResult
    static func open(
        _ link: ChatFileLink, in session: WorkspaceSession, showsInFinder: Bool = false,
        reveal: @escaping @MainActor (URL) -> Void = {
            NSWorkspace.shared.activateFileViewerSelecting([$0])
        },
        refuse: @escaping @MainActor (String) -> Void
    ) -> Task<Void, Never> {
        Task {
            let root = session.rootURL
            let path = link.path(in: root)
            if path.hasPrefix("/") {
                guard await exists(path) else { return refuse(Refusal.missing) }
                return reveal(URL(filePath: path))
            }
            do {
                guard let root else { throw Refusal.noProject }
                let relative: String
                do {
                    relative = try await checked(path, root: root)
                } catch Refusal.notAFile {
                    return reveal(root.appending(path: path))
                }
                guard session.rootURL == root else { return }
                if showsInFinder {
                    reveal(root.appending(path: relative))
                } else if let location = link.location {
                    session.openFile(atRelativePath: relative, selecting: location)
                } else {
                    session.openFile(atRelativePath: relative)
                }
            } catch {
                refuse((error as? Refusal ?? .notThere).message)
            }
        }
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

    /// Opens a file in the editor.
    @discardableResult
    func openFile(_ path: String, in session: WorkspaceSession) -> Task<Void, Never> {
        Task {
            do {
                guard let root = session.rootURL else { throw ChatFileOpening.Refusal.noProject }
                let relative = try await ChatFileOpening.checked(path, root: root)
                guard session.rootURL == root else { return }
                notice = nil
                session.openFile(atRelativePath: relative)
            } catch let refusal as ChatFileOpening.Refusal {
                show(refusal.message)
            } catch {
                show(ChatFileOpening.Refusal.notThere.message)
            }
        }
    }

    /// Opens a link of the text when it names a file. False: it is another link.
    func openFileLink(_ url: URL, in session: WorkspaceSession, showsInFinder: Bool) -> Bool {
        guard let link = ChatFileLink(url) else { return false }
        notice = nil
        ChatFileOpening.open(link, in: session, showsInFinder: showsInFinder) { [weak self] in
            self?.show($0)
        }
        return true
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
