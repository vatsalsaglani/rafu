import Foundation

/// Follows one append-only session file and gives its complete lines.
///
/// It opens the file read-only, refuses a symbolic link, and never writes. It
/// pulls: nothing is read until `next()` is called, so a slow consumer never
/// makes a queue of text in memory. One consumer at a time.
///
/// A file that does not exist yet is not a failure: a program can write its
/// file some time after the session starts. The tail waits for it.
///
/// Not detected: a file rewritten in place, with the same inode, to the same or
/// a larger size. No program is known to do this.
actor ChatFileTail {
    struct Limits: Sendable {
        /// The most bytes of one read.
        var readBytes = 1 << 20
        /// A longer line is skipped, but it keeps its number. An image inside a
        /// line can take several megabytes.
        var lineBytes = 32 << 20
        /// How much text before the start offset the reader sees again, so that
        /// it knows the calls that were open there.
        var contextBytes = 1 << 20
        /// A read from the start of a larger file gives only the lines that begin
        /// in the last part of this size. The lines before it are counted, so that
        /// each line keeps its number. Nil: all lines.
        var firstReadBytes: Int64?
        /// False: read what the file has now, and end. It installs no watch, and
        /// a file that is not there gives nothing.
        var follows = true
    }

    struct Line: Sendable {
        /// The zero-based number of the line, from the start of the file.
        let number: UInt64
        let data: Data
        /// The line is before the start offset. Use it for state only.
        let isBeforeStart: Bool
    }

    enum Output: Sendable {
        /// `endOffset` is the byte after the last complete line.
        case lines([Line], endOffset: Int64)
        /// The file was replaced or cut. It is read again from the start.
        case reset
        /// The file cannot be read. Nothing comes after this.
        case failed
    }

    private enum Step {
        case output(Output)
        case again
        case wait
        case end
    }

    private let path: String
    private let limits: Limits
    private let signals: AsyncStream<Void>
    private let signal: AsyncStream<Void>.Continuation

    private var file: ChatFileWatch?
    /// Watches the nearest folder that exists while the file does not.
    private var folder: ChatFileWatch?
    private var folderPath: String?
    private var hasFailed = false

    /// The start offset, or zero after a reset.
    private var startOffset: Int64
    /// The next byte to read.
    private var offset: Int64 = 0
    /// The first byte of the line in `partial`.
    private var lineStart: Int64 = 0
    private var lineNumber: UInt64 = 0
    private var partial = Data()
    private var isSkippingLine = false
    /// Lines that begin before this byte are counted only.
    private var skipBefore: Int64 = 0
    /// How many lines at the start of the file were not given, because the file is
    /// larger than `Limits.firstReadBytes`.
    private(set) var skippedLines: UInt64 = 0
    /// The last read got all that the file has now.
    var isAtEnd: Bool { file?.status().map { offset >= $0.size } ?? true }

    init(fileURL: URL, startOffset: Int64, limits: Limits = Limits()) {
        path = fileURL.path(percentEncoded: false)
        self.startOffset = max(startOffset, 0)
        self.limits = limits
        (signals, signal) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    /// The next lines. Waits for a change when there are none. Nil after a
    /// failure, when the task is cancelled, or at the end of a file that it does
    /// not follow.
    func next() async -> Output? {
        while !Task.isCancelled, !hasFailed {
            switch step() {
            case .output(let output):
                return output
            case .again:
                continue
            case .end:
                return nil
            case .wait:
                // Each watch starts before the check that found nothing, so a
                // change in between is already in the buffer.
                for await _ in signals { break }
                folder = nil
            }
        }
        return nil
    }

    private func step() -> Step {
        guard let file else { return open() }
        guard let size = file.status()?.size else { return fail() }
        if size < offset {
            restart()
            return .output(.reset)
        }
        if size > offset { return read(file, upTo: size) }

        guard limits.follows else { return .end }
        // At the end: is the path still this file?
        var current = stat()
        if lstat(path, &current) == 0 {
            if file.identity == ChatFileWatch.Identity(current) { return .wait }
            self.file = nil
            restart()
            return .output(.reset)
        }
        // The file is gone. The events stay valid until a new file comes.
        self.file = nil
        return .again
    }

    private func open() -> Step {
        let descriptor = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else {
            guard errno == ENOENT else { return fail() }
            guard limits.follows else { return .end }
            // A deeper folder can appear before the watch on its parent starts,
            // and that watch never fires. So ask again which folder is nearest.
            let nearest = nearestFolderPath()
            if folder != nil, nearest == folderPath { return .wait }
            folder = nearest.flatMap(watch(folder:))
            folderPath = nearest
            // Look one more time, now that the watch is on.
            return folder == nil ? fail() : .again
        }
        let opened = ChatFileWatch(
            descriptor: descriptor, signal: limits.follows ? signal : nil)
        guard let status = opened.status(), status.isRegularFile else { return fail() }
        folder = nil
        file = opened
        // Lines came from an earlier file, or the start offset is not in this one.
        if offset > 0 || status.size < startOffset {
            restart()
            return .output(.reset)
        }
        return .again
    }

    private func nearestFolderPath() -> String? {
        var url = URL(filePath: path).deletingLastPathComponent()
        while true {
            let path = url.path(percentEncoded: false)
            var status = stat()
            if stat(path, &status) == 0 { return status.st_mode & S_IFMT == S_IFDIR ? path : nil }
            guard errno == ENOENT, url.pathComponents.count > 1 else { return nil }
            url.deleteLastPathComponent()
        }
    }

    private func watch(folder path: String) -> ChatFileWatch? {
        let descriptor = Darwin.open(path, O_EVTONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        return ChatFileWatch(descriptor: descriptor, signal: signal)
    }

    private func read(_ file: ChatFileWatch, upTo size: Int64) -> Step {
        let count = Int(min(Int64(limits.readBytes), size - offset))
        guard let chunk = file.read(count: count, at: offset) else { return fail() }
        // The file became shorter after the size check. Look again.
        guard !chunk.isEmpty else { return .again }
        if offset == 0, startOffset == 0, let window = limits.firstReadBytes {
            skipBefore = max(size - window, 0)
        }

        var lines: [Line] = []
        var position = chunk.startIndex
        for newline in Self.newlines(in: chunk) {
            let end = offset + Int64(newline - chunk.startIndex) + 1
            let isBeforeStart = end <= startOffset
            if !isBeforeStart, lineStart < startOffset {
                // The start offset is inside a line, so it is not of this file.
                restart()
                return .output(.reset)
            }
            appendPartial(chunk[position..<newline])
            let isNeeded = !isBeforeStart || end > startOffset - Int64(limits.contextBytes)
            if isNeeded, !partial.isEmpty {
                lines.append(Line(number: lineNumber, data: partial, isBeforeStart: isBeforeStart))
            }
            partial = Data()
            isSkippingLine = false
            lineNumber += 1
            if lineStart < skipBefore { skippedLines = lineNumber }
            lineStart = end
            position = chunk.index(after: newline)
        }
        appendPartial(chunk[position...])
        offset += Int64(chunk.count)
        guard !lines.isEmpty else { return .again }
        return .output(.lines(lines, endOffset: max(lineStart, startOffset)))
    }

    /// The indexes of the line ends. Most of a large file is only counted, so
    /// this must be fast.
    private static func newlines(in chunk: Data) -> [Data.Index] {
        chunk.withUnsafeBytes { bytes in
            var found: [Data.Index] = []
            guard let base = bytes.baseAddress else { return found }
            var offset = 0
            while offset < bytes.count,
                let next = memchr(
                    base + offset, Int32(AgentHistoryFileReader.newline), bytes.count - offset)
            {
                let index = UnsafeRawPointer(next) - base
                found.append(chunk.startIndex + index)
                offset = index + 1
            }
            return found
        }
    }

    private func appendPartial(_ bytes: Data) {
        guard !isSkippingLine, lineStart >= skipBefore else { return }
        if partial.count + bytes.count > limits.lineBytes {
            partial = Data()
            isSkippingLine = true
        } else {
            partial.append(bytes)
        }
    }

    private func restart() {
        startOffset = 0
        offset = 0
        lineStart = 0
        lineNumber = 0
        partial = Data()
        isSkippingLine = false
        // The next read sets it again, from the size of the file at that time.
        skipBefore = 0
        skippedLines = 0
    }

    private func fail() -> Step {
        hasFailed = true
        file = nil
        folder = nil
        return .output(.failed)
    }
}

/// One open file or folder and, with a `signal`, the kernel events for it. The
/// descriptor closes after the event source has stopped.
final class ChatFileWatch {
    struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t

        init(_ status: stat) {
            device = status.st_dev
            inode = status.st_ino
        }
    }

    struct Status {
        let size: Int64
        let isRegularFile: Bool
    }

    let identity: Identity?
    private let descriptor: Int32
    private let source: (any DispatchSourceFileSystemObject)?

    /// Takes ownership of `descriptor`.
    init(descriptor: Int32, signal: AsyncStream<Void>.Continuation?) {
        self.descriptor = descriptor
        var status = stat()
        identity = fstat(descriptor, &status) == 0 ? Identity(status) : nil
        guard let signal else {
            source = nil
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename, .attrib],
            queue: .global(qos: .userInitiated))
        source.setEventHandler { signal.yield() }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }

    deinit {
        if let source { source.cancel() } else { close(descriptor) }
    }

    func status() -> Status? {
        var status = stat()
        guard fstat(descriptor, &status) == 0 else { return nil }
        return Status(
            size: Int64(status.st_size), isRegularFile: status.st_mode & S_IFMT == S_IFREG)
    }

    /// At most `count` bytes, empty at the end of the file, nil on an error.
    func read(count: Int, at offset: Int64) -> Data? {
        var data = Data(count: count)
        let received = data.withUnsafeMutableBytes { buffer in
            while true {
                let result = pread(descriptor, buffer.baseAddress, buffer.count, offset)
                if result >= 0 || errno != EINTR { return result }
            }
        }
        guard received >= 0 else { return nil }
        return data.prefix(received)
    }
}
