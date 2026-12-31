import Foundation

/// Where a file is that an agent names, and what Chat may do with it there. It
/// comes from the text of the path alone: a look at a file in Documents can make
/// macOS ask the user for permission.
public enum ChatSharedFilePlace: Hashable, Sendable {
    case project
    /// Another checkout of the repository of the project, outside the open folders.
    case worktree
    /// Rafu's folder for pasted pictures.
    case attachments
    /// Only for a file of the user. The reader of the file examines that.
    case temporary
    /// The folder that a program keeps for the conversation of the reply. Only for
    /// pictures.
    case conversation
    /// In a folder whose pictures the user allowed. Only for pictures, sounds and videos.
    case allowed
    case home
    /// An external or a network disk.
    case disk
    /// A hidden folder outside the project.
    case hidden
    /// `~/Library`, except Rafu's folder.
    case library
    case other
    /// The project is on a remote computer.
    case remote

    public enum Rule: Hashable, Sendable {
        case atOnce, afterClick, nameOnly
    }

    public var rule: Rule {
        switch self {
        case .project, .worktree, .attachments, .temporary, .conversation, .allowed: .atOnce
        case .home, .disk: .afterClick
        case .hidden, .library, .other, .remote: .nameOnly
        }
    }
}

/// The folders that decide a `ChatSharedFilePlace`. No file access.
public struct ChatSharedFilePlaces: Hashable, Sendable {
    public struct Location: Hashable, Sendable {
        public let place: ChatSharedFilePlace
        /// A folder that Rafu or the user chose. No part below it may be a link.
        public let root: String
        public let relativePath: String
    }

    private let projects: [String]
    private let worktrees: [String]
    private let attachments: String?
    private let temporaries: [String]
    private let allowed: [String]
    private let conversation: String?
    public let home: String
    private let isRemote: Bool

    /// - Parameter worktrees: Checkouts that `ChatWorktrees` found for the project. One in
    ///   a hidden folder outside the project or in the Library folder does not count:
    ///   the rules for these places stay.
    /// - Parameter conversation: The session ID of the conversation that names the
    ///   files, when its program is Antigravity: it saves its pictures in
    ///   `~/.gemini/antigravity-cli/brain/<session ID>/` (seen on 2026-12-30).
    public init(
        projects: [String], worktrees: [String] = [], attachments: String?,
        temporaries: [String], allowed: [String] = [],
        home: String, conversation: String? = nil, isRemote: Bool = false
    ) {
        let home = Self.canonical(home)
        self.home = home
        // A project that has the home folder in it would open ~/.ssh too.
        self.projects = projects.map(Self.canonical).filter {
            Self.relative(home, below: $0) == nil && $0 != home
        }
        self.worktrees = worktrees.map(Self.canonical).filter { root in
            guard let below = Self.relative(root, below: home) else {
                return root != home && Self.relative(home, below: root) == nil
                    && !Self.parts(root).contains { $0.hasPrefix(".") }
            }
            let parts = Self.parts(below)
            return !parts.contains { $0.hasPrefix(".") } && parts.first?.lowercased() != "library"
        }
        self.attachments = attachments.map(Self.canonical)
        self.temporaries = (["/private/tmp"] + temporaries).map(Self.canonical)
        self.allowed = allowed.map(Self.canonical).filter {
            ChatSharedFolders.canAllow($0, home: home)
        }
        // Any other ID could name a folder above this one.
        self.conversation = conversation.flatMap { id in
            id.wholeMatch(of: /[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}/) == nil
                ? nil : home + "/.gemini/antigravity-cli/brain/" + id
        }
        self.isRemote = isRemote
    }

    public func place(of path: String) -> ChatSharedFilePlace { location(of: path).place }

    public func location(of path: String) -> Location {
        let path = Self.canonical(path)
        func at(_ place: ChatSharedFilePlace, _ root: String) -> Location? {
            Self.relative(path, below: root).map {
                Location(place: place, root: root, relativePath: $0)
            }
        }
        let nowhere = Location(place: .other, root: "/", relativePath: String(path.dropFirst()))
        if isRemote { return Location(place: .remote, root: "/", relativePath: "") }
        guard Self.isPlain(path) else { return nowhere }
        if let found = projects.lazy.compactMap({ at(.project, $0) }).first { return found }
        if let found = attachments.flatMap({ at(.attachments, $0) }) { return found }
        if let found = temporaries.lazy.compactMap({ at(.temporary, $0) }).first { return found }
        if let found = worktrees.lazy.compactMap({ at(.worktree, $0) }).first { return found }

        if ChatAttachmentRef.kind(ofPath: path) == .image,
            let found = conversation.flatMap({ at(.conversation, $0) })
        {
            return found
        }

        // The user allowed the pictures, the sounds and the videos of the folder, and no
        // other files.
        let isAllowed =
            (ChatAttachmentRef.kind(ofPath: path) == .image || ChatMediaKind(path: path) != nil)
            && allowed.contains { Self.relative(path, below: $0) != nil }
        if let found = at(isAllowed ? .allowed : .home, home) {
            let parts = Self.parts(found.relativePath)
            if parts.contains(where: { $0.hasPrefix(".") }) {
                return Location(place: .hidden, root: home, relativePath: found.relativePath)
            }
            // The disk can take capital and small letters as the same.
            if parts.first?.lowercased() == "library" {
                return Location(place: .library, root: home, relativePath: found.relativePath)
            }
            return found
        }
        if let disk = Self.disk(of: path), let found = at(isAllowed ? .allowed : .disk, disk) {
            let isHidden = Self.parts(found.relativePath).contains { $0.hasPrefix(".") }
            return isHidden
                ? Location(place: .hidden, root: disk, relativePath: found.relativePath) : found
        }
        return nowhere
    }

