import Foundation
import Observation
import RafuCore

/// The files that the user wanted to see with "Show", for one conversation. In
/// memory only.
@Observable
@MainActor
final class ChatSharedGrants {
    private var paths: [String: Set<String>] = [:]

    func contains(_ path: String, in session: String) -> Bool {
        paths[session]?.contains(path) ?? false
    }

    func add(_ path: String, in session: String) {
        paths[session, default: []].insert(path)
    }
}

/// The folders whose pictures the chat always shows. The user adds one with a
/// click on a picture, and Settings ▸ Ensemble shows and removes them.
///
/// No tool, agent or voice call can add a folder: `ChatSharedPolicyTests` examines
/// that only the two views with the button call `allowByClick(_:)`.
@Observable
@MainActor
final class ChatSharedFolderList {
    static let shared = ChatSharedFolderList()
    nonisolated static let defaultsKey = "ensembleChat.sharedFolders"

    private(set) var folders: [String]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let home: String

    init(defaults: UserDefaults = .standard, home: String = NSHomeDirectory()) {
        self.defaults = defaults
        self.home = home
        folders = (defaults.stringArray(forKey: Self.defaultsKey) ?? [])
            .reduce(into: []) { folders, folder in
                folders = ChatSharedFolders.adding(folder, to: folders, home: home) ?? folders
            }
    }

    /// Only for a click of the user.
    ///
    /// - Returns: Why the folder is not in the list. Nil when it is.
    @discardableResult
    func allowByClick(_ folder: String) -> String? {
        guard let new = ChatSharedFolders.adding(folder, to: folders, home: home) else {
            return folders.count >= ChatSharedFolders.limit
                ? "Rafu keeps \(ChatSharedFolders.limit) folders. Remove one in Settings ▸ Ensemble first."
                : "Rafu cannot always show pictures from this folder."
        }
        store(new)
        return nil
    }

    func remove(_ folder: String) { store(folders.filter { $0 != folder }) }

    private func store(_ new: [String]) {
        guard new != folders else { return }
        folders = new
        defaults.set(new, forKey: Self.defaultsKey)
    }
}

/// Words for a folder: "~/Pictures/trip".
nonisolated enum ChatSharedFolderText {
    static func short(_ path: String, home: String = NSHomeDirectory()) -> String {
        path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    static func name(_ folder: String) -> String {
        String(folder.split(separator: "/").last ?? "/")
    }

    static func always(_ folder: String) -> String {
        "Always Show from “\(name(folder))”"
    }
}

extension WorkspaceSession {
    /// The places of shared files for this window. No file access.
    ///
    /// - Parameter conversation: See `ChatSharedSource.conversation`.
    /// - Parameter worktree: The checkout that the file was found in.
    func sharedFilePlaces(
        allowed: [String], conversation: String? = nil, worktree: ChatWorktree? = nil
    ) -> ChatSharedFilePlaces {
        var isRemote = false
        if case .ssh = descriptor?.location { isRemote = true }
        return ChatSharedFilePlaces(
            projects: roots.map(\.path), worktrees: worktree.map { [$0.root] } ?? [],
            attachments: ChatAttachmentFiles.shared.root.path(percentEncoded: false),
            temporaries: [NSTemporaryDirectory()], allowed: allowed, home: NSHomeDirectory(),
            conversation: conversation, isRemote: isRemote)
    }
}
