import AVFoundation
import Foundation
import RafuCore

/// The Supertonic 3 voice, as sound in memory: one `RafuMeetingsWorker
/// --mode voice` helper, started once and kept for the session. Plays
/// nothing, writes nothing, downloads nothing: the model folder is only
/// read, and only after the app's own install step proved every file of
/// `VoiceNaturalVoiceCatalog` is already there.
///
/// One piece of text (already cut to the helper's limit by
/// `VoiceSpokenText.piecesToSpeak`) is one `speak` frame; the helper
/// answers with `sound` frames (44.1 kHz Float32) and one `pieceEnd`.
/// `speak(_:piece:)` sends its pieces one at a time, in order, so the
/// helper (itself one piece at a time) never sees two in flight.
actor VoiceNaturalSpeaker: VoiceTextSpeaking {
    private let modelFolder: String
    private let voiceID: String
    private let helperURL: URL?
    private let launcher: any MeetingWorkerLaunching
    private let environment: [String: String]

    private var connection: (any MeetingWorkerConnection)?
    private var reader = VoiceWorkerFrameReader()
    private var nextID: UInt32 = 1
    private var readyWaiters: [CheckedContinuation<Void, Never>] = []

    /// A piece in flight: its id, where its sound goes, the converter that
    /// keeps the two ends of its stream click-free, and how to resume
    /// `speak(_:piece:)` once its `pieceEnd` (or the connection's end)
    /// arrives.
    private struct ActivePiece {
        let id: UInt32
        let callback: @Sendable (Data) async -> Void
        var converter: VoicePCMConverter?
        let resume: (VoiceWorkerMessage.PieceResult) -> Void
    }
    private var active: ActivePiece?

    /// True once the helper's `ready` frame for the voice part arrived.
    /// `VoiceFallbackSpeaker` reads this before every `speak`.
    private(set) var isReady = false

    init(
        modelFolder: String, voiceID: String, helperURL: URL?,
        launcher: any MeetingWorkerLaunching = MeetingWorkerProcessLauncher(),
        environment: [String: String] = MeetingWorkerProcess.helperEnvironment(
            from: ProcessInfo.processInfo.environment)
    ) {
        self.modelFolder = modelFolder
        self.voiceID = voiceID
        self.helperURL = helperURL
        self.launcher = launcher
        self.environment = environment
    }

    /// Starts the helper and waits for `ready`, or gives up at once when
    /// there is no helper in this app bundle, the request will not encode,
    /// or the process will not start. A slow load (Core ML, cold cache)
    /// still returns only when `ready` comes or the helper ends.
    func prepare() async {
        guard connection == nil, let helperURL else { return }
        let request = VoiceWorkerRequest(
            speak: VoiceWorkerSpeakRequest(modelFolder: modelFolder, voice: voiceID))
        guard var line = try? JSONEncoder().encode(request) else { return }
        line.append(0x0A)
        let spec = MeetingWorkerLaunchSpec(
            executableURL: helperURL, arguments: VoiceWorkerArguments.make(),
            environment: environment)
        guard let connection = try? launcher.launch(spec) else { return }
        self.connection = connection
        connection.send(line, droppable: false)
        Task { await self.readLoop(connection) }
        guard !isReady else { return }
        await withCheckedContinuation { readyWaiters.append($0) }
    }

    func speak(_ text: String, piece: @escaping @Sendable (Data) async -> Void) async {
        guard let connection else { return }
        for pieceText in VoiceSpokenText.piecesToSpeak(text, for: .natural) {
            guard !Task.isCancelled, isReady else { return }
            let id = nextID
            nextID += 1
            guard let frame = try? VoiceWorkerFrameReader.encode(.speak(id: id, text: pieceText))
            else { continue }
            await withCheckedContinuation { (resume: CheckedContinuation<Void, Never>) in
                active = ActivePiece(id: id, callback: piece, converter: nil) { _ in
                    resume.resume()
                }
                connection.send(frame, droppable: false)
            }
        }
    }

    private static let supertonicFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 44_100, channels: 1, interleaved: false)

    /// 44.1 kHz Float32 mono (Supertonic 3's own output) to 24 kHz PCM16
    /// mono (what `VoiceTextSpeaking` promises).
    private static func makeSoundConverter() -> VoicePCMConverter? {
        guard let input = supertonicFormat, let output = VoicePCMConverter.voiceFormat else {
            return nil
        }
        return VoicePCMConverter(from: input, to: output)
    }

    private func readLoop(_ connection: any MeetingWorkerConnection) async {
        for await bytes in connection.output {
            guard let messages = try? reader.append(bytes) else { break }
            for message in messages { await handle(message) }
        }
        isReady = false
        let activeResume = active?.resume
        active = nil
        finishReadyWaiters()
        activeResume?(.failed)
    }

    private func handle(_ message: VoiceWorkerMessage) async {
        switch message {
        case .ready(.voice, _, _):
            isReady = true
            finishReadyWaiters()
        case .sound(let id, let samples):
            guard var piece = active, piece.id == id else { return }
            let converter = piece.converter ?? Self.makeSoundConverter()
            piece.converter = converter
            active = piece
            if let buffer = converter?.convert(samples) {
                await piece.callback(VoicePCMConverter.data(buffer))
            }
        case .pieceEnd(let id, let result):
            guard let piece = active, piece.id == id else { return }
            if let buffer = piece.converter?.finish() {
                await piece.callback(VoicePCMConverter.data(buffer))
            }
            active = nil
            piece.resume(result)
        default:
            // `partUnavailable`/`memory`, and every merge-2 message: not
            // read here yet.
            break
        }
    }

    private func finishReadyWaiters() {
        let waiters = readyWaiters
        readyWaiters = []
        for waiter in waiters { waiter.resume() }
    }
}

/// Apple while the Supertonic 3 voice loads, Supertonic once it is ready.
/// The choice is made again for each `speak` call (readiness only ever
/// turns on, once, early in the session), so in the ordinary case the
/// whole of one reply hears one voice; a reply that starts before the
/// helper's `ready` and runs long enough to still be speaking after it
/// arrives is the one case that is not covered, and is accepted rather
/// than changing `VoiceTextSpeaking` to carry a reply id.
actor VoiceFallbackSpeaker: VoiceTextSpeaking {
    private let apple: any VoiceTextSpeaking
    private let natural: VoiceNaturalSpeaker

    init(apple: any VoiceTextSpeaking, natural: VoiceNaturalSpeaker) {
        self.apple = apple
        self.natural = natural
    }

    func prepare() async {
        async let appleDone: Void = apple.prepare()
        async let naturalDone: Void = natural.prepare()
        _ = await (appleDone, naturalDone)
    }

    func speak(_ text: String, piece: @escaping @Sendable (Data) async -> Void) async {
        if await natural.isReady {
            await natural.speak(text, piece: piece)
        } else {
            await apple.speak(text, piece: piece)
        }
    }
}
