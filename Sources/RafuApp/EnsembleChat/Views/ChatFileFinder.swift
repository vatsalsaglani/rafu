import Darwin
import Foundation
import RafuCore

/// A file that a click asked for.
nonisolated struct ChatFoundFile: Equatable, Sendable {
    /// Absolute, with no `.` and `..`.
    let path: String
    /// The checkout that has it. Nil when it is in no other one than the open folder.
    var worktree: ChatWorktree?
    var isThere = true
}

/// Finds the file that a path of an agent means. It looks only after a click: a look
/// into a folder can make macOS ask the user. What it finds is no permission: the
/// place rules decide that, immediately before a read.
nonisolated enum ChatFileFinder {
    /// The order for a relative path:
    /// 1. the folder where the agent worked when it wrote the path, and the checkout
    ///    that this folder is in, because Git names files from there;
    /// 2. the open folders, and their checkout;
    /// 3. the other checkouts of the repository. With several, the file that changed
    ///    last.
    ///
    /// - Parameters:
    ///   - folder: From the session file of the agent.
    ///   - projects: The open folders.
    /// - Returns: The place in the first folder when there is no such file. Nil for a
    ///   relative path with no folder.
    @concurrent static func find(_ link: ChatFileLink, folder: String?, projects: [String])
        async -> ChatFoundFile?
    {
        guard !link.path.hasPrefix("/") else {
            return link.absolutePath(in: nil).map { found($0, projects: projects) }
        }
        let folder = folder.flatMap { $0.hasPrefix("/") ? $0 : nil }
        for start in [folder].compactMap(\.self) + projects {
            if let path = at(start, link), exists(path) { return found(path, projects: projects) }
        }
        // A path that leaves its folder means nothing in another checkout.
        if let relative = CanvasAgentPaths.normalizedRelative(link.path, allowRoot: false) {
            let own = folder.map { ChatWorktrees.all(from: $0) } ?? []
            let others = projects.flatMap { ChatWorktrees.all(from: $0) }
            for list in [own, others] {
                // `all` gives the checkout of the folder first.
                if let first = list.first, change(of: relative, in: first.root) != nil {
                    return found("\(first.root)/\(relative)", projects: projects)
                }
            }
            let newest = Set(own + others).compactMap { worktree in
                change(of: relative, in: worktree.root).map { (worktree, $0) }
            }.max { ($0.1, $1.0.root) < ($1.1, $0.0.root) }
            if let newest { return found("\(newest.0.root)/\(relative)", projects: projects) }
        }
        return (projects.first ?? folder).flatMap { at($0, link) }.map {
            ChatFoundFile(path: $0, isThere: false)
        }
    }

    private static func at(_ folder: String, _ link: ChatFileLink) -> String? {
        link.absolutePath(in: URL(filePath: folder, directoryHint: .isDirectory))
    }

    private static func found(_ path: String, projects: [String]) -> ChatFoundFile {
        ChatFoundFile(
            path: ChatFileLink(path: path).absolutePath(in: nil) ?? path,
            worktree: worktree(of: path, projects: projects), isThere: exists(path))
    }

    /// Only a checkout of the repository of an open folder.
    private static func worktree(of path: String, projects: [String]) -> ChatWorktree? {
        // Git keeps paths with no link in them, and a project can be behind one.
        let parts = path.split(separator: "/")
        let place = real("/" + parts.dropLast().joined(separator: "/")) + "/" + (parts.last ?? "")
        for project in projects {
            let isInside = ChatFileLink(path: path).isBelow(project)
            guard
                let worktree = ChatWorktrees.containing(
                    place, in: ChatWorktrees.all(from: project))
            else { continue }
            // The checkout that the user has open needs no name.
            let isOpen =
                isInside
                && (worktree.root == real(project)
                    || real(project).hasPrefix(worktree.root + "/"))
            return isOpen ? nil : worktree
        }
        return nil
    }

    private static func real(_ path: String) -> String {
        guard let real = realpath(path, nil) else { return path }
        defer { free(real) }
        return String(cString: real)
    }

    private static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    /// When a plain file changed, with no link in any part of its path.
    private static func change(of relative: String, in root: String) -> Double? {
        let folder = open(root, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard folder >= 0 else { return nil }
        defer { close(folder) }
        var info = stat()
        guard fstatat(folder, relative, &info, AT_SYMLINK_NOFOLLOW_ANY) == 0,
            info.st_mode & S_IFMT == S_IFREG
        else { return nil }
        return Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9
    }
}