    /// "/Volumes/Work" for a path on that disk.
    static func disk(of path: String) -> String? {
        let parts = parts(path)
        guard parts.count > 2, parts[0] == "Volumes", !parts[1].hasPrefix(".") else { return nil }
        return "/Volumes/\(parts[1])"
    }

    /// `/tmp` and `/var` are links of macOS. No `/` at the end.
    static func canonical(_ path: String) -> String {
        var path = path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        let first = parts(path).first
        return path.hasPrefix("/") && (first == "tmp" || first == "var") ? "/private" + path : path
    }

    static func relative(_ path: String, below root: String) -> String? {
        let path = parts(path)
        let root = parts(root)
        guard path.count > root.count, path.starts(with: root) else { return nil }
        return path[root.count...].joined(separator: "/")
    }

    /// Splits at each byte of `/`. As a `Character`, a `/` with a combining mark
    /// behind it is not a `/`, and a folder name would hide in another part.
    static func parts(_ path: String) -> [String] {
        path.utf8.split(separator: UInt8(ascii: "/")).map { String($0) ?? "" }
    }

    /// Absolute, and with no part that changes the meaning of the others.
    static func isPlain(_ path: String) -> Bool {
        guard ChatAttachmentRef.problem(inPath: path) == nil, path != "/" else { return false }
        return !path.utf8.reversed().starts(with: "/".utf8) && !path.contains("//")
            && parts(path).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }
}

/// The folders whose pictures the user always wants to see.
public enum ChatSharedFolders {
    public static let limit = 20
    private static let wholeFolders: Set<String> = [
        "library", "desktop", "documents", "downloads",
    ]

    /// Never the home folder or a folder above it, `~/Library`, a hidden folder, a
    /// disk as a whole, or Desktop, Documents and Downloads as a whole.
    public static func canAllow(_ folder: String, home: String) -> Bool {
        guard let parts = parts(of: folder, home: home) else { return false }
        guard !parts.contains(where: { $0.hasPrefix(".") }), let first = parts.first else {
            return false
        }
        let isInHome =
            ChatSharedFilePlaces.relative(
                ChatSharedFilePlaces.canonical(folder),
                below: ChatSharedFilePlaces.canonical(home)) != nil
        guard isInHome else { return true }
        let name = first.lowercased()
        return name != "library" && !(parts.count == 1 && wholeFolders.contains(name))
    }

    /// The folder of the file, and then the folder above it when that is not a
    /// folder directly in the home folder or on a disk: such a folder has too much
    /// that has nothing to do with the picture.
    public static func choices(forFile path: String, home: String) -> [String] {
        let path = ChatSharedFilePlaces.canonical(path)
        let folder = parent(path)
        guard canAllow(folder, home: home) else { return [] }
        let above = parent(folder)
        guard canAllow(above, home: home), (parts(of: above, home: home)?.count ?? 0) > 1 else {
            return [folder]
        }
        return [folder, above]
    }

    /// The list with `folder`. The folders in it that `folder` has already go away.
    /// Nil when the folder cannot be allowed or the list is full.
    public static func adding(_ folder: String, to folders: [String], home: String) -> [String]? {
        let folder = ChatSharedFilePlaces.canonical(folder)
        guard canAllow(folder, home: home) else { return nil }
        guard
            !folders.contains(where: {
                $0 == folder || ChatSharedFilePlaces.relative(folder, below: $0) != nil
            })
        else { return folders }
        let kept = folders.filter { ChatSharedFilePlaces.relative($0, below: folder) == nil }
        return kept.count < limit ? kept + [folder] : nil
    }

    /// The parts below the home folder or below a disk.
    private static func parts(of folder: String, home: String) -> [String]? {
        let folder = ChatSharedFilePlaces.canonical(folder)
        guard ChatSharedFilePlaces.isPlain(folder) else { return nil }
        let root =
            ChatSharedFilePlaces.relative(folder, below: ChatSharedFilePlaces.canonical(home))
            ?? ChatSharedFilePlaces.disk(of: folder).flatMap {
                ChatSharedFilePlaces.relative(folder, below: $0)
            }
        return root.map(ChatSharedFilePlaces.parts)
    }

    private static func parent(_ path: String) -> String {
        "/" + ChatSharedFilePlaces.parts(path).dropLast().joined(separator: "/")
    }
}
