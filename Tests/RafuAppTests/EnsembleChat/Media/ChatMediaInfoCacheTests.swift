import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Ensemble Chat: the length and the shape of a sound, read one time and kept")
@MainActor
struct ChatMediaInfoCacheTests {
    private func request(_ folder: ChatSharedTestFolder, _ path: String, isGranted: Bool = false)
        throws -> ChatSharedFileRequest
    {
        ChatSharedFileRequest(
            file: try #require(
                ChatSharedFile(
                    path: folder.home.path(percentEncoded: false) + path, kind: .file)),
            places: folder.places(), isGranted: isGranted)
    }

    @Test("A sound reads its length, and the cache keeps it for the next ask")
    func readsAndKeeps() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav(seconds: 2))
        let cache = ChatMediaInfoCache()
        let request = try request(folder, "Code/app/a.wav")
        #expect(cache.cachedInfo(request) == nil)
        let result = try #require(await cache.info(request))
        guard case .success(let info) = result else {
            Issue.record("expected a length")
            return
        }
        #expect(abs(info.length - 2) < 0.2)
        guard case .success(let kept) = try #require(cache.cachedInfo(request)) else {
            Issue.record("expected the kept length")
            return
        }
        #expect(kept.length == info.length)
    }

    @Test("A path that already refuses is never opened")
    func refusalSkipsTheOpen() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Pictures/a.wav", ChatMediaFixtures.wav())
        let request = try request(folder, "Pictures/a.wav")
        #expect(request.refusal == .needsClick)
        #expect(await ChatMediaInfoCache.shared.info(request) == nil)
        #expect(ChatMediaInfoCache.shared.cachedInfo(request) == nil)
    }

    @Test("Text with the name of a sound is not playable")
    func notPlayable() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", Data("not a sound".utf8))
        let cache = ChatMediaInfoCache()
        let request = try request(folder, "Code/app/a.wav")
        guard case .failure(let problem) = try #require(await cache.info(request)) else {
            Issue.record("expected a problem")
            return
        }
        #expect(problem == .notPlayable)
    }
}
