import Foundation
import Observation
import RafuCore

/// Why Rafu cannot play a sound or a video, once it has already looked at it.
/// `ChatSharedRefusal` covers everything that the path alone can say; this adds
/// the one answer that only a read of the file can give.
nonisolated enum ChatMediaRowProblem: Error, Equatable, Sendable {
    case refusal(ChatSharedRefusal)
    case notPlayable
}

/// What one row of the sound list shows, from the refusal of its path, what
/// opening it found, whether it just failed while it played, and whether Rafu
/// Voice or a meeting holds the app.
nonisolated enum ChatMediaRowState: Equatable {
    case ok
    case refusal(ChatSharedRefusal)
    case notPlayable
    case blocked(VoiceSampleBlock)

    static func state(
        refusal: ChatSharedRefusal?, info: Result<ChatMediaInfo, ChatMediaRowProblem>?,
        hasFailed: Bool, block: VoiceSampleBlock?
    ) -> ChatMediaRowState {
        if let refusal { return .refusal(refusal) }
        if hasFailed { return .notPlayable }
        if case .failure(let problem) = info {
            switch problem {
            case .refusal(let refusal): return .refusal(refusal)
            case .notPlayable: return .notPlayable
            }
        }
        if let block { return .blocked(block) }
        return .ok
    }
}

/// The length and the shape of each sound and video that an agent shares, read
/// one time and kept for the life of the app. A `ChatMediaInfo` holds no file
/// descriptor, so this grows by a few bytes a file, with nothing to release.
@MainActor
@Observable
final class ChatMediaInfoCache {
    static let shared = ChatMediaInfoCache()

    private var cached: [String: Result<ChatMediaInfo, ChatMediaRowProblem>] = [:]

    /// What is in memory now. Nil before the first `info(_:)` for this path, or
    /// when the path itself already refuses.
    func cachedInfo(_ request: ChatSharedFileRequest) -> Result<ChatMediaInfo, ChatMediaRowProblem>?
    {
        request.refusal == nil ? cached[request.file.path] : nil
    }

    /// Opens the file and reads its length and, for a video, its pixel size.
    /// Nil when the task was cancelled before the read finished.
    func info(_ request: ChatSharedFileRequest) async -> Result<ChatMediaInfo, ChatMediaRowProblem>?
    {
        guard request.refusal == nil else { return nil }
        guard let result = await Self.load(request) else { return nil }
        cached[request.file.path] = result
        return result
    }

    @concurrent
    private static func load(_ request: ChatSharedFileRequest) async -> Result<
        ChatMediaInfo, ChatMediaRowProblem
    >? {
        do {
            try Task.checkCancellation()
            let held = try ChatMediaSource.asset(request)
            return .success(try await ChatMediaReader.read(held))
        } catch let refusal as ChatSharedRefusal {
            return .failure(.refusal(refusal))
        } catch is ChatMediaProblem {
            return .failure(.notPlayable)
        } catch {
            return nil
        }
    }
}
