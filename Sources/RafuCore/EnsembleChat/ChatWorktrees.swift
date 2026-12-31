import Darwin
import Foundation

/// One checkout of a Git repository on this Mac.
public struct ChatWorktree: Hashable, Sendable {
    /// Absolute, and with no link in it.
    public let root: String
    /// The first checkout, which has the `.git` folder.
    public let isMain: Bool

    /// The name of the folder: `fix-login`.
    public var name: String { root.split(separator: "/").last.map(String.init) ?? "/" }

    public init(root: String, isMain: Bool = false) {
        self.root = root
        self.isMain = isMain
    }
}

/// The checkouts of the repository of a folder, from the small files that Git keeps.
/// It starts no process and follows only what two files say about each other, because
/// an agent can write in these files.
public enum ChatWorktrees {
    /// The most entries of `.git/worktrees` that it reads.
    static let entryLimit = 1_000
    private static let fileBytes = 4_096

    /// The checkout that `folder` is in comes first. Empty when `folder` is in no
    /// repository. Never the home folder or a folder above it.
    public static func all(from folder: String, home: String = NSHomeDirectory()) -> [ChatWorktree]
    {
        let home = realPath(home) ?? home
        guard let own = checkout(from: folder, home: home) else { return [] }
        var found = [own.worktree]
        func add(_ worktree: ChatWorktree) {
            guard !found.contains(where: { $0.root == worktree.root }),
                isPermitted(worktree.root, home: home)
            else { return }
            found.append(worktree)
        }
        let main = URL(filePath: own.repository).deletingLastPathComponent()
            .path(percentEncoded: false)
        if own.repository.hasSuffix("/.git") {
            add(ChatWorktree(root: ChatSharedFilePlaces.canonical(main), isMain: true))
        }
        let entries = own.repository + "/worktrees"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: entries)) ?? []
        for name in names.prefix(entryLimit) {
            let entry = "\(entries)/\(name)"
            // `gitdir` has the path of the `.git` file of the worktree.
            guard let link = text(entry + "/gitdir"), link.hasPrefix("/"),
                link.hasSuffix("/.git"), let root = realPath(String(link.dropLast(5))),
                pointsBack(root, to: entry)
            else { continue }
            add(ChatWorktree(root: root))
        }
        return found
    }

    /// The checkout that has this path in it. For one inside another, the inner one.
    public static func containing(_ path: String, in worktrees: [ChatWorktree]) -> ChatWorktree? {
        let path = ChatSharedFilePlaces.canonical(path)
        return worktrees.filter { ChatSharedFilePlaces.relative(path, below: $0.root) != nil }
            .max { $0.root.utf8.count < $1.root.utf8.count }
    }

    /// The first folder upward with a `.git`, and the `.git` folder of its repository.
    private static func checkout(from folder: String, home: String) -> (
        worktree: ChatWorktree, repository: String
    )? {
        guard var folder = realPath(folder) else { return nil }
        while isPermitted(folder, home: home) {
            let git = folder + "/.git"
            var info = stat()
            if lstat(git, &info) == 0 {
                if info.st_mode & S_IFMT == S_IFDIR {
                    return (ChatWorktree(root: folder, isMain: true), git)
                }
                // "gitdir: <repository>/worktrees/<name>". For a submodule it is a
                // folder that has no list of worktrees above it.
                guard let entry = entry(ofWorktree: folder) else { return nil }
                let entries = URL(filePath: entry).deletingLastPathComponent()
                guard entries.lastPathComponent == "worktrees", pointsBack(folder, to: entry) else {
                    return nil
                }
                return (
                    ChatWorktree(root: folder),
                    ChatSharedFilePlaces.canonical(
                        entries.deletingLastPathComponent().path(percentEncoded: false))
                )
            }
            folder = ChatSharedFilePlaces.canonical(
                URL(filePath: folder).deletingLastPathComponent().path(percentEncoded: false))
        }
        return nil
    }

    private static func isPermitted(_ root: String, home: String) -> Bool {
        root != "/" && root != home && ChatSharedFilePlaces.relative(home, below: root) == nil
            && ChatSharedFilePlaces.isPlain(root)
    }

    /// The `.git` file of the worktree names this entry of the repository.
    private static func pointsBack(_ root: String, to entry: String) -> Bool {
        guard let named = self.entry(ofWorktree: root), let entry = realPath(entry) else {
            return false
        }
        return named == entry
    }

    private static func entry(ofWorktree root: String) -> String? {
        guard let line = text(root + "/.git"), line.hasPrefix("gitdir: ") else { return nil }
        let path = String(line.dropFirst("gitdir: ".count))
        // Git can write it relative to the worktree.
        return realPath(path.hasPrefix("/") ? path : root + "/" + path)
    }

    /// One line of a small plain file.
    private static func text(_ path: String) -> String? {
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
            info.st_size <= fileBytes
        else { return nil }
        var data = Data(count: fileBytes)
        let count = data.withUnsafeMutableBytes { read(descriptor, $0.baseAddress!, fileBytes) }
        guard count > 0, let text = String(data: data.prefix(count), encoding: .utf8) else {
            return nil
        }
        let line = text.trimmingCharacters(in: .newlines)
        return line.contains(where: \.isNewline) ? nil : line
    }

    private static func realPath(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(validatingCString: real)
    }
}
