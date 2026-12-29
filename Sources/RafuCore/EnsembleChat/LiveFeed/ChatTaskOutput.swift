import Foundation

/// The last lines that a background command wrote. In memory only: an output
/// line can have a secret in it, so no log and no store gets one.
public struct ChatTaskOutput: Equatable, Sendable {
    public static let byteLimit = 16 << 10
    public static let lineLimit = 12
    public static let lineBytes = 512

    public let lines: [String]
    /// The file has more than `lines`.
    public let hasEarlier: Bool

    /// - Parameters:
    ///   - data: The end of the file.
    ///   - isWhole: `data` is the whole file. Otherwise the first line can be only
    ///     a part of a line, and does not count.
    init(tail data: Data, isWhole: Bool) {
        var rows = data.split(separator: 0x0A, omittingEmptySubsequences: false)
        if !isWhole, rows.count > 1 { rows.removeFirst() }
        let clean = rows.map { Self.plain(String(decoding: $0, as: UTF8.self)) }
        let end = clean.lastIndex { !$0.isEmpty }.map { $0 + 1 } ?? 0
        let kept = clean[..<end].suffix(Self.lineLimit)
        lines = kept.map {
            let cut = ChatReaderText.cut($0, bytes: Self.lineBytes)
            return cut.isTruncated ? cut.text + "…" : cut.text
        }
        hasEarlier = !isWhole || end > kept.count
    }

    /// A line as a terminal shows it at the end: without escape codes, control
    /// characters and the text that a carriage return wrote over.
    static func plain(_ line: String) -> String {
        var text = line
        if text.contains("\u{1B}") {
            text =
                text
                .replacing(/\u{1B}\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\)?/, with: "")
                .replacing(/\u{1B}\[[0-?]*[ -\/]*[@-~]?/, with: "")
                .replacing(/\u{1B}[ -\/]*[0-~]?/, with: "")
        }
        if let last = text.split(separator: "\r").last { text = String(last) }
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x09: result.append(contentsOf: "    ".unicodeScalars)
            // Marks that change the direction of the text after them.
            case 0x202A...0x202E, 0x2066...0x2069: continue
            default:
                if scalar.properties.generalCategory != .control { result.append(scalar) }
            }
        }
        while result.last == " " { result.removeLast() }
        return String(result)
    }
}

extension ChatTaskOutput: ChatRedactedDescription {
    public var redactedSummary: String { "ChatTaskOutput(\(lines.count) lines)" }
}

/// Finds and follows the output file of a background command. The file is only
/// read.
///
/// The path in a session file is not used as it is: only the known form with a
/// plain id is, so that no line of a session makes Rafu read another file.
public enum ChatTaskOutputFile {
    /// `/private/tmp/claude-<uid>/<project>/<session id>/tasks/<task id>.output`
    static func claude(recorded path: String?, taskID: String, uid: uid_t = getuid()) -> URL? {
        guard let path, isPlainID(taskID) else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 8, parts[0].isEmpty, parts[1] == "private", parts[2] == "tmp",
            parts[3] == "claude-\(uid)", isPlainFolder(parts[4]),
            UUID(uuidString: parts[5]) != nil, parts[6] == "tasks",
            parts[7] == taskID + ".output"
        else { return nil }
        return URL(filePath: path, directoryHint: .notDirectory)
    }

    /// `<…>/brain/<conversation>/.system_generated/tasks/task-<n>.log`, with
    /// `<…>` in the home folder of the program.
    static func antigravity(
        recorded path: String?, conversation: String, task: String,
        root: URL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".gemini")
    ) -> URL? {
        guard let path, UUID(uuidString: conversation) != nil,
            task.wholeMatch(of: /task-[0-9]{1,9}/) != nil
        else { return nil }
        let url = URL(filePath: path, directoryHint: .notDirectory)
        let folder = root.path(percentEncoded: false)
        let tail = "/brain/\(conversation)/.system_generated/tasks/\(task).log"
        guard url.standardizedFileURL.path(percentEncoded: false) == path,
            path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/"), path.hasSuffix(tail)
        else { return nil }
        return url
    }

    static func isPlainID(_ id: String) -> Bool {
        (1...64).contains(id.utf8.count)
            && id.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0 | 0x20) }
    }

    /// Claude Code writes the path of the project with `-` for each other
    /// character.
    private static func isPlainFolder(_ name: String) -> Bool {
        (1...255).contains(name.utf8.count) && !name.hasPrefix(".")
            && name.utf8.allSatisfy {
                (48...57).contains($0) || (97...122).contains($0 | 0x20) || $0 == 0x2D
                    || $0 == 0x5F || $0 == 0x2E
            }
    }

    /// The last lines now, and again after each change when `follows` is true.
    /// Ends when the file is not there or is not a plain file of the user.
    public static func updates(of url: URL, follows: Bool) -> AsyncStream<ChatTaskOutput> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let reading = Task.detached(priority: .utility) {
                await read(url, follows: follows, into: continuation)
                continuation.finish()
            }
            continuation.onTermination = { _ in reading.cancel() }
        }
    }

    private static func read(
        _ url: URL, follows: Bool, into continuation: AsyncStream<ChatTaskOutput>.Continuation
    ) async {
        let descriptor = open(
            url.path(percentEncoded: false), O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return }
        let (changes, change) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let file = ChatFileWatch(descriptor: descriptor, signal: follows ? change : nil)
        var status = stat()
        guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
            status.st_uid == getuid()
        else { return }
        var last: ChatTaskOutput?
        // The watch is on before the first read, so no change is lost.
        repeat {
            guard let size = file.status()?.size else { return }
            let start = max(size - Int64(ChatTaskOutput.byteLimit), 0)
            guard let data = file.read(count: ChatTaskOutput.byteLimit, at: start) else { return }
            let output = ChatTaskOutput(tail: data, isWhole: start == 0)
            if output != last {
                last = output
                continuation.yield(output)
            }
            guard follows else { return }
            for await _ in changes { break }
            // A command that writes fast gives four pictures in a second.
            try? await Task.sleep(for: .milliseconds(250))
        } while !Task.isCancelled
    }
}
