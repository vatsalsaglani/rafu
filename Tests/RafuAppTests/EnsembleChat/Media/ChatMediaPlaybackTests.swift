import Foundation
import Observation
import RafuCore
import Testing

@testable import RafuApp

/// One owner for the app's sound and video; no test plays through the
/// speakers.
@Suite("Ensemble Chat: the one sound or video that plays")
@MainActor
struct ChatMediaPlaybackTests {
    @MainActor @Observable
    final class Block {
        var value: VoiceSampleBlock?
    }

    @MainActor final class FakeEngine: ChatMediaEngine {
        var onEnd: (() -> Void)?
        var onFail: (() -> Void)?
        var onTick: ((Double) -> Void)?
        private(set) var startCount = 0
        private(set) var pauseCount = 0
        private(set) var stopCount = 0
        private(set) var seeks: [Double] = []
        var startSucceeds = true

        func start(from seconds: Double) -> Bool {
            startCount += 1
            onTick?(seconds)
            return startSucceeds
        }
        func pause() { pauseCount += 1 }
        func stop() { stopCount += 1 }
        func seek(to seconds: Double) {
            seeks.append(seconds)
            onTick?(seconds)
        }
    }

    @MainActor final class Rig {
        let block = Block()
        private(set) var engines: [FakeEngine] = []
        private(set) var sampleStops = 0
        var playback: ChatMediaPlayback!

        init() {
            playback = ChatMediaPlayback(
                block: { [block] in block.value },
                makeEngine: { [unowned self] _ in
                    let engine = FakeEngine()
                    engines.append(engine)
                    return engine
                }, stopSamplePlayer: { [unowned self] in sampleStops += 1 })
        }
    }

    private func key(_ path: String, window: UUID = UUID()) -> ChatMediaKey {
        ChatMediaKey(window: window, sessionID: "s", place: .row(.pending(UUID())), path: path)
    }

