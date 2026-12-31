import CoreGraphics
import CryptoKit
import Darwin
import Foundation
import ImageIO
import RafuCore

/// Why Rafu does not show a shared file.
nonisolated enum ChatSharedRefusal: Error, Hashable, Sendable {
    /// Outside the project: the user can press "Show".
    case needsClick
    case gone
    case tooLarge(Int64)
    case tooManyPixels
    case unreadable
    case notAPicture
    case link
    case hidden
    case library
    case elsewhere
    /// In a temporary folder, but of another account.
    case notYours
    case remote

    var symbol: String {
        switch self {
        case .needsClick: "eye"
        case .gone: "questionmark.folder"
        case .tooLarge, .tooManyPixels, .notAPicture: "doc"
        case .unreadable, .hidden, .library, .elsewhere, .notYours: "lock"
        case .link: "link"
        case .remote: "cloud"
        }
    }

    /// The file has a problem. The others are a rule of Rafu.
    var isProblem: Bool {
        switch self {
        case .gone, .tooLarge, .tooManyPixels, .unreadable, .notAPicture: true
        default: false
        }
    }

    /// Two or three words, for a small tile and for VoiceOver.
    var title: String {
        switch self {
        case .needsClick: "Outside the project"
        case .gone: "Gone"
        case .tooLarge, .tooManyPixels: "Too large"
        case .unreadable: "Not readable"
        case .notAPicture: "No picture"
        case .link: "Through a link"
        case .hidden: "Hidden folder"
        case .library, .elsewhere, .notYours: "Name only"
        case .remote: "Remote"
        }
    }

    /// One sentence for a tile. Never the path.
    var sentence: String {
        switch self {
        case .needsClick: "Outside the project."
        case .gone: "This file is not there now."
        case .tooLarge(let bytes): "\(Self.size(bytes)): no small picture."
        case .tooManyPixels: "Too many pixels: no small picture."
        case .unreadable: "Rafu cannot read this file."
        case .notAPicture: "Rafu cannot draw this file."
        case .link: "Rafu does not follow a link."
        case .hidden, .library, .elsewhere, .notYours: "Rafu shows the name only."
        case .remote: "This file is not on this Mac."
        }
    }

    static func size(_ bytes: Int64) -> String {
        bytes.formatted(.byteCount(style: .file))
    }
}

/// One file to read, with the rule that is true now.
nonisolated struct ChatSharedFileRequest: Hashable, Sendable {
    let file: ChatSharedFile
    let places: ChatSharedFilePlaces
    /// The user pressed "Show" for this file.
    let isGranted: Bool

    var place: ChatSharedFilePlace { places.place(of: file.path) }

    /// The answer from the text of the path alone, with no file access.
    var refusal: ChatSharedRefusal? {
        let place = place
        switch place.rule {
        case .atOnce: return nil
        case .afterClick: return isGranted ? nil : .needsClick
        case .nameOnly:
            return switch place {
            case .hidden: .hidden
            case .library: .library
            case .remote: .remote
            default: .elsewhere
            }
        }
    }
}

/// Reads a file that an agent names. The rule and the file are examined each
/// time, immediately before the read, and the bytes come from the file that was
/// examined.
nonisolated enum ChatSharedFileAccess {
    static let maximumBytes = MarkdownImagePastePolicy.maximumImageBytes

    /// An open file that is a plain file and that the rule permits.
    struct Opened: ~Copyable {
        let descriptor: Int32
        let byteCount: Int64
        let stamp: ChatAttachmentThumbnails.Stamp
        /// The bytes are only in iCloud, so a read would wait for the network.
        let isInCloudOnly: Bool

        deinit { close(descriptor) }

        /// The first bytes. It does not stop with the task.
        func start(_ count: Int) -> Data {
            var data = Data(count: count)
            var end = 0
            while end < count {
                let read = data.withUnsafeMutableBytes {
                    pread(descriptor, $0.baseAddress! + end, count - end, off_t(end))
                }
                if read < 0, errno == EINTR { continue }
                guard read > 0 else { break }
                end += read
            }
            return data.prefix(end)
        }

        /// The descriptor, for a reader that is not `Opened`. The caller closes it;
        /// `Opened` closes it no more. Only `ChatMediaSource` calls this.
        consuming func take() -> Int32 {
            let descriptor = descriptor
            discard self
            return descriptor
        }

        /// All bytes, up to the limit.
        func data() throws -> Data {
            guard byteCount <= ChatSharedFileAccess.maximumBytes else {
                throw ChatSharedRefusal.tooLarge(byteCount)
            }
            var data = Data()
            data.reserveCapacity(Int(byteCount))
            let part = 1 << 20
            var buffer = [UInt8](repeating: 0, count: part)
            while true {
                try Task.checkCancellation()
                let count = Darwin.read(descriptor, &buffer, part)
                if count == 0 { return data }
                guard count > 0 else {
                    if errno == EINTR { continue }
                    throw ChatSharedRefusal.unreadable
                }
                data.append(contentsOf: buffer[..<count])
                guard data.count <= ChatSharedFileAccess.maximumBytes else {
                    throw ChatSharedRefusal.tooLarge(Int64(data.count))
                }
            }
        }
    }

    /// Opens the file. `O_NOFOLLOW_ANY` refuses a link in each part below the
    /// root in one step, so nobody can change a folder into a link in between.
    static func open(_ request: ChatSharedFileRequest) throws(ChatSharedRefusal) -> Opened {
        if let refusal = request.refusal { throw refusal }
        let location = request.places.location(of: request.file.path)
        // An agent can write in the folder of its conversation and in the files that name
        // a worktree, so these folders must not be a link. The other roots are folders of
        // the user or of macOS.
        let noLink =
            [.conversation, .worktree].contains(location.place) ? O_NOFOLLOW_ANY : 0
        let root = Darwin.open(location.root, O_RDONLY | O_DIRECTORY | O_CLOEXEC | noLink)
        guard root >= 0 else { throw refusal(errno) }
        defer { close(root) }
        // `O_NONBLOCK`: a pipe must not hold the thread.
        let descriptor = openat(
            root, location.relativePath, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw refusal(errno) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            close(descriptor)
            throw .notAPicture
        }
        guard location.place != .temporary || info.st_uid == getuid() else {
            close(descriptor)
            throw .notYours
        }
        return Opened(
            descriptor: descriptor, byteCount: info.st_size,
            stamp: .init(
                byteCount: info.st_size, seconds: info.st_mtimespec.tv_sec,
                nanoseconds: info.st_mtimespec.tv_nsec),
            isInCloudOnly: info.st_flags & UInt32(SF_DATALESS) != 0)
    }

    private static func refusal(_ code: Int32) -> ChatSharedRefusal {
        switch code {
        case ENOENT, ENOTDIR: .gone
        case ELOOP: .link
        default: .unreadable
        }
    }

}

