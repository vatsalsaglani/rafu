import Foundation

/// The kind of a sound or a video that an agent shares in a `show` block. The name
/// of the file decides; Rafu reads no byte to know it.
public enum ChatMediaKind: Sendable, Hashable {
    case sound
    case video

    private static let soundExtensions: Set<String> = [
        "wav", "mp3", "m4a", "aac", "flac", "aif", "aiff",
    ]
    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    private static func fileExtension(_ path: String) -> String? {
        let name = path.split(separator: "/").last ?? ""
        guard let dot = name.lastIndex(of: "."), dot != name.index(before: name.endIndex) else {
            return nil
        }
        return name[name.index(after: dot)...].lowercased()
    }

    /// Nil when the name has another extension, or none.
    public init?(path: String) {
        guard let fileExtension = Self.fileExtension(path) else { return nil }
        if Self.soundExtensions.contains(fileExtension) {
            self = .sound
        } else if Self.videoExtensions.contains(fileExtension) {
            self = .video
        } else {
            return nil
        }
    }

    /// The fixed MIME type that Rafu gives to AVFoundation for this path. Never
    /// guessed from the bytes of the file. Nil for a name with no known extension.
    public static func mimeType(forPath path: String) -> String? {
        switch fileExtension(path) {
        case "wav": "audio/vnd.wave"
        case "mp3": "audio/mpeg"
        case "m4a": "audio/x-m4a"
        case "aac": "audio/aac"
        case "flac": "audio/flac"
        case "aif", "aiff": "audio/aiff"
        case "mp4": "video/mp4"
        case "mov": "video/quicktime"
        case "m4v": "video/x-m4v"
        default: nil
        }
    }
}

/// The time of a sound or a video, as the user reads it.
public enum ChatMediaTime {
    /// "0:04", "1:02:07".
    public static func text(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let whole = Int(seconds.rounded())
        let hours = whole / 3_600
        let minutes = (whole % 3_600) / 60
        let secs = whole % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// The step of the Left/Right key, in seconds: 10 for a sound longer than one
    /// minute, else 2.
    public static func step(forLength seconds: Double) -> Double {
        seconds > 60 ? 10 : 2
    }
}
