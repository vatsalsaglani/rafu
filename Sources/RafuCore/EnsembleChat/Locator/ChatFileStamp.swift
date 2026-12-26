import Darwin
import Foundation

/// The size and times of a regular file. A symbolic link has no stamp, because
/// the live feed refuses one.
public struct ChatFileStamp: Equatable, Sendable {
    public let size: Int64
    public let modifiedAt: Date
    public let createdAt: Date

    public static func read(_ url: URL) -> ChatFileStamp? {
        var status = stat()
        guard lstat(url.path(percentEncoded: false), &status) == 0,
            status.st_mode & S_IFMT == S_IFREG
        else { return nil }
        return ChatFileStamp(
            size: Int64(status.st_size), modifiedAt: date(status.st_mtimespec),
            createdAt: date(status.st_birthtimespec))
    }

    private static func date(_ time: timespec) -> Date {
        Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_nsec) / 1e9)
    }
}
