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

    @Test("Sound on only the right channel still draws a real shape")
    func loudestOfAllChannels() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.stereoRightOnly(seconds: 1))
        let peaks = try await ChatMediaWaveformReader.read(held(folder, "Code/app/a.wav"))
        #expect(peaks.contains { $0 > 0.9 })
    }

    @Test("A file that changed since the cache last read it is read again")
    func stampChangeReadsAgain() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        // Quiet at the start, loud at the end.
        let url = try folder.write(
            "Code/app/a.wav", ChatMediaFixtures.wav(amplitude: { $0 }))
        let cache = ChatMediaWaveformCache()
        let good = try request(folder, "Code/app/a.wav")
        let first = try #require(await cache.peaks(good))
        #expect(first.first! < first.last!)
        // Loud at the start, quiet at the end: the opposite shape.
        try ChatMediaFixtures.wav(amplitude: { 1 - $0 }).write(to: url)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: url.path)
        let second = try #require(await cache.peaks(good))
        #expect(second.first! > second.last!)
    }

    @Test("A file longer than ten minutes samples windows instead of every frame")
    func longFileSamplesWindows() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write(
            "Code/app/a.wav",
            ChatMediaFixtures.wav(
                seconds: ChatMediaWaveformReader.longSeconds + 5, sampleRate: 2_000))
        let peaks = try await ChatMediaWaveformReader.read(held(folder, "Code/app/a.wav"))
        #expect(peaks.count == ChatMediaWaveformReader.barCount)
        #expect(peaks.contains { $0 > 0.9 })
    }

    @Test("The oldest path leaves once the cache holds its limit")
    func lruEviction() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        let cache = ChatMediaWaveformCache()
        for index in 0...ChatMediaWaveformCache.limit {
            try folder.write("Code/app/\(index).wav", ChatMediaFixtures.wav())
            _ = await cache.peaks(try request(folder, "Code/app/\(index).wav"))
        }
        #expect(cache.cachedPeaks(try request(folder, "Code/app/0.wav").file.path) == nil)
        let last = "Code/app/\(ChatMediaWaveformCache.limit).wav"
        #expect(cache.cachedPeaks(try request(folder, last).file.path) != nil)
    }
}