/// A picture that Rafu made smaller from bytes. SVG, PDF and each other kind that
/// is not in the list never decode, also with the name of a picture.
nonisolated enum ChatSharedDecoder {
    private static let types: Set<String> = [
        "public.png", "public.jpeg", "public.heic", "public.heif", "public.avif", "public.avis",
        "com.compuserve.gif", "org.webmproject.webp", "public.tiff", "com.microsoft.bmp",
    ]

    struct Picture: Sendable {
        let image: CGImage
        /// Of the file, in pixels, with its rotation.
        let pixelSize: CGSize
    }

    /// The pixels of a picture in the side panel.
    static let viewerPixels = 2_560 * 2_560

    /// The longest side for the side panel. A long picture gets more on that side,
    /// because a limit for the side alone makes its text unreadable.
    static func viewerSide(width: Int, height: Int) -> Int {
        let ratio = Double(max(width, height)) / Double(max(min(width, height), 1))
        return Int((Double(viewerPixels) * ratio).squareRoot().rounded(.down))
    }

    private static func header(_ data: Data) -> (
        source: CGImageSource, width: Int, height: Int, isTurned: Bool
    )? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options),
            let type = CGImageSourceGetType(source) as String?, types.contains(type),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options)
                as? [CFString: Any],
            let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
            let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
            width > 0, height > 0
        else { return nil }
        let turn = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return (source, width, height, turn > 4)
    }

    /// The bytes that have the size of most pictures.
    private static let headerBytes = 256 << 10

    /// The size in pixels, for the height of a row before it shows. Nil when Chat may
    /// not read the file at once, or when a read could wait: the row then has the
    /// standard shape.
    static func pixelSize(_ request: ChatSharedFileRequest) -> (width: Int, height: Int)? {
        guard request.file.kind == .image, request.refusal == nil,
            // A network disk that does not answer must not hold the conversation.
            request.place != .allowed || !request.file.path.hasPrefix("/Volumes/"),
            let file = try? ChatSharedFileAccess.open(request), !file.isInCloudOnly
        else { return nil }
        var found = header(file.start(headerBytes))
        // Some files have the size at their end.
        if found == nil, file.byteCount > headerBytes,
            file.byteCount <= ChatSharedFileAccess.maximumBytes
        {
            found = header(file.start(Int(file.byteCount)))
        }
        return found.map { $0.isTurned ? ($0.height, $0.width) : ($0.width, $0.height) }
    }

    /// - Parameter side: The longest side in pixels. Nil for the side panel.
    static func picture(_ data: Data, side: Int?) throws -> Picture {
        guard let (source, width, height, isTurned) = header(data) else {
            throw ChatSharedRefusal.notAPicture
        }
        let (pixels, isOver) = width.multipliedReportingOverflow(by: height)
        guard !isOver, pixels <= MarkdownImagePastePolicy.maximumPixels else {
            throw ChatSharedRefusal.tooManyPixels
        }
        try Task.checkCancellation()
        guard
            let image = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize:
                        side ?? viewerSide(width: width, height: height),
                ] as CFDictionary)
        else { throw ChatSharedRefusal.notAPicture }
        return Picture(
            image: image,
            pixelSize: isTurned
                ? CGSize(width: height, height: width) : CGSize(width: width, height: height))
    }

    /// PNG bytes for the pasteboard. Nil when the bytes are no picture.
    static func png(_ data: Data) -> Data? {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return data }
        guard let picture = try? picture(data, side: 8_192).image else { return nil }
        let result = NSMutableData()
        guard
            let target = CGImageDestinationCreateWithData(
                result, "public.png" as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(target, picture, nil)
        return CGImageDestinationFinalize(target) ? result as Data : nil
    }

    static func checksum(_ data: Data) -> String {
        SHA256.hash(data: data).map { byte in
            let text = String(byte, radix: 16)
            return text.count == 1 ? "0" + text : text
        }.joined()
    }
}
