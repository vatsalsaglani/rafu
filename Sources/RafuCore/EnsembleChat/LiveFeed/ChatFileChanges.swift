import Foundation

/// Tells when one file on this Mac changed. It uses the kernel events of
/// `ChatFileWatch` and reads nothing: the reader looks at the file with its own
/// rules each time.
///
/// It also watches the folder of the file, because many programs write a new file
/// and move it over the old one, and because a file can come back. A folder that
/// is not there is not waited for. One consumer at a time.
public actor ChatFileChanges {
    private struct Stamp: Equatable {
        let identity: ChatFileWatch.Identity
        let size: Int64
        let seconds: Int
        let nanoseconds: Int

        init(_ status: stat) {
            identity = ChatFileWatch.Identity(status)
            size = Int64(status.st_size)
            seconds = status.st_mtimespec.tv_sec
            nanoseconds = status.st_mtimespec.tv_nsec
        }
    }

    private let path: String
    private let folder: String
    private let quiet: Duration
    private let signals: AsyncStream<Void>
    private let signal: AsyncStream<Void>.Continuation
    private var watches: [ChatFileWatch] = []
    /// Nil before the first look. The inner value is nil when no file was there.
    private var last: Stamp??

    /// - Parameter quiet: The time after an event before the next look, so that many
    ///   small writes are one change.
    public init(path: String, quiet: Duration = .milliseconds(150)) {
        self.path = path
        self.quiet = quiet
        folder = URL(filePath: path).deletingLastPathComponent().path(percentEncoded: false)
        (signals, signal) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    /// Returns at once the first time, and then after each change.
    ///
    /// - Returns: False when the task was cancelled.
    public func next() async -> Bool {
        while !Task.isCancelled {
            // The watch starts before the look, so a change in between is already in
            // the buffer.
            watches = [watch(path), watch(folder)].compactMap(\.self)
            let now = stamp()
            if last != .some(now) {
                last = .some(now)
                return true
            }
            for await _ in signals { break }
            try? await Task.sleep(for: quiet)
        }
        watches = []
        return false
    }

    private func stamp() -> Stamp? {
        var status = stat()
        return lstat(path, &status) == 0 ? Stamp(status) : nil
    }

    private func watch(_ path: String) -> ChatFileWatch? {
        let descriptor = open(path, O_EVTONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        return descriptor < 0 ? nil : ChatFileWatch(descriptor: descriptor, signal: signal)
    }
}
