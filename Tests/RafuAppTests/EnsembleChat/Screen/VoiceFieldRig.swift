import Foundation
import RafuCore

@testable import RafuApp

/// A voice session with fakes for the message field: no key, no microphone, no
/// network, no Confirm sheet.
@MainActor
final class VoiceFieldRig {
    let transport = ScriptedLiveTransport()
    let audio = FakeVoiceAudio()
    let confirm = ConfirmProbe()
    let clock = VoiceManualClock()
    let voice: VoiceSession
    /// The Ensemble of the window in front.
    var target: VoiceTarget? {
        get { box.target }
        set { box.target = newValue }
    }
    private let box = Box()
    private let suite = TestDefaultsSuite.name("dev.rafu.voice-field-tests")

    private final class Box { var target: VoiceTarget? }

    init(key: String? = "test-key", isMeeting: Bool = false) {
        let (transport, audio, clock, box) = (transport, audio, clock, box)
        var dependencies = VoiceSession.Dependencies(
            makeTransport: { _ in transport },
            openAIKey: {
                guard let key else { throw VoiceError.noOpenAIKey }
                return key
            },
            requestMicrophone: { true }, makeAudio: { (audio, audio) },
            preferences: VoicePreferences(suiteName: suite), costSuiteName: suite)
        dependencies.target = { box.target }
        dependencies.workspaces = { [] }
        dependencies.runsClock = false
        dependencies.startTimeout = TestPolling.deadline
        dependencies.closeTimeout = TestPolling.deadline
        dependencies.presentConfirm = confirm.presenter
        dependencies.now = { clock.now }
        dependencies.meetingBlocksVoice = { isMeeting }
        voice = VoiceSession(dependencies: dependencies)
    }

    deinit { TestDefaultsSuite.remove(suite) }

    /// The user speaks, and the backend starts a turn.
    func turn() async throws {
        let turn = voice.composeTurn
        for _ in 0..<VoiceAudioFormat.localSpeechFrames {
            audio.push(Self.loud(VoiceAudioFormat.inputFrameBytes))
        }
        try await until("speech") { voice.hasSpokenSinceTurn }
        startTurn("del_\(turn)")
        try await until("turn") { voice.composeTurn == turn + 1 }
    }

    /// The backend starts a turn and the user said nothing, as after an update
    /// that Rafu speaks.
    func turnWithNoSpeech() async throws {
        let count = voice.timeline.events.count
        startTurn("del_update")
        try await until("turn") { voice.timeline.events.count > count }
    }

    private func startTurn(_ id: String) {
        transport.push(
            #"{"type":"session.delegation.created","delegation":{"id":"\#(id)","target":"responses"}}"#
        )
    }

    func hear(_ text: String) async throws { try await caption("input", text) }

    func say(_ text: String) async throws {
        transport.push(
            #"{"type":"session.output_audio.delta","delta":"\#(Self.loud(4_800).base64EncodedString())"}"#
        )
        try await until("speaking") { voice.blobState == .speaking }
        try await caption("output", text)
    }

    private func caption(_ side: String, _ text: String) async throws {
        transport.push(#"{"type":"session.\#(side)_transcript.delta","delta":"\#(text)"}"#)
        try await until("caption") { voice.liveCaption?.text.hasSuffix(text) == true }
    }

    func raiseInput() async throws {
        for _ in 0..<3 { audio.push(Self.loud(VoiceAudioFormat.inputFrameBytes)) }
        try await until("level") { voice.inputLevel > 0 }
    }

    private static func loud(_ bytes: Int) -> Data {
        var data = Data()
        for _ in 0..<(bytes / 2) { data.append(contentsOf: [0x00, 0x10]) }
        return data
    }
}
