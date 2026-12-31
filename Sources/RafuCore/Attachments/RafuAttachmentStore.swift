import Darwin
import Foundation

/// The limits of one attachment folder.
public struct RafuAttachmentPolicy: Equatable, Sendable {
    public enum WhenFull: Equatable, Sendable {
        /// The oldest files make room for the new one.
        case removeOldest
        /// No file goes away. The new one is refused.
        case refuse
    }

    public var maximumFileBytes: Int
    public var maximumTotalBytes: Int64
    public var maximumFileCount: Int
    /// Nil: a file has no age limit.
    public var maximumAge: TimeInterval?
    public var whenFull: WhenFull

    public init(
        maximumFileBytes: Int, maximumTotalBytes: Int64, maximumFileCount: Int,
        maximumAge: TimeInterval? = nil, whenFull: WhenFull
    ) {
        self.maximumFileBytes = maximumFileBytes
        self.maximumTotalBytes = maximumTotalBytes
        self.maximumFileCount = maximumFileCount
        self.maximumAge = maximumAge
        self.whenFull = whenFull
    }
}

/// No case has a path or a name, so an error is safe in a log.
public enum RafuAttachmentError: Error, Equatable, Sendable {
    /// The folder is a link, is not a folder, or belongs to another user.
    case unsafeFolder
    case tooLarge(limit: Int)
    case full
    case cannotWrite
}