    private func held(_ folder: ChatSharedTestFolder, _ path: String) throws
        -> ChatMediaSource.Held
    {
        try ChatMediaSource.asset(
            ChatSharedFileRequest(
                file: try #require(
                    ChatSharedFile(
                        path: folder.home.path(percentEncoded: false) + path,
                        kind: .file)),
                places: folder.places(), isGranted: false))
    }

    @Test("A start plays, a second press pauses, and a third resumes from the same place")
    func toggles() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav())
        let rig = Rig()
        let key = key("a.wav")
        let held = try held(folder, "Code/app/a.wav")
        rig.playback.toggle(key, held: held, length: 11)
        #expect(rig.playback.isPlaying(key) && rig.engines.count == 1)
        rig.playback.toggle(key, held: held, length: 11)
        #expect(!rig.playback.isPlaying(key) && rig.engines[0].pauseCount == 1)
        rig.playback.toggle(key, held: held, length: 11)
        #expect(rig.playback.isPlaying(key) && rig.engines[0].startCount == 2)
    }

    @Test("Only one sound plays: starting a second stops the first")
    func oneAtATime() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav())
        try folder.write("Code/app/b.wav", ChatMediaFixtures.wav())
        let rig = Rig()
        let keyA = key("a.wav")
        let keyB = key("b.wav")
        rig.playback.toggle(keyA, held: try held(folder, "Code/app/a.wav"), length: 5)
        rig.playback.toggle(keyB, held: try held(folder, "Code/app/b.wav"), length: 5)
        #expect(rig.engines[0].stopCount == 1)
        #expect(!rig.playback.isPlaying(keyA) && rig.playback.isPlaying(keyB))
    }

    @Test("A start stops the voice samples of Settings")
    func stopsSamplePlayer() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav())
        let rig = Rig()
        rig.playback.toggle(key("a.wav"), held: try held(folder, "Code/app/a.wav"), length: 5)
        #expect(rig.sampleStops == 1)
    }

    @Test(
        "A voice session or a meeting stops it, and nothing starts while it holds",
        arguments: [VoiceSampleBlock.voiceSession, .meeting])
    func blocked(_ block: VoiceSampleBlock) async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav())
        let rig = Rig()
        let key = key("a.wav")
        rig.playback.toggle(key, held: try held(folder, "Code/app/a.wav"), length: 5)
        #expect(rig.playback.isPlaying(key))
        rig.block.value = block
        try await until("stopped") { rig.playback.current == nil }
        rig.playback.toggle(key, held: try held(folder, "Code/app/a.wav"), length: 5)
        #expect(!rig.playback.isPlaying(key))
        rig.block.value = nil
        rig.playback.toggle(key, held: try held(folder, "Code/app/a.wav"), length: 5)
        #expect(rig.playback.isPlaying(key))
    }

    @Test("The end of the file resets the position")
    func endsResetPosition() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav())
        let rig = Rig()
        let key = key("a.wav")
        rig.playback.toggle(key, held: try held(folder, "Code/app/a.wav"), length: 5)
        rig.playback.seek(4)
        rig.engines[0].onEnd?()
        #expect(rig.playback.current == nil)
        #expect(rig.playback.position(of: key) == 0)
    }

    @Test("A kept position comes back the next time, until the window or the file releases it")
    func releases() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav())
        let rig = Rig()
        let window = UUID()
        let key = key("a.wav", window: window)
        rig.playback.toggle(key, held: try held(folder, "Code/app/a.wav"), length: 5)
        rig.playback.seek(3)
        rig.playback.toggle(key, held: try held(folder, "Code/app/a.wav"), length: 5)
        #expect(rig.playback.position(of: key) == 3)
        rig.playback.toggle(key, held: try held(folder, "Code/app/a.wav"), length: 5)
        rig.playback.release(window: window)
        #expect(rig.playback.current == nil)
        #expect(rig.playback.position(of: key) == 3)
        rig.playback.forgetPosition(of: key)
        #expect(rig.playback.position(of: key) == 0)
    }

    @Test("A failure while it plays stops it and marks it failed, until the next toggle")
    func failure() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav())
        let rig = Rig()
        let key = key("a.wav")
        rig.playback.toggle(key, held: try held(folder, "Code/app/a.wav"), length: 5)
        rig.engines[0].onFail?()
        #expect(rig.playback.current == nil && rig.playback.failed == key)
        #expect(rig.engines[0].stopCount == 1)
        rig.playback.toggle(key, held: try held(folder, "Code/app/a.wav"), length: 5)
        #expect(rig.playback.failed == nil && rig.playback.isPlaying(key))
    }

    @MainActor final class Counts {
        var isPlayingChanges = 0
        var positionChanges = 0
        var keptPositionChanges = 0
    }

    @Test("A tick changes the position only; a row that asks only isPlaying is not renotified")
    func tickDoesNotNotifyIsPlaying() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav())
        let rig = Rig()
        let key = key("a.wav")
        rig.playback.toggle(key, held: try held(folder, "Code/app/a.wav"), length: 5)
        let counts = Counts()
        withObservationTracking {
            _ = rig.playback.isPlaying(key)
        } onChange: {
            Task { @MainActor in counts.isPlayingChanges += 1 }
        }
        withObservationTracking {
            _ = rig.playback.position(of: key)
        } onChange: {
            Task { @MainActor in counts.positionChanges += 1 }
        }
        rig.engines[0].onTick?(1)
        rig.engines[0].onTick?(2)
        try await until("position changed") { counts.positionChanges == 1 }
        #expect(counts.isPlayingChanges == 0)
        rig.playback.pause()
        try await until("isPlaying changed") { counts.isPlayingChanges == 1 }
    }

    @Test(
        "A tick never renotifies a row that reads only the kept position of a file it does not play"
    )
    func tickDoesNotNotifyKeptPosition() async throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav())
        let rig = Rig()
        let playing = key("a.wav")
        let other = ChatMediaKey(
            window: UUID(), sessionID: "s", place: .row(.event(.init(sessionID: "s", line: 9))),
            path: "b.wav")
        rig.playback.toggle(playing, held: try held(folder, "Code/app/a.wav"), length: 5)
        let counts = Counts()
        withObservationTracking {
            _ = rig.playback.position(of: playing)
        } onChange: {
            Task { @MainActor in counts.positionChanges += 1 }
        }
        withObservationTracking {
            _ = rig.playback.keptPosition(of: other)
        } onChange: {
            Task { @MainActor in counts.keptPositionChanges += 1 }
        }
        rig.engines[0].onTick?(1)
        try await until("position changed") { counts.positionChanges == 1 }
        #expect(counts.keptPositionChanges == 0)
    }

    @Test("Another conversation releases the file that was playing")
    func releasesConversation() throws {
        let folder = try ChatSharedTestFolder()
        defer { folder.remove() }
        try folder.write("Code/app/a.wav", ChatMediaFixtures.wav())
        let rig = Rig()
        let key = key("a.wav")
        rig.playback.toggle(key, held: try held(folder, "Code/app/a.wav"), length: 5)
        rig.playback.release(conversation: "other")
        #expect(rig.playback.isPlaying(key))
        rig.playback.release(conversation: "s")
        #expect(rig.playback.current == nil)
    }
}
