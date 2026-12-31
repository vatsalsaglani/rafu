import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Ensemble Chat: the shape of a sound, read one time and kept")
@MainActor
struct ChatMediaWaveformCacheTests {
    private func request(_ folder: ChatSharedTestFolder, _ path: String) throws
        -> ChatSharedFileRequest
    {
        ChatSharedFileRequest(
            file: try #require(
                ChatSharedFile(
                    path: folder.home.path(percentEncoded: false) + path, kind: .file)),
            places: folder.places(), isGranted: false)
    }

    private func held(_ folder: ChatSharedTestFolder, _ path: String) throws
        -> ChatMediaSource.Held
    {
        try ChatMediaSource.asset(try request(folder, path))
    }

    @Test("A sound gives one bar for each part of its length, scaled to the loudest")
    func readsBars() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav(seconds: 1))
        let peaks = try await ChatMediaWaveformReader.read(held(folder, "Code/app/a.wav"))
        #expect(peaks.count == ChatMediaWaveformReader.barCount)
        #expect(peaks.allSatisfy { $0 >= 0.06 && $0 <= 1 })
        #expect(peaks.contains { $0 > 0.9 })
    }

    @Test("The cache keeps the bars for the next ask, and nil for a file it could not read")
    func cacheKeepsAndFailsQuietly() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav())
        try folder.write("Code/app/b.wav", Data("not a sound".utf8))
        let cache = ChatMediaWaveformCache()
        let good = try request(folder, "Code/app/a.wav")
        #expect(cache.cachedPeaks(good.file.path) == nil)
        let peaks = try #require(await cache.peaks(good))
        #expect(cache.cachedPeaks(good.file.path) == peaks)

        let bad = try request(folder, "Code/app/b.wav")
        #expect(await cache.peaks(bad) == nil)
        #expect(cache.cachedPeaks(bad.file.path) == nil)
    }

    @Test("A path that already refuses gives no bars")
    func refusalGivesNoBars() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Pictures/a.wav", ChatMediaFixtures.wav())
        let request = try request(folder, "Pictures/a.wav")
        #expect(request.refusal == .needsClick)
        #expect(await ChatMediaWaveformCache.shared.peaks(request) == nil)
    }
}
