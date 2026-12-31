import AVFoundation
import Darwin
import Foundation
import RafuCore

/// Gives a sound or a video to AVFoundation. The bytes always come from the file
/// that `ChatSharedFileAccess` examined: an open of `/dev/fd/<descriptor>` is the
/// same descriptor again (`man 4 fd`), so AVFoundation reads the file that Rafu
/// looked at, even when the name gets another file afterwards. The only file in
/// Rafu with `AVURLAsset(`.
nonisolated enum ChatMediaSource {
    /// One opened sound or video, and what AVFoundation needs to read it. Closes
    /// its descriptor when it goes away.
    ///
    /// `AVURLAsset` is not declared `Sendable` in its headers, but Apple documents
    /// it as safe to use once made, from more than one thread. `Held` adds no
    /// mutable state of its own — every property is a `let`, set once in `init`
    /// and read after that — so crossing an isolation domain with it is exactly as
    /// safe as crossing one with the asset alone.
    final class Held: @unchecked Sendable {
        let asset: AVURLAsset
        let file: ChatSharedFile
        let kind: ChatMediaKind
        let stamp: ChatAttachmentThumbnails.Stamp
        /// The bytes are only in iCloud, so reading more would wait for the network.
        let isInCloudOnly: Bool
        private let descriptor: Int32

        fileprivate init(
            asset: AVURLAsset, file: ChatSharedFile, kind: ChatMediaKind,
            stamp: ChatAttachmentThumbnails.Stamp, isInCloudOnly: Bool, descriptor: Int32
        ) {
            self.asset = asset
            self.file = file
            self.kind = kind
            self.stamp = stamp
            self.isInCloudOnly = isInCloudOnly
            self.descriptor = descriptor
        }

        deinit { close(descriptor) }
    }

    /// Opens `request.file` and gives it to AVFoundation, with
    /// `AVURLAssetReferenceRestrictionsKey: .forbidAll` so a movie that names
    /// another file or a web address cannot reach it. The same refusals as a
    /// picture; `.notAPicture` when the name has no extension that `ChatMediaKind`
    /// knows as a sound or a video.
    static func asset(_ request: ChatSharedFileRequest) throws(ChatSharedRefusal) -> Held {
        guard let kind = ChatMediaKind(path: request.file.path),
            let mime = ChatMediaKind.mimeType(forPath: request.file.path)
        else { throw .notAPicture }
        let opened = try ChatSharedFileAccess.open(request)
        let stamp = opened.stamp
        let isInCloudOnly = opened.isInCloudOnly
        let descriptor = opened.take()
        // The file opened with `O_NONBLOCK` so a pipe could never hold the open;
        // a plain file must read in the ordinary, blocking way for AVFoundation.
        _ = fcntl(descriptor, F_SETFL, 0)
        let asset = AVURLAsset(
            url: URL(filePath: "/dev/fd/\(descriptor)"),
            options: [
                AVURLAssetOverrideMIMETypeKey: mime,
                AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll
                    .rawValue,
            ])
        return Held(
            asset: asset, file: request.file, kind: kind, stamp: stamp,
            isInCloudOnly: isInCloudOnly, descriptor: descriptor)
    }

    /// `asset(_:)`, off the main actor: the open and the `fstat` behind it are
    /// a file read too, so a row's play button must not call `asset(_:)`
    /// directly from the view.
    @concurrent
    static func opened(_ request: ChatSharedFileRequest) async throws(ChatSharedRefusal) -> Held {
        try asset(request)
    }
}
