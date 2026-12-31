import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// What a press on a row, a number key, or a drag on the waveform does. Each
/// test gives its own `ChatMediaPlayback`, built with an engine double, so no
/// test here plays a sound through the speakers.
@Suite("Ensemble Chat: a press on a row, a number key, or a drag on the waveform")
@MainActor
struct ChatMediaRowActionTests {
    @MainActor final class FakeEngine: ChatMediaEngine {
        var onEnd: (() -> Void)?
        var onFail: (() -> Void)?
        var onTick: ((Double) -> Void)?
        private(set) var startCount = 0
        private(set) var pauseCount = 0

        func start(from seconds: Double) -> Bool {
            startCount += 1
            onTick?(seconds)
            return true
        }
        func pause() { pauseCount += 1 }
        func stop() {}
        func seek(to seconds: Double) { onTick?(seconds) }
    }

    /// Counts the engines that `ChatMediaPlayback` asked for: a class, so a
    /// closure passed into its `init` can keep adding to the same list.
    @MainActor final class Engines {
        private(set) var all: [FakeEngine] = []
        var count: Int { all.count }
        var isEmpty: Bool { all.isEmpty }
        func make() -> FakeEngine {
            let engine = FakeEngine()
            all.append(engine)
            return engine
        }
    }

    private func makePlayback(block: @escaping @MainActor () -> VoiceSampleBlock? = { nil })
        -> (ChatMediaPlayback, Engines)
    {
        let engines = Engines()
        return (
            ChatMediaPlayback(block: block, makeEngine: { [engines] _ in engines.make() }), engines
        )
    }

    private func request(_ folder: ChatSharedTestFolder, _ path: String) throws
        -> ChatSharedFileRequest
    {
        ChatSharedFileRequest(
            file: try #require(
                ChatSharedFile(
                    path: folder.home.path(percentEncoded: false) + path, kind: .file)),
            places: folder.places(), isGranted: false)
    }

    private func key(_ path: String) -> ChatMediaKey {
        ChatMediaKey(window: UUID(), sessionID: "s", place: .row(.pending(UUID())), path: path)
    }

    @Test("A press starts the row; a second press pauses with no new engine; a third resumes")
    func toggleStartsPausesResumes() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav())
        let (playback, engines) = makePlayback()
        let request = try request(folder, "Code/app/a.wav")
        let key = key("a.wav")

        ChatMediaRowAction.toggle(request, key: key, playback: playback)
        try await until("it starts") { playback.isPlaying(key) }
        #expect(engines.count == 1)

        ChatMediaRowAction.toggle(request, key: key, playback: playback)
        #expect(playback.current?.isPlaying == false)
        #expect(engines.count == 1, "a pause must not open the file again")

        ChatMediaRowAction.toggle(request, key: key, playback: playback)
        #expect(playback.current?.isPlaying == true)
        #expect(engines.count == 1, "a resume must not open the file again")
    }

    @Test("A number key always starts from the beginning, even mid-way through")
    func playFromStartSeeksToZero() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav(seconds: 2))
        let (playback, _) = makePlayback()
        let request = try request(folder, "Code/app/a.wav")
        let key = key("a.wav")

        ChatMediaRowAction.toggle(request, key: key, playback: playback)
        try await until("it starts") { playback.isPlaying(key) }
        playback.seek(1.4)
        #expect(playback.position(of: key) == 1.4)

        ChatMediaRowAction.playFromStart(request, key: key, playback: playback)
        try await until("it is back at the start") { playback.position(of: key) == 0 }
        #expect(playback.isPlaying(key), "it must play on, not pause")
    }

    @Test("A seek on a row that is not the one playing does nothing")
    func seekIgnoresAnUnselectedRow() {
        let (playback, engines) = makePlayback()
        ChatMediaRowAction.seek(5, key: key("a.wav"), playback: playback)
        #expect(playback.current == nil)
        #expect(engines.isEmpty)
    }

    @Test("A row that Rafu Voice blocks does not start")
    func blockedRowDoesNotStart() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav())
        let (playback, engines) = makePlayback(block: { .voiceSession })
        let request = try request(folder, "Code/app/a.wav")
        // `toggle` checks the block before it ever opens the file, so nothing
        // is left to await: no engine, no Task, no open.
        ChatMediaRowAction.toggle(request, key: key("a.wav"), playback: playback)
        #expect(engines.isEmpty)
        #expect(playback.current == nil)
    }
}
