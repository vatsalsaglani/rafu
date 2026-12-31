import AVFoundation
import CoreGraphics

/// One still picture of a video, for its tile and for the panel before the play.
nonisolated enum ChatMediaPoster {
    /// The longest side, in pixels.
    static let side = 720

    /// At 1 second, or earlier in a short video: the first picture is often black.
    static func moment(ofLength length: Double) -> Double { min(1, max(length, 0) * 0.1) }

    /// The file stays open until the picture is there, because AVFoundation can open
    /// `/dev/fd/<n>` again.
    static func picture(of held: ChatMediaSource.Held) async throws -> ChatSharedDecoder.Picture {
        do {
            let info = try await ChatMediaReader.read(held)
            try Task.checkCancellation()
            let generator = AVAssetImageGenerator(asset: held.asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: side, height: side)
            let moment = CMTime(
                seconds: moment(ofLength: info.length), preferredTimescale: 600)
            let image = try await generator.image(at: moment).image
            return withExtendedLifetime(held) {
                ChatSharedDecoder.Picture(
                    image: image,
                    pixelSize: info.pixelSize
                        ?? CGSize(width: image.width, height: image.height))
            }
        } catch {
            try Task.checkCancellation()
            throw ChatSharedRefusal.notAPicture
        }
    }
}
