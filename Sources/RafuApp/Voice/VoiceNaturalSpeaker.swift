import AVFoundation
import Foundation
import RafuCore

/// The Supertonic 3 voice, as sound in memory: one `RafuMeetingsWorker
/// --mode voice` helper for one session. It plays nothing, writes nothing and
/// downloads nothing: the helper reads only the model folder, after the
/// installer has checked each file.
///
/// One piece of text is one `speak` frame. The helper makes the whole piece
/// before it sends the first sound, so this actor also gives a piece out whole
/// or not at all. A piece that was stopped, or that a dead helper did not
/// finish, is thus never heard in part, and the Apple voice can speak it.
///
/// The task that reads the helper holds this actor only for each block, and
/// `close` or the end of the actor closes the helper's input. The helper then
/// ends, and macOS gets its memory back.
actor VoiceNaturalSpeaker {
    /// What Settings ▸ Voice says about the voice of the last session.
    enum Health: Equatable, Sendable {
        /// The helper loads. After an update of Rafu this takes some seconds.
        case preparing
        case ready
        /// The helper ended two times: Apple speaks for the rest of the session.
        case stopped
    }

    /// The first start, and one more after a failure.
    private static let maximumStarts = 2
    /// A helper that is in a long load reads the end of its input late.
    private static let closeLimit: Duration = .seconds(10)

    private let modelFolder: String
    private let voiceID: String
    private let helperURL: URL?
    private let launcher: any MeetingWorkerLaunching
    private let environment: [String: String]
    private let onHealth: @Sendable (Health) -> Void
    private let clips: VoiceEffectClips
    /// The last answer with each effect.
    private var effects: [VoiceSoundEffect: Int] = [:]

    private var connection: (any MeetingWorkerConnection)?
    private var reader = VoiceWorkerFrameReader()
    private var starts = 0
    private var isClosed = false
    private var readyWaiters: [CheckedContinuation<Void, Never>] = []

    private struct Piece {
        var samples = Data()
        /// 24 kHz PCM16, or nil when the piece was not made.
        let done: CheckedContinuation<Data?, Never>
    }
    /// Each call waits under its own id, so no call can take the answer or the
    /// place of another one.
    private var pieces: [UInt32: Piece] = [:]
    private var lastID: UInt32 = 0

    /// The helper loaded the voice and made its first sound.
    private(set) var isReady = false

    init(
        modelFolder: String, voiceID: String, helperURL: URL?,
        launcher: any MeetingWorkerLaunching = MeetingWorkerProcessLauncher(),
        environment: [String: String] = MeetingWorkerProcess.helperEnvironment(
            from: ProcessInfo.processInfo.environment),
        clips: VoiceEffectClips = .bundled,
        onHealth: @escaping @Sendable (Health) -> Void = { _ in }
    ) {
        self.clips = clips
        self.modelFolder = modelFolder
        self.voiceID = voiceID
        self.helperURL = helperURL
        self.launcher = launcher
        self.environment = environment
        self.onHealth = onHealth
    }

    deinit { connection?.closeInput() }

    /// Starts the helper and does not wait for it.
    func start() {
        guard !isClosed, connection == nil, starts < Self.maximumStarts, let helperURL else {
            return
        }
        let request = VoiceWorkerRequest(
            speak: VoiceWorkerSpeakRequest(modelFolder: modelFolder, voice: voiceID))
        guard var line = try? JSONEncoder().encode(request) else { return }
        line.append(0x0A)
        starts = starts + 1
        let spec = MeetingWorkerLaunchSpec(
            executableURL: helperURL, arguments: VoiceWorkerArguments.make(),
            environment: environment)
        guard let connection = try? launcher.launch(spec) else { return onHealth(.stopped) }
        self.connection = connection
        reader = VoiceWorkerFrameReader()
        onHealth(.preparing)
        connection.send(line, droppable: false)
        Task { [weak self] in
            for await bytes in connection.output {
                guard await self?.read(bytes) == true else { break }
            }
            await self?.ended()
        }
    }

    /// True when the voice can speak. False when no helper loads it.
    func waitUntilReady() async -> Bool {
        if !isReady, connection != nil {
            await withCheckedContinuation { readyWaiters.append($0) }
        }
        return isReady
    }

    /// Ends the helper and each call that waits. Nothing starts after it.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        isReady = false
        if let connection {
            connection.closeInput()
            Task.detached {
                try? await Task.sleep(for: Self.closeLimit)
                connection.terminate()
            }
        }
        connection = nil
        releaseAll()
    }

    /// Makes the sound of `sentence` and gives it piece by piece, in order. Its
    /// effect comes with the first piece, so a voice that fails makes none.
    /// Returns the text that was not made: the helper failed or ended. It is
    /// nil after a cancel, because nobody wants that text.
    func speak(_ sentence: VoiceSentence, piece: @Sendable (Data) async -> Void) async -> String? {
        let texts = VoiceSpokenText.piecesToSpeak(sentence.text, for: .natural)
        for (index, text) in texts.enumerated() {
            let sound = await make(text)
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

    private func make(_ text: String) async -> Data? {
        lastID &+= 1
        let id = lastID
        guard let frame = try? VoiceWorkerFrameReader.encode(.speak(id: id, text: text)) else {
            return nil
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                // The cancel below runs on this actor too, so it comes before
                // this look or after the frame went out, never in between.
                guard isReady, let connection, !Task.isCancelled else {
                    return done.resume(returning: nil)
                }
                pieces[id] = Piece(done: done)
                connection.send(frame, droppable: false)
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    /// The call returns at once. The helper cannot stop in a piece: it ends the
    /// one that runs, and its sound finds nobody here.
    private func cancel(_ id: UInt32) {
        guard let piece = pieces.removeValue(forKey: id) else { return }
        if let frame = try? VoiceWorkerFrameReader.encode(.cancelSpeak(id: id)) {
            connection?.send(frame, droppable: false)
        }
        piece.done.resume(returning: nil)
    }

    // MARK: From the helper

    /// False when the helper sent something that is no frame.
    private func read(_ bytes: Data) -> Bool {
        guard !isClosed, let messages = try? reader.append(bytes) else { return false }
        for message in messages {
            switch message {
            case .ready(.voice, _, _):
                isReady = true
                onHealth(.ready)
                releaseWaiters()
            case .sound(let id, let samples):
                pieces[id]?.samples.append(samples)
            case .pieceEnd(let id, let result):
                guard let piece = pieces.removeValue(forKey: id) else { break }
                piece.done.resume(
                    returning: result == .made ? Self.voiceSound(piece.samples) : nil)
            default:
                break
            }
        }
        return true
    }

    private func ended() {
        guard !isClosed else { return }
        // After a bad frame the helper still runs.
        connection?.terminate()
        connection = nil
        isReady = false
        if starts < Self.maximumStarts { start() } else { onHealth(.stopped) }
        for piece in pieces.values { piece.done.resume(returning: nil) }
        pieces = [:]
        // Else they wait for the second helper.
        if connection == nil { releaseWaiters() }
    }

    private func releaseAll() {
        for piece in pieces.values { piece.done.resume(returning: nil) }
        pieces = [:]
        releaseWaiters()
    }

    private func releaseWaiters() {
        let waiters = readyWaiters
        readyWaiters = []
        for waiter in waiters { waiter.resume() }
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

    func close() async {
        await natural.close()
        await apple.close()
    }
}
