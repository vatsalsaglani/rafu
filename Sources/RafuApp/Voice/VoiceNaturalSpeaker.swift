import AVFoundation
import Foundation
import RafuCore

/// The Supertonic 3 voice, as sound in memory. It plays nothing. The helper of
/// the voice session makes the sound, one piece of text after the other, and a
/// piece comes whole or not at all. A piece that was stopped, or that a dead
/// helper did not finish, is thus never heard in part, and the Apple voice can
/// speak it.
actor VoiceNaturalSpeaker {
    typealias Health = VoiceWorkerSession.Health

    private let session: VoiceWorkerSession
    private let voiceID: String
    private let clips: VoiceEffectClips
    /// The last answer with each effect.
    private var effects: [VoiceSoundEffect: Int] = [:]

    init(session: VoiceWorkerSession, voiceID: String, clips: VoiceEffectClips = .bundled) {
        self.session = session
        self.voiceID = voiceID
        self.clips = clips
    }

    /// A helper of its own, only for the voice.
    init(
        modelFolder: String, voiceID: String, helperURL: URL?,
        launcher: any MeetingWorkerLaunching = MeetingWorkerProcessLauncher(),
        environment: [String: String] = MeetingWorkerProcess.helperEnvironment(
            from: ProcessInfo.processInfo.environment),
        onHealth: @escaping @Sendable (Health) -> Void = { _ in }
    ) {
        self.init(
            session: VoiceWorkerSession(
                request: VoiceWorkerRequest(
                    speak: VoiceWorkerSpeakRequest(modelFolder: modelFolder, voice: voiceID)),
                helperURL: helperURL, launcher: launcher, environment: environment,
                onHealth: { _, health in if let health { onHealth(health) } }),
            voiceID: voiceID)
    }

    /// The helper loaded the voice and made its first sound.
    var isReady: Bool { get async { await session.isReady(.voice) } }

    /// Starts the helper and does not wait for it.
    func start() async { await session.start() }

    /// True when the voice can speak. False when no helper loads it.
    func waitUntilReady() async -> Bool { await session.waitUntilReady(.voice) }

    /// Ends the helper, also for a recognition that shares it.
    func close() async { await session.close() }

    /// Makes the sound of `sentence` and gives it piece by piece, in order. Its
    /// effect comes with the first piece, so a voice that fails makes none.
    /// Returns the text that was not made: the helper failed or ended. It is
    /// nil after a cancel, because nobody wants that text.
    func speak(_ sentence: VoiceSentence, piece: @Sendable (Data) async -> Void) async -> String? {
        let texts = VoiceSpokenText.piecesToSpeak(sentence.text, for: .natural)
        for (index, text) in texts.enumerated() {
            let sound = await session.make(text).flatMap(Self.voiceSound)
            guard !Task.isCancelled else { return nil }
            guard let sound else { return texts[index...].joined(separator: " ") }
            if index == 0, let effect = effectSound(of: sentence) { await piece(effect) }
            if !sound.isEmpty { await piece(sound) }
        }
        return nil
    }

    /// There is one recording of each effect, so it does not come in two answers
    /// that follow each other.
    private func effectSound(of sentence: VoiceSentence) -> Data? {
        guard let effect = sentence.effect,
            effects[effect].map({ sentence.reply > $0 + 1 }) ?? true,
            let sound = clips.sound(effect, voiceID: voiceID)
        else { return nil }
        effects[effect] = sentence.reply
        return sound
    }

    /// The recording of a sound for the wait. Nil while another voice speaks: a
    /// mix of two voices is worse than silence.
    func sound(of fill: VoiceFill) async -> Data? {
        guard await isReady else { return nil }
        return clips.sound(fill, voiceID: voiceID)
    }

    /// 44.1 kHz Float32 of the model to the 24 kHz PCM16 of a session.
    private static func voiceSound(_ samples: Data) -> Data? {
        guard !samples.isEmpty else { return Data() }
        guard
            let input = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: Double(VoiceWorkerProtocol.speakSampleRate), channels: 1,
                interleaved: false),
            let output = VoicePCMConverter.voiceFormat,
            let converter = VoicePCMConverter(from: input, to: output)
        else { return nil }
        var sound = Data()
        if let buffer = converter.convert(samples) { sound += VoicePCMConverter.data(buffer) }
        if let buffer = converter.finish() { sound += VoicePCMConverter.data(buffer) }
        return sound
    }
}

/// The natural voice, with the Apple voice for all that it cannot speak:
/// while it loads, after it failed, and for the rest of a sentence in which
/// its helper ended. One reply keeps one voice: a natural voice that gets ready
/// in a reply speaks from the next one, and a failure gives the rest of the
/// reply to Apple.
actor VoiceFallbackSpeaker: VoiceTextSpeaking {
    private let apple: any VoiceTextSpeaking
    private let natural: VoiceNaturalSpeaker
    private var choice: (reply: Int, isNatural: Bool)?

    init(apple: any VoiceTextSpeaking, natural: VoiceNaturalSpeaker) {
        self.apple = apple
        self.natural = natural
    }

    /// Waits for Apple only. The natural voice loads beside it.
    func prepare() async {
        await natural.start()
        await apple.prepare()
    }

    func speak(_ sentence: VoiceSentence, piece: @escaping @Sendable (Data) async -> Void) async {
        if choice?.reply != sentence.reply {
            choice = (sentence.reply, await natural.isReady)
        }
        guard choice?.isNatural == true else { return await apple.speak(sentence, piece: piece) }
        guard let rest = await natural.speak(sentence, piece: piece) else { return }
        choice = (sentence.reply, false)
        await apple.speak(VoiceSentence(rest, reply: sentence.reply), piece: piece)
    }

    func sound(of fill: VoiceFill) async -> Data? { await natural.sound(of: fill) }

    func close() async {
        await natural.close()
        await apple.close()
    }
}
