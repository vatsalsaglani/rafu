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

/// Small pictures of attached files, and larger ones of the files that an agent
/// shares, in memory only. It never loads a picture in its full size.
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

    // MARK: Pictures that an agent shares

    /// The pixels of a tile on its longest side, small enough for the memory.
    nonisolated static let tileSides = [360, 720, 1_400]
    /// The limit for all tiles. A count would not bound a wide picture.
    nonisolated static let tileByteLimit = 32 << 20

    nonisolated struct Tile: Sendable {
        let picture: CGImage
        /// Of the file, in pixels.
        let pixelSize: CGSize
        fileprivate let stamp: Stamp
        fileprivate let side: Int
        fileprivate var byteCount: Int { picture.bytesPerRow * picture.height }

        /// The file is not the one that the agent shared.
        func isChanged(from file: ChatSharedFile) -> Bool {
            file.byteCount.map { $0 != stamp.byteCount } ?? false
        }
    }

    private nonisolated enum LoadedTile: Sendable {
        case unchanged
        case new(Tile)
        case refused(ChatSharedRefusal)
        case cancelled
    }

    private var tiles: [String: Tile] = [:]
    /// The paths of `tiles`, the last used one at the end.
    private var tileOrder: [String] = []
    private(set) var tileBytes = 0

    /// The class of size for a picture with this longest side in pixels.
    nonisolated static func tileSide(_ pixels: Double) -> Int {
        tileSides.first { Double($0) >= pixels } ?? tileSides[tileSides.count - 1]
    }

    /// The tile that is in memory now. It can be old: call `tile` too.
    func cachedTile(_ request: ChatSharedFileRequest) -> Tile? {
        request.refusal == nil ? tiles[request.file.path] : nil
    }

    /// Nil when the task was cancelled.
    func tile(_ request: ChatSharedFileRequest, side: Int) async -> Result<
        Tile, ChatSharedRefusal
    >? {
        let path = request.file.path
        let known = tiles[path].flatMap { $0.side >= side ? $0.stamp : nil }
        switch await Self.loadTile(request, side: side, known: known) {
        case .cancelled: return nil
        case .refused(let refusal):
            dropTile(path)
            return .failure(refusal)
        case .unchanged:
            // Another tile can have taken its space in the meantime.
            guard let tile = tiles[path] else { return await self.tile(request, side: side) }
            tileOrder.removeAll { $0 == path }
            tileOrder.append(path)
            return .success(tile)
        case .new(let tile):
            dropTile(path)
            tiles[path] = tile
            tileOrder.append(path)
            tileBytes += tile.byteCount
            while tileBytes > Self.tileByteLimit, let oldest = tileOrder.first {
                dropTile(oldest)
            }
            return .success(tile)
        }
    }

    var tileCount: Int { tiles.count }

    private func dropTile(_ path: String) {
        guard let old = tiles.removeValue(forKey: path) else { return }
        tileBytes -= old.byteCount
        tileOrder.removeAll { $0 == path }
    }

    @concurrent
    private nonisolated static func loadTile(
        _ request: ChatSharedFileRequest, side: Int, known: Stamp?
    ) async -> LoadedTile {
        do {
            try Task.checkCancellation()
            let file = try ChatSharedFileAccess.open(request)
            if file.stamp == known { return .unchanged }
            if ChatMediaKind(path: request.file.path) == .video {
                // The play button is there with no picture: it must not wait for a network.
                guard !file.isInCloudOnly, !ChatMediaReads.waitsForNetwork(request) else {
                    return .cancelled
                }
                let held = try ChatMediaSource.asset(request)
                let picture = try await ChatMediaPoster.picture(of: held)
                return .new(
                    Tile(
                        picture: picture.image, pixelSize: picture.pixelSize, stamp: held.stamp,
                        side: side))
            }
            let picture = try ChatSharedDecoder.picture(try file.data(), side: side)
            return .new(
                Tile(
                    picture: picture.image, pixelSize: picture.pixelSize, stamp: file.stamp,
                    side: side))
        } catch let refusal as ChatSharedRefusal {
            return .refused(refusal)
        } catch {
            return .cancelled
        }
    }

    // MARK: Attached files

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
