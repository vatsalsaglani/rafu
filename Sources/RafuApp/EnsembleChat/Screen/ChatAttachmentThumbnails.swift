import CoreGraphics
import Darwin
import Foundation
import ImageIO
import RafuCore

/// What a chip or a message shows for a file.
nonisolated enum ChatAttachmentPreview: Sendable {
    case picture(CGImage)
    /// The file is there, and it has no small picture.
    case icon
    case missing
}

/// Small pictures of attached files, in memory only. It never loads a picture
/// in its full size.
@MainActor
final class ChatAttachmentThumbnails {
    static let shared = ChatAttachmentThumbnails()

    nonisolated static let limit = 64
    /// The longest side in the timeline, in points.
    nonisolated static let side: CGFloat = 96
    nonisolated static let maximumBytes = MarkdownImagePastePolicy.maximumImageBytes

    /// Tells whether the file changed after its small picture was made.
    nonisolated struct Stamp: Equatable, Sendable {
        let byteCount: Int64
        let seconds: Int
        let nanoseconds: Int
    }

    nonisolated enum Loaded: Sendable {
        case unchanged
        case new(ChatAttachmentPreview, Stamp?)
    }

    private var pictures: [String: (picture: CGImage, stamp: Stamp)] = [:]
    /// The paths of `pictures`, the last used one at the end.
    private var order: [String] = []

    /// The picture that is in memory now. It can be old: call `preview` too.
    func cached(_ ref: ChatAttachmentRef) -> ChatAttachmentPreview? {
        pictures[ref.path].map { .picture($0.picture) }
    }

    func preview(of ref: ChatAttachmentRef) async -> ChatAttachmentPreview {
        let path = ref.path
        let loaded = await Self.load(
            path: path, isPicture: ref.kind == .image, known: pictures[path]?.stamp)
        order.removeAll { $0 == path }
        switch loaded {
        case .unchanged:
            guard let picture = pictures[path]?.picture else { return .icon }
            order.append(path)
            return .picture(picture)
        case .new(.picture(let picture), let stamp?):
            pictures[path] = (picture, stamp)
            order.append(path)
            if order.count > Self.limit { pictures[order.removeFirst()] = nil }
            return .picture(picture)
        case .new(let preview, _):
            pictures[path] = nil
            return preview
        }
    }

    var count: Int { pictures.count }

    @concurrent
    nonisolated static func load(
        path: String, isPicture: Bool, known: Stamp?, side: CGFloat = side
    ) async -> Loaded {
        var info = stat()
        guard stat(path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            return .new(.missing, nil)
        }
        let stamp = Stamp(
            byteCount: info.st_size, seconds: info.st_mtimespec.tv_sec,
            nanoseconds: info.st_mtimespec.tv_nsec)
        guard isPicture, info.st_size <= maximumBytes else { return .new(.icon, stamp) }
        guard stamp != known else { return .unchanged }
        guard !Task.isCancelled, let picture = thumbnail(path: path, side: side) else {
            return .new(.icon, stamp)
        }
        return .new(.picture(picture), stamp)
    }

    nonisolated private static func thumbnail(path: String, side: CGFloat) -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard
            let source = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, options),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, options)
                as? [CFString: Any],
            let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
            let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
            width > 0, height > 0
        else { return nil }
        let (pixels, isOver) = width.multipliedReportingOverflow(by: height)
        guard !isOver, pixels <= MarkdownImagePastePolicy.maximumPixels else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: Int(side) * 2,
            ] as CFDictionary)
    }
}
