import Testing

@testable import RafuApp

/// The other direction of the one-sound rule: `ChatMediaPlaybackTests` proves
/// that starting a sound of the chat stops a voice sample of Settings; this
/// proves that playing a voice sample stops a sound of the chat. No test here
/// plays a real recording.
@Suite("Voice samples stop a sound or a video of the chat")
@MainActor
struct ChatMediaStopsVoiceSamplePlayerTests {
    final class FakeSound: VoiceSampleSound {
        var onEnd: (() -> Void)?
        func start() -> Bool { true }
        func stop() {}
    }

    @Test("Playing a voice sample of this Mac stops a sound or a video of the chat")
    func playingASampleStopsChatMedia() {
        var stopped = 0
        let player = VoiceSamplePlayer(
            block: { nil }, isVoiceOverOn: { false }, makeSound: { _ in FakeSound() },
            makeMacSound: { _ in FakeSound() }, stopMediaPlayback: { stopped += 1 })
        player.selected(macVoice: "")
        #expect(stopped == 1)
    }

    @Test("Pausing a voice sample does not stop the chat again")
    func stoppingDoesNotCallItAgain() {
        var stopped = 0
        let player = VoiceSamplePlayer(
            block: { nil }, isVoiceOverOn: { false }, makeSound: { _ in FakeSound() },
            makeMacSound: { _ in FakeSound() }, stopMediaPlayback: { stopped += 1 })
        player.selected(macVoice: "")
        player.stop()
        #expect(stopped == 1)
    }
}