/// Keeps pasted data, and the long quotes of a message, as private files in one folder: the folder has mode 0700
/// and each file 0600. A file appears whole, never replaces another one, and
/// has no word of the user in its name.
///
/// The store counts and removes only files with its own form of name. Each
/// other file in the folder stays. The caller checks the data first: the store
/// does not decode it.
public actor RafuAttachmentStore {
    public nonisolated let root: URL
    public nonisolated let policy: RafuAttachmentPolicy
    private let now: @Sendable () -> Date

    /// An unfinished file of a run that ended.
    private static let unfinishedAge: TimeInterval = 3_600
    private static let unfinishedPrefix = ".pasted-"

    public init(
        root: URL, policy: RafuAttachmentPolicy, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.root = root
        self.policy = policy
        self.now = now
    }

    /// Saves `data` and gives its file.
    ///
    /// - Parameters:
    ///   - fileExtension: 1 to 8 lowercase ASCII letters or digits.
    ///   - keeping: Paths that the store must not remove to make room.
    public func save(
        _ data: Data, fileExtension: String, keeping: Set<String> = []
    ) throws(RafuAttachmentError) -> URL {
        try save(data, as: "pasted", fileExtension: fileExtension, keeping: keeping)
    }

    /// Saves the text of a quote with its line breaks, as `quote-….md`.
    public func save(quote text: String, keeping: Set<String> = [])
        throws(RafuAttachmentError) -> URL
    {
        try save(
            Data((text.hasSuffix("\n") ? text : text + "\n").utf8), as: "quote",
            fileExtension: "md", keeping: keeping)
    }

    private func save(
        _ data: Data, as kind: String, fileExtension: String, keeping: Set<String>
    ) throws(RafuAttachmentError) -> URL {
        guard data.count <= policy.maximumFileBytes else {
            throw .tooLarge(limit: policy.maximumFileBytes)
        }
        guard !data.isEmpty, fileExtension.wholeMatch(of: /[a-z0-9]{1,8}/) != nil,
            let folder = try openFolder(isCreating: true)
        else { throw .cannotWrite }
        defer { close(folder) }
        guard makeRoom(in: folder, for: data, keeping: keeping) else { throw .full }

        let unfinished = Self.unfinishedPrefix + UUID().uuidString
        guard Self.write(data, to: unfinished, in: folder) else {
            unlinkat(folder, unfinished, 0)
            throw .cannotWrite
        }
        for _ in 0..<4 {
            let name = Self.name(kind, at: now(), fileExtension: fileExtension)
            if renameatx_np(folder, unfinished, folder, name, UInt32(RENAME_EXCL)) == 0 {
                return root.appending(path: name, directoryHint: .notDirectory)
            }
            guard errno == EEXIST else { break }
        }
        unlinkat(folder, unfinished, 0)
        throw .cannotWrite
    }

    /// Removes the files over the limits. It never makes the folder.
    public func sweep(keeping: Set<String> = []) throws(RafuAttachmentError) {
        guard let folder = try openFolder(isCreating: false) else { return }
        defer { close(folder) }
        _ = makeRoom(in: folder, for: nil, keeping: keeping)
    }

    /// Removes these files, for a caller that knows that nothing uses them. A
    /// path of another folder or with another form of name changes nothing.
    public func remove(_ paths: Set<String>) throws(RafuAttachmentError) {
        guard let folder = try openFolder(isCreating: false) else { return }
        defer { close(folder) }
        for url in paths.map({ URL(filePath: $0) }) where isInRoot(url) {
            let name = url.lastPathComponent
            if Self.isStoredName(name) { unlinkat(folder, name, 0) }
        }
    }

    // MARK: Limits

    private struct Stored {
        let name: String
        let byteCount: Int64
        let date: Date
    }

    /// False when the files that must stay leave no room for `data`.
    private func makeRoom(in folder: Int32, for data: Data?, keeping: Set<String>) -> Bool {
        let (stored, unfinished) = files(in: folder)
        let now = now()
        for file in unfinished where now.timeIntervalSince(file.date) > Self.unfinishedAge {
            unlinkat(folder, file.name, 0)
        }
        var count = stored.count + (data == nil ? 0 : 1)
        var bytes = stored.reduce(Int64(data?.count ?? 0)) { $0 + $1.byteCount }
        let kept = Set(keeping.map { URL(filePath: $0) }.filter(isInRoot).map(\.lastPathComponent))
        let removable = stored.filter { !kept.contains($0.name) }
            .sorted { ($0.date, $0.name) < ($1.date, $1.name) }
        for file in removable {
            let isOld = policy.maximumAge.map { now.timeIntervalSince(file.date) > $0 } ?? false
            guard isOld || (policy.whenFull == .removeOldest && isOver(count, bytes)) else {
                continue
            }
            guard unlinkat(folder, file.name, 0) == 0 || errno == ENOENT else { continue }
            count -= 1
            bytes -= file.byteCount
        }
        return !isOver(count, bytes)
    }

    private func isOver(_ count: Int, _ bytes: Int64) -> Bool {
        count > policy.maximumFileCount || bytes > policy.maximumTotalBytes
    }

    private func isInRoot(_ url: URL) -> Bool {
        url.deletingLastPathComponent().path(percentEncoded: false).trimmingSuffix("/")
            == root.path(percentEncoded: false).trimmingSuffix("/")
    }

    private func files(in folder: Int32) -> (stored: [Stored], unfinished: [Stored]) {
        // A second descriptor, because `closedir` closes the one it gets.
        let copy = openat(folder, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard copy >= 0 else { return ([], []) }
        guard let directory = fdopendir(copy) else {
            close(copy)
            return ([], [])
        }
        defer { closedir(directory) }
        var stored: [Stored] = []
        var unfinished: [Stored] = []
        while let entry = readdir(directory) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            let isStored = Self.isStoredName(name)
            guard isStored || name.hasPrefix(Self.unfinishedPrefix) else { continue }
            var info = stat()
            guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                info.st_mode & S_IFMT == S_IFREG
            else { continue }
            let file = Stored(
                name: name, byteCount: info.st_size,
                date: Date(timeIntervalSince1970: TimeInterval(info.st_mtimespec.tv_sec)))
            if isStored { stored.append(file) } else { unfinished.append(file) }
        }
        return (stored, unfinished)
    }

    // MARK: Files

    /// `pasted-20261226-190428-1f3a9c02.png`, `quote-20261231-100501-1f3a9c02.md`
    static func name(_ kind: String = "pasted", at date: Date, fileExtension: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let hex = String(UInt32.random(in: .min ... .max), radix: 16)
        let padded = String(repeating: "0", count: 8 - hex.count) + hex
        return "\(kind)-\(formatter.string(from: date))-\(padded).\(fileExtension)"
    }

    static func isStoredName(_ name: String) -> Bool {
        name.wholeMatch(
            of: /(?:pasted|quote)-[0-9]{8}-[0-9]{6}-[0-9a-f]{8}\.[a-z0-9]{1,8}/) != nil
    }

    /// A descriptor of the folder, so that a later change of its path cannot
    /// send a write to another place. Nil when it does not exist.
    private func openFolder(isCreating: Bool) throws(RafuAttachmentError) -> Int32? {
        // Without a slash at the end: with one, a link would be followed.
        let path = root.path(percentEncoded: false).trimmingSuffix("/")
        if isCreating {
            do {
                try FileManager.default.createDirectory(
                    at: root.deletingLastPathComponent(), withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
            } catch { throw .cannotWrite }
            guard mkdir(path, 0o700) == 0 || errno == EEXIST else { throw .cannotWrite }
        }
        let folder = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else {
            if errno == ENOENT, !isCreating { return nil }
            throw .unsafeFolder
        }
        var info = stat()
        guard fstat(folder, &info) == 0, info.st_uid == geteuid(),
            info.st_mode & 0o7777 == 0o700 || fchmod(folder, 0o700) == 0
        else {
            close(folder)
            throw .unsafeFolder
        }
        return folder
    }

    /// Also for `ChatViewStore`.
    static func write(_ data: Data, to name: String, in folder: Int32) -> Bool {
        let file = openat(
            folder, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard file >= 0 else { return false }
        let isWritten = data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(
                    file, buffer.baseAddress! + offset, buffer.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                offset += count
            }
            return true
        }
        return close(file) == 0 && isWritten
    }
}

extension String {
    fileprivate func trimmingSuffix(_ suffix: String) -> String {
        count > 1 && hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}
