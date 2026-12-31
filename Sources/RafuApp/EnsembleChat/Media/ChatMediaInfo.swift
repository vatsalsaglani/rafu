import AVFoundation
import CoreGraphics
import Foundation

/// What Rafu reads from a sound or a video before it plays: enough to show its
/// length and, for a video, its still picture at the right shape. Never a title,
/// an artist or another tag from inside the file.
nonisolated struct ChatMediaInfo: Sendable {
    let length: Double
    /// Nil for a sound, or when the video names no size.
    let pixelSize: CGSize?
    let hasSound: Bool
    var byteCount: Int64 = 0
}

/// Why Rafu will not play a file whose name let it in.
nonisolated enum ChatMediaProblem: Error, Sendable {
    case notPlayable
    case tooManyPixels
}

nonisolated enum ChatMediaReader {
    /// More pixels on a side than this: refused, so a hostile file cannot make
    /// Rafu decode something huge.
    static let maximumPixelSide = 8_192

    @concurrent
    static func read(_ held: ChatMediaSource.Held) async throws -> ChatMediaInfo {
        do {
            return try await readOrThrowAVError(held)
        } catch let problem as ChatMediaProblem {
            throw problem
        } catch {
            // A damaged or unreadable file: the same refusal as one AVFoundation
            // could parse enough to call not playable.
            throw ChatMediaProblem.notPlayable
        }
    }

    private static func readOrThrowAVError(_ held: ChatMediaSource.Held) async throws
        -> ChatMediaInfo
    {
        let asset = held.asset
        let (duration, tracks, isPlayable, isProtected) = try await asset.load(
            .duration, .tracks, .isPlayable, .hasProtectedContent)
        guard isPlayable, !isProtected else { throw ChatMediaProblem.notPlayable }
        let videoTracks = tracks.filter { $0.mediaType == .video }
        let audioTracks = tracks.filter { $0.mediaType == .audio }
        let hasExpectedTrack = held.kind == .sound ? !audioTracks.isEmpty : !videoTracks.isEmpty
        guard hasExpectedTrack else { throw ChatMediaProblem.notPlayable }
        var pixelSize: CGSize?
        if let track = videoTracks.first {
            let (natural, transform) = try await track.load(.naturalSize, .preferredTransform)
            let shape = natural.applying(transform)
            let width = abs(shape.width)
            let height = abs(shape.height)
            guard width <= Double(maximumPixelSide), height <= Double(maximumPixelSide) else {
                throw ChatMediaProblem.tooManyPixels
            }
            pixelSize = CGSize(width: width, height: height)
        }
        let seconds = duration.seconds
        return ChatMediaInfo(
            length: seconds.isFinite ? max(seconds, 0) : 0, pixelSize: pixelSize,
            hasSound: !audioTracks.isEmpty, byteCount: held.stamp.byteCount)
    }
}
