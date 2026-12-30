import CoreGraphics
import Foundation
import Observation
import RafuCore

/// The pictures that the side panel shows: one, or the two that the user
/// compares. The others are not in memory.
@Observable
@MainActor
final class ChatSharedPictureLoader {
    nonisolated struct Picture: Sendable {
        let image: CGImage
        /// Of the file, in pixels.
        let pixelSize: CGSize
        let byteCount: Int64
        /// The file is not the one that the agent shared.
        let isChanged: Bool
    }

    typealias Answer = Result<Picture, ChatSharedRefusal>

    private(set) var answers: [ChatSharedFile: Answer] = [:]

    /// Reads the files again each time. An old picture of the same file stays
    /// until the new one is there.
    func show(_ requests: [ChatSharedFileRequest]) async {
        let files = Set(requests.map(\.file))
        answers = answers.filter { files.contains($0.key) }
        for request in requests {
            let answer = await Self.load(request)
            guard !Task.isCancelled else { return }
            if let answer { answers[request.file] = answer }
        }
    }

    /// Nil when the task was cancelled.
    @concurrent private nonisolated static func load(_ request: ChatSharedFileRequest) async
        -> Answer?
    {
        do {
            let data = try ChatSharedFileAccess.open(request).data()
            let picture = try ChatSharedDecoder.picture(data, side: nil)
            try Task.checkCancellation()
            let file = request.file
            let isChanged =
                if let checksum = file.checksum {
                    ChatSharedDecoder.checksum(data) != checksum
                } else {
                    file.byteCount.map { $0 != Int64(data.count) } ?? false
                }
            return .success(
                Picture(
                    image: picture.image, pixelSize: picture.pixelSize,
                    byteCount: Int64(data.count), isChanged: isChanged))
        } catch let refusal as ChatSharedRefusal {
            return .failure(refusal)
        } catch {
            return nil
        }
    }
}
