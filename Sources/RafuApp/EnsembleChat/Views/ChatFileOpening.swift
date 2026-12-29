import Darwin
import Foundation
import RafuCore

/// Opens a file that an agent names in a reply. The path is text of an agent,
/// so Rafu examines it at the click and not before.
nonisolated enum ChatFileOpening {
    enum Refusal: Error, Equatable {
        case noProject, outsideProject, link, notThere, notAFile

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
