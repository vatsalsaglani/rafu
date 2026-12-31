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

extension ChatMediaInfo {
    /// What Rafu knows of the sound or the video now. Nil for each other file.
    @MainActor
    static func known(_ request: ChatSharedFileRequest) -> ChatMediaInfo? {
        if case .success(let info)? = ChatMediaInfoCache.shared.cachedInfo(request) {
            info
        } else {
            nil
        }
    }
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

/// The length and the shape of each sound and video that an agent shares,
/// read one time and kept for the life of the app, by path and the stamp
/// (size and time) it had then. A `ChatMediaInfo` holds no file descriptor
/// and is a few bytes, so a changed stamp replaces its entry rather than
/// growing the cache without bound.
///
/// A refusal or a problem is never kept across a stamp change or a closed
/// file handle this way: `gone` and `needsClick` are of the path and the
/// moment, so a changed file is read again instead of repeating an old
/// answer. `last` instead remembers only the most recent answer for the row
/// that is on the screen right now, so it shows that answer without a wait
/// each time it redraws, until its own look replaces it with a newer one.
@MainActor
@Observable
final class ChatMediaInfoCache {
    static let shared = ChatMediaInfoCache()

    private var cached: [String: (stamp: ChatAttachmentThumbnails.Stamp, info: ChatMediaInfo)] =
        [:]
    private var last: [String: Result<ChatMediaInfo, ChatMediaRowProblem>] = [:]

    /// What the most recent `info(_:)` for this path found. Nil before the
    /// first look, or when the path itself already refuses (that answer needs
    /// no file read at all).
    func cachedInfo(_ request: ChatSharedFileRequest) -> Result<ChatMediaInfo, ChatMediaRowProblem>?
    {
        guard request.refusal == nil else { return nil }
        return last[request.file.path]
    }

    /// The size and the time of the file that this read last. Nil when there is none.
    func stamp(_ path: String) -> ChatAttachmentThumbnails.Stamp? { cached[path]?.stamp }

    /// Opens the file and reads its length and, for a video, its pixel size.
    /// Nil when the task was cancelled before the read finished, or when the
    /// bytes are only on a network place (M15): a row then shows the name and
    /// the play button, and a press loads it instead.
    ///
    /// - Parameter waits: The user pressed Play, so the read may wait for a network.
    func info(_ request: ChatSharedFileRequest, waits: Bool = false) async -> Result<
        ChatMediaInfo, ChatMediaRowProblem
    >? {
        guard request.refusal == nil else { return nil }
        switch await Self.open(request) {
        case .failure(let refusal):
            let result = Result<ChatMediaInfo, ChatMediaRowProblem>.failure(.refusal(refusal))
            last[request.file.path] = result
            return result
        case .success(let held):
            guard waits || (!held.isInCloudOnly && !ChatMediaReads.waitsForNetwork(request)) else {
                return nil
            }
            if let existing = cached[request.file.path], existing.stamp == held.stamp {
                let result = Result<ChatMediaInfo, ChatMediaRowProblem>.success(existing.info)
                last[request.file.path] = result
                return result
            }
            guard let result = await Self.read(held) else { return nil }
            if case .success(let info) = result {
                cached[request.file.path] = (held.stamp, info)
            } else {
                cached[request.file.path] = nil
            }
            last[request.file.path] = result
            return result
        }
    }

    /// `ChatMediaSource.asset(_:)`, off the main actor and with its throw
    /// turned into a value: a refusal from this is never kept in `cached`.
    @concurrent
    private static func open(_ request: ChatSharedFileRequest) async -> Result<
        ChatMediaSource.Held, ChatSharedRefusal
    > {
        do {
            return .success(try ChatMediaSource.asset(request))
        } catch {
            return .failure(error)
        }
    }

    @concurrent
    private static func read(_ held: ChatMediaSource.Held) async -> Result<
        ChatMediaInfo, ChatMediaRowProblem
    >? {
        do {
            try Task.checkCancellation()
            return .success(try await ChatMediaReader.read(held))
        } catch is ChatMediaProblem {
            return .failure(.notPlayable)
        } catch {
            return nil
        }
    }
}
