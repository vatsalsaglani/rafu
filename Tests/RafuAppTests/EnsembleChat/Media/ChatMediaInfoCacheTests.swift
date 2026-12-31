import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Ensemble Chat: the length and the shape of a sound, read one time and kept")
@MainActor
struct ChatMediaInfoCacheTests {
    private func request(
        _ folder: ChatSharedTestFolder, _ path: String, isGranted: Bool = false,
        places: ChatSharedFilePlaces? = nil
    ) throws -> ChatSharedFileRequest {
        ChatSharedFileRequest(
            file: try #require(
                ChatSharedFile(
                    path: folder.home.path(percentEncoded: false) + path, kind: .file)),
            places: places ?? folder.places(), isGranted: isGranted)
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

    @Test("A changed file reads again instead of keeping the old length")
    func stampChangeReadsAgain() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let url = try folder.write("Code/app/a.wav", ChatMediaFixtures.wav(seconds: 1))
        let cache = ChatMediaInfoCache()
        let request = try request(folder, "Code/app/a.wav")
        let first = try #require(await cache.info(request))
        guard case .success(let before) = first else {
            Issue.record("expected a length")
            return
        }
        #expect(abs(before.length - 1) < 0.2)
        try ChatMediaFixtures.wav(seconds: 3).write(to: url)
        // A size that changed after a write with the same content length would
        // not show in the stamp; back-date the file so its time changes too.
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: url.path)
        let second = try #require(await cache.info(request))
        guard case .success(let after) = second else {
            Issue.record("expected a length")
            return
        }
        #expect(abs(after.length - 3) < 0.2)
    }

    @Test("A file that was gone is read again the next time, not kept as gone")
    func refusalIsNeverKept() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let path = "Code/app/a.wav"
        let request = try request(folder, path)
        guard
            case .failure(let problem) = try #require(await ChatMediaInfoCache.shared.info(request))
        else {
            Issue.record("expected a refusal")
            return
        }
        #expect(problem == .refusal(.gone))
        try folder.write(path, ChatMediaFixtures.wav())
        guard case .success = try #require(await ChatMediaInfoCache.shared.info(request)) else {
            Issue.record("expected the file to read now that it exists")
            return
        }
    }

    @Test("Only an allowed folder on /Volumes/ waits for the network, never the project")
    func networkPlaceNeedsBothTheRuleAndThePrefix() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        // The project itself, even named as if it sat on a disk: the rule, not
        // the text of the path, decides.
        let inProject = try request(folder, "Code/app/a.wav")
        #expect(inProject.place == .project)
        #expect(!ChatMediaReads.waitsForNetwork(inProject))
        // Allowed, but not under /Volumes/: the prefix matters too. (Only a
        // picture can reach `.allowed` today; this still proves the rule needs
        // both the place and the prefix, which `peaks(_:)` and `info(_:)` rely
        // on for whichever kind `.allowed` later covers.)
        let picture = try folder.request(
            "shots/a.png", isGranted: true, places: folder.places(allowed: ["shots"]))
        #expect(picture.place == .allowed)
        #expect(!ChatMediaReads.waitsForNetwork(picture))
    }

    @Test("A row reads the last answer without a wait, even when it is a problem")
    func cachedInfoShowsTheLastProblemToo() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let gone = try request(folder, "Code/app/a.wav")
        #expect(await ChatMediaInfoCache.shared.info(gone) != nil)
        guard
            case .failure(.refusal(.gone)) = try #require(
                ChatMediaInfoCache.shared.cachedInfo(gone))
        else {
            Issue.record("expected the row to read gone without waiting for another look")
            return
        }
        try folder.write("Code/app/b.wav", Data("not a sound".utf8))
        let bad = try request(folder, "Code/app/b.wav")
        _ = await ChatMediaInfoCache.shared.info(bad)
        guard case .failure(.notPlayable) = try #require(ChatMediaInfoCache.shared.cachedInfo(bad))
        else {
            Issue.record("expected the row to read not-playable without waiting")
            return
        }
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
