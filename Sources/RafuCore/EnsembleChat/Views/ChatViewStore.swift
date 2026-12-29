import Darwin
import Foundation

/// The limits of all saved views. A test gives smaller ones.
public struct ChatViewStorePolicy: Equatable, Sendable {
    public var viewsPerCard = 40
    public var changesPerView = 200
    public var totalBytes: Int64 = 64 * 1_024 * 1_024
    public var fileCount = 2_000
    /// After the last change.
    public var maximumAge: TimeInterval = 90 * 24 * 3_600

    public init() {}
}

/// Keeps one private copy of each rich view at
/// `<root>/<board id>/<card id>/<name>.json`. Each folder has mode 0700 and each
/// file 0600. A file appears whole.
///
/// A copy on disk is untrusted: the store follows no link, reads only a private
/// file of this user with a limited size, and checks each value. It touches only
/// files and folders with its own form of name.
///
/// Which view is open lives in memory only. A terminal has one open view at most.
///
/// No method suspends, so each call sees and leaves a complete state.
public actor ChatViewStore {
    public static let folderName = "ChatViews"

    public nonisolated let root: URL
    public nonisolated let policy: ChatViewStorePolicy
    private let now: @Sendable () -> Date
    private let makeName: @Sendable () -> ChatViewName
    /// The user that must own each folder and file.
    private let owner: uid_t
    private var openViews: [ChatViewPlace: ChatViewName] = [:]

    /// JSON text in a JSON string: two times its size at most for text with no
    /// raw control character, and room for the other values.
    static let maximumFileBytes = 2 * ChatViewLimits.specBytes + 8 * 1_024
    /// An unfinished file of a run that ended.
    private static let unfinishedAge: TimeInterval = 3_600
    static let unfinishedPrefix = ".view-"
    private static let suffix = ".json"

    public init(
        root: URL, policy: ChatViewStorePolicy = ChatViewStorePolicy(),
        now: @escaping @Sendable () -> Date = { Date() },
        makeName: @escaping @Sendable () -> ChatViewName = {
            var generator = SystemRandomNumberGenerator()
            return ChatViewName.random(using: &generator)
        }
    ) {
        self.init(root: root, policy: policy, now: now, makeName: makeName, owner: geteuid())
    }

    init(
        root: URL, policy: ChatViewStorePolicy, now: @escaping @Sendable () -> Date,
        makeName: @escaping @Sendable () -> ChatViewName, owner: uid_t
    ) {
        self.root = root
        self.policy = policy
        self.now = now
        self.makeName = makeName
        self.owner = owner
    }

    // MARK: Views

    /// Saves a new view and opens it. The view that was open at this place closes.
    ///
    /// - Parameters:
    ///   - session: The session id that the chat shows for the terminal, or nil
    ///     when it is not known yet.
    ///   - spec: Canonical JSON text that the app validated.
    public func create(
        at place: ChatViewPlace, session: String?, title: String, catalogVersion: String,
        spec: String
    ) throws(ChatViewStoreError) -> ChatViewEnvelope {
        guard ChatViewEnvelope.titleProblem(title) == nil else { throw .badTitle }
        guard CanvasAgentViewSpec.isValid(spec, limits: .reply) else { throw .badSpec }
        guard let folder = try openCard(place, isCreating: true) else { throw .cannotWrite }
        defer { Darwin.close(folder) }
        let date = now()
        for _ in 0..<4 {
            var view = ChatViewEnvelope(
                name: makeName(), board: place.board, card: place.card,
                session: session, title: ChatViewParser.trimmed(title),
                catalogVersion: catalogVersion, revision: 1, createdAt: date, changedAt: date,
                spec: spec)
            guard view.isValid(maximumChanges: policy.changesPerView) else { throw .cannotWrite }
            guard try save(view, in: folder, isNew: true) else { continue }
            openViews[place] = view.name
            view.isOpen = true
            makeRoom(keeping: view)
            return view
        }
        throw .cannotWrite
    }

    /// Changes the open view of this place.
    ///
    /// - Parameter session: As in `create`. When the copy has a session, this must
    ///   be the same one.
    public func update(
        at place: ChatViewPlace, name: ChatViewName, session: String?, catalogVersion: String,
        spec: String
    ) throws(ChatViewStoreError) -> ChatViewEnvelope {
        guard let folder = findCard(place) else { throw .notFound }
        defer { Darwin.close(folder) }
        guard var view = load(name, at: place, in: folder),
            view.session == nil || view.session == session
        else { throw .notFound }
        guard view.isOpen else { throw .closed }
        guard view.revision <= policy.changesPerView else {
            throw .tooManyChanges(limit: policy.changesPerView)
        }
        guard CanvasAgentViewSpec.isValid(spec, limits: .reply) else { throw .badSpec }
        view.spec = spec
        view.catalogVersion = catalogVersion
        view.revision += 1
        view.changedAt = now()
        guard view.isValid(maximumChanges: policy.changesPerView),
            try save(view, in: folder, isNew: false)
        else { throw .cannotWrite }
        makeRoom(keeping: view)
        return view
    }

    /// The view that a reply of this place and conversation names. A copy with no
    /// session takes `session`, and no other conversation gets it after that.
    public func read(at place: ChatViewPlace, name: ChatViewName, session: String)
        throws(ChatViewStoreError) -> ChatViewEnvelope
    {
        guard ChatViewEnvelope.isPlainWord(session), let folder = findCard(place) else {
            throw .notFound
        }
        defer { Darwin.close(folder) }
        guard var view = load(name, at: place, in: folder) else { throw .notFound }
        if view.session == nil {
            view.session = session
            // A copy that cannot keep its session is not given.
            guard (try? save(view, in: folder, isNew: false)) == true else { throw .notFound }
        }
        guard view.session == session else { throw .notFound }
        return view
    }

    /// The spec to apply patches to. The rules are the ones of `update`.
    public func openSpec(at place: ChatViewPlace, name: ChatViewName, session: String?)
        throws(ChatViewStoreError) -> String
    {
        guard let folder = findCard(place) else { throw .notFound }
        defer { Darwin.close(folder) }
        guard let view = load(name, at: place, in: folder),
            view.session == nil || view.session == session
        else { throw .notFound }
        guard view.isOpen else { throw .closed }
        return view.spec
    }

    /// The view that the agent of this place can change now.
    public func openView(at place: ChatViewPlace) -> ChatViewName? { openViews[place] }

    /// After this, the agent cannot change the view. It cannot open again.
    public func close(at place: ChatViewPlace, name: ChatViewName) {
        if openViews[place] == name { openViews[place] = nil }
    }

    /// For a message of the user, a new conversation, and an agent that stopped.
    public func closeAll(at place: ChatViewPlace) { openViews[place] = nil }

    /// The number of all saved views, from the names of the files only.
    public func count() -> Int {
        guard let root = (try? openRoot(isCreating: false)) ?? nil else { return 0 }
        defer { Darwin.close(root) }
        return storedViews(in: root, now: now()).count
    }

    // MARK: Deletion

    /// Removes old views and views over the limits. It never makes a folder.
    public func sweep() { makeRoom(keeping: nil) }

    public func remove(at place: ChatViewPlace, name: ChatViewName)
        throws(ChatViewStoreError)
    {
        close(at: place, name: name)
        guard let folder = try openCard(place, isCreating: false) else { return }
        defer { Darwin.close(folder) }
        guard Self.unlink(name.rawValue + Self.suffix, in: folder) else { throw .cannotRemove }
    }

    /// Removes all views of one Ensemble.
    public func remove(board: UUID) throws(ChatViewStoreError) {
        openViews = openViews.filter { $0.key.board != board }
        guard let root = try openRoot(isCreating: false) else { return }
        defer { Darwin.close(root) }
        guard try removeBoard(board, in: root) else { throw .cannotRemove }
    }

    /// Removes all views of all Ensembles.
    public func removeAll() throws(ChatViewStoreError) {
        openViews = [:]
        guard let root = try openRoot(isCreating: false) else { return }
        defer { Darwin.close(root) }
        var isRemoved = true
        for board in Self.identifiers(in: root) {
            // An unsafe folder must not keep the others.
            if (try? removeBoard(board, in: root)) != true { isRemoved = false }
        }
        guard isRemoved else { throw .cannotRemove }
    }

    /// False when a file of the store stays.
    private func removeBoard(_ board: UUID, in root: Int32) throws(ChatViewStoreError) -> Bool {
        guard let folder = try openFolder(board.uuidString, in: root, isCreating: false) else {
            return true
        }
        defer {
            Darwin.close(folder)
            unlinkat(root, board.uuidString, AT_REMOVEDIR)
        }
        var isRemoved = true
        for card in Self.identifiers(in: folder) {
            guard
                let files = (try? openFolder(card.uuidString, in: folder, isCreating: false))
                    ?? nil
            else {
                isRemoved = false
                continue
            }
            for name in Self.entries(in: files)
            where Self.viewName(ofFile: name) != nil || name.hasPrefix(Self.unfinishedPrefix) {
                if !Self.unlink(name, in: files) { isRemoved = false }
            }
            Darwin.close(files)
            unlinkat(folder, card.uuidString, AT_REMOVEDIR)
        }
        return isRemoved
    }

    // MARK: Limits

    private struct Stored {
        let place: ChatViewPlace
        let name: ChatViewName
        let byteCount: Int64
        let date: Date
        let isOpen: Bool
    }

    /// Removes views in this order: too old, over the limit of one terminal, over
    /// the limits of all. The oldest closed view goes first, and `newest` stays.
    private func makeRoom(keeping newest: ChatViewEnvelope?) {
        guard let root = (try? openRoot(isCreating: false)) ?? nil else { return }
        defer { Darwin.close(root) }
        let now = now()
        let all = storedViews(in: root, now: now)
        var bytes = all.reduce(Int64(0)) { $0 + $1.byteCount }
        var count = all.count
        var countOfCard: [ChatViewPlace: Int] = [:]
        for view in all { countOfCard[view.place, default: 0] += 1 }

        let removable = all.filter { $0.name != newest?.name || $0.place != newest?.place }
            .sorted {
                if $0.isOpen != $1.isOpen { return !$0.isOpen }
                return ($0.date, $0.name.rawValue) < ($1.date, $1.name.rawValue)
            }
        for view in removable {
            let isOld = !view.isOpen && now.timeIntervalSince(view.date) > policy.maximumAge
            guard
                isOld || countOfCard[view.place, default: 0] > policy.viewsPerCard
                    || count > policy.fileCount || bytes > policy.totalBytes
            else { continue }
            guard (try? remove(at: view.place, name: view.name)) != nil else { continue }
            count -= 1
            bytes -= view.byteCount
            countOfCard[view.place, default: 0] -= 1
        }
        // A folder with a file in it stays: `unlinkat` refuses it.
        for board in Self.identifiers(in: root) {
            guard
                let folder = (try? openFolder(board.uuidString, in: root, isCreating: false))
                    ?? nil
            else { continue }
            for card in Self.identifiers(in: folder) {
                unlinkat(folder, card.uuidString, AT_REMOVEDIR)
            }
            Darwin.close(folder)
            unlinkat(root, board.uuidString, AT_REMOVEDIR)
        }
    }

    /// All views, from the names, sizes and dates only. It also removes the old
    /// unfinished files.
    private func storedViews(in root: Int32, now: Date) -> [Stored] {
        var all: [Stored] = []
        for board in Self.identifiers(in: root) {
            guard
                let boardFolder = (try? openFolder(board.uuidString, in: root, isCreating: false))
                    ?? nil
            else { continue }
            defer { Darwin.close(boardFolder) }
            for card in Self.identifiers(in: boardFolder) {
                guard
                    let folder =
                        (try? openFolder(
                            card.uuidString, in: boardFolder, isCreating: false)) ?? nil
                else { continue }
                defer { Darwin.close(folder) }
                let place = ChatViewPlace(board: board, card: card)
                for entry in Self.entries(in: folder) {
                    let name = Self.viewName(ofFile: entry)
                    guard name != nil || entry.hasPrefix(Self.unfinishedPrefix) else { continue }
                    var info = stat()
                    guard fstatat(folder, entry, &info, AT_SYMLINK_NOFOLLOW) == 0 else { continue }
                    let date = Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec))
                    if let name {
                        all.append(
                            Stored(
                                place: place, name: name, byteCount: info.st_size, date: date,
                                isOpen: openViews[place] == name))
                    } else if now.timeIntervalSince(date) > Self.unfinishedAge {
                        unlinkat(folder, entry, 0)
                    }
                }
            }
        }
        return all
    }

    // MARK: Folders

    private func openRoot(isCreating: Bool) throws(ChatViewStoreError) -> Int32? {
        // Without a slash at the end: with one, a link would be followed.
        var path = root.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        if isCreating {
            do {
                try FileManager.default.createDirectory(
                    at: root.deletingLastPathComponent(), withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
            } catch { throw .cannotWrite }
        }
        return try openFolder(path, in: AT_FDCWD, isCreating: isCreating)
    }

    private func openCard(_ place: ChatViewPlace, isCreating: Bool)
        throws(ChatViewStoreError) -> Int32?
    {
        guard let root = try openRoot(isCreating: isCreating) else { return nil }
        defer { Darwin.close(root) }
        guard
            let board = try openFolder(place.board.uuidString, in: root, isCreating: isCreating)
        else { return nil }
        defer { Darwin.close(board) }
        return try openFolder(place.card.uuidString, in: board, isCreating: isCreating)
    }

    /// The folder for a search. Each failure is the same: there is no view.
    private func findCard(_ place: ChatViewPlace) -> Int32? {
        (try? openCard(place, isCreating: false)) ?? nil
    }

    /// A descriptor of the folder, so that a later change of its path cannot send
    /// a read or a write to another place. Nil when it does not exist.
    private func openFolder(_ name: String, in parent: Int32, isCreating: Bool)
        throws(ChatViewStoreError) -> Int32?
    {
        if isCreating, mkdirat(parent, name, 0o700) != 0, errno != EEXIST { throw .cannotWrite }
        let folder = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else {
            if errno == ENOENT, !isCreating { return nil }
            throw .unsafeFolder
        }
        var info = stat()
        guard fstat(folder, &info) == 0, info.st_uid == owner,
            info.st_mode & 0o7777 == 0o700 || fchmod(folder, 0o700) == 0
        else {
            Darwin.close(folder)
            throw .unsafeFolder
        }
        return folder
    }

    private static func entries(in folder: Int32) -> [String] {
        // A second descriptor, because `closedir` closes the one it gets.
        let copy = openat(folder, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard copy >= 0 else { return [] }
        guard let directory = fdopendir(copy) else {
            Darwin.close(copy)
            return []
        }
        defer { closedir(directory) }
        var names: [String] = []
        while let entry = readdir(directory) {
            names.append(
                withUnsafeBytes(of: entry.pointee.d_name) {
                    String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
                })
        }
        return names
    }

    /// The board or card folders, by the exact form that the store writes.
    private static func identifiers(in folder: Int32) -> [UUID] {
        entries(in: folder).compactMap { name in
            UUID(uuidString: name).flatMap { $0.uuidString == name ? $0 : nil }
        }
    }

    // MARK: Files

    private static func viewName(ofFile name: String) -> ChatViewName? {
        name.hasSuffix(suffix) ? ChatViewName(rawValue: String(name.dropLast(suffix.count))) : nil
    }

    private static func unlink(_ name: String, in folder: Int32) -> Bool {
        unlinkat(folder, name, 0) == 0 || errno == ENOENT
    }

    /// Writes the whole file, then gives it its name. False when a new view has a
    /// name that is in use. The date of the file is the date of the last change.
    private func save(_ view: ChatViewEnvelope, in folder: Int32, isNew: Bool)
        throws(ChatViewStoreError) -> Bool
    {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(view), data.count <= Self.maximumFileBytes else {
            throw .cannotWrite
        }
        let unfinished = Self.unfinishedPrefix + UUID().uuidString
        let seconds = timespec(tv_sec: Int(view.changedAt.timeIntervalSince1970), tv_nsec: 0)
        guard RafuAttachmentStore.write(data, to: unfinished, in: folder),
            utimensat(folder, unfinished, [seconds, seconds], AT_SYMLINK_NOFOLLOW) == 0
        else {
            unlinkat(folder, unfinished, 0)
            throw .cannotWrite
        }
        let name = view.name.rawValue + Self.suffix
        guard
            renameatx_np(folder, unfinished, folder, name, isNew ? UInt32(RENAME_EXCL) : 0) == 0
        else {
            let isInUse = isNew && errno == EEXIST
            unlinkat(folder, unfinished, 0)
            if isInUse { return false }
            throw .cannotWrite
        }
        return true
    }

    /// Nil when there is no file, or when one rule does not hold.
    private func load(_ name: ChatViewName, at place: ChatViewPlace, in folder: Int32)
        -> ChatViewEnvelope?
    {
        // Without `O_NONBLOCK`, a named pipe would stop the store.
        let file = openat(
            folder, name.rawValue + Self.suffix, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }
        defer { Darwin.close(file) }
        var info = stat()
        guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == owner,
            info.st_nlink == 1, info.st_mode & 0o077 == 0,
            (1...Int64(Self.maximumFileBytes)).contains(info.st_size),
            let data = Self.read(file, limit: Self.maximumFileBytes),
            var view = try? JSONDecoder().decode(ChatViewEnvelope.self, from: data),
            view.name == name, view.place == place,
            view.isValid(maximumChanges: policy.changesPerView)
        else { return nil }
        view.isOpen = openViews[place] == name
        return view
    }

    /// Nil when the file has more than `limit` bytes, also when it grows now.
    private static func read(_ file: Int32, limit: Int) -> Data? {
        var data = Data(count: limit + 1)
        var size = 0
        while size <= limit {
            let count = data.withUnsafeMutableBytes {
                Darwin.read(file, $0.baseAddress! + size, $0.count - size)
            }
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { return nil }
            if count == 0 { return data.prefix(size) }
            size += count
        }
        return nil
    }
}
