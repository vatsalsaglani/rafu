import Foundation
import RafuCore

/// The one helper process of a voice session: `RafuMeetingsWorker --mode voice`.
/// It speaks (`VoiceNaturalSpeaker`), hears (`VoiceNemotronHearing`), or does
/// both. It gets its model folders, text and sound, and it gives back sound and
/// text; it downloads nothing and writes nothing.
///
/// The task that reads the helper holds this actor only for each block, and
/// `close` or the end of the actor closes the helper's input. The helper then
/// ends, and macOS gets its memory back.
actor VoiceWorkerSession {
    typealias Part = VoiceWorkerMessage.Part

    /// What Settings ▸ Voice says about a part of the last session.
    enum Health: Equatable, Sendable {
        /// The helper loads. After an update of Rafu this takes some seconds.
        case preparing
        case ready
        /// The helper ended two times, or it could not load this part: Apple
        /// speaks or hears for the rest of the session.
        case stopped
    }

    /// What the helper says about one utterance. The stream ends with the final
    /// text, or without it when the helper cannot hear the utterance.
    enum Heard: Equatable, Sendable {
        case partial(String)
        case final(String)
    }

    /// The first start, and one more after a failure.
    private static let maximumStarts = 2
    /// A helper that is in a long load reads the end of its input late.
    private static let closeLimit: Duration = .seconds(10)

    private let request: VoiceWorkerRequest
    private let parts: [Part]
    private let helperURL: URL?
    private let launcher: any MeetingWorkerLaunching
    private let environment: [String: String]
    private let onHealth: @Sendable (Part, Health?) -> Void

    private var connection: (any MeetingWorkerConnection)?
    private var reader = VoiceWorkerFrameReader()
    private var starts = 0
    private var isClosed = false
    /// The parts that loaded and made one try.
    private var ready: Set<Part> = []
    private var unavailable: Set<Part> = []
    private var readyWaiters: [(part: Part, waiter: CheckedContinuation<Void, Never>)] = []

    private struct Piece {
        var samples = Data()
        /// 44.1 kHz Float32, or nil when the piece was not made.
        let done: CheckedContinuation<Data?, Never>
    }
    /// Each call waits under its own id, so no call can take the answer or the
    /// place of another one.
    private var pieces: [UInt32: Piece] = [:]
    private var utterances: [UInt32: AsyncStream<Heard>.Continuation] = [:]
    private var lastID: UInt32 = 0

    /// - Parameter onHealth: gets nil for a part that worked until the end of the
    ///   session.
    init(
        request: VoiceWorkerRequest, helperURL: URL?,
        launcher: any MeetingWorkerLaunching = MeetingWorkerProcessLauncher(),
        environment: [String: String] = MeetingWorkerProcess.helperEnvironment(
            from: ProcessInfo.processInfo.environment),
        onHealth: @escaping @Sendable (Part, Health?) -> Void = { _, _ in }
    ) {
        self.request = request
        parts = (request.hear == nil ? [] : [.ears]) + (request.speak == nil ? [] : [.voice])
        self.helperURL = helperURL
        self.launcher = launcher
        self.environment = environment
        self.onHealth = onHealth
    }

    deinit { connection?.closeInput() }

    // MARK: Start and end

    /// Starts the helper and does not wait for it.
    func start() {
        guard !isClosed, connection == nil, starts < Self.maximumStarts, let helperURL,
            var line = try? JSONEncoder().encode(request)
        else { return }
        line.append(0x0A)
        starts += 1
        let spec = MeetingWorkerLaunchSpec(
            executableURL: helperURL, arguments: VoiceWorkerArguments.make(),
            environment: environment)
        guard let connection = try? launcher.launch(spec) else { return tellHealth(.stopped) }
        self.connection = connection
        reader = VoiceWorkerFrameReader()
        unavailable = []
        tellHealth(.preparing)
        connection.send(line, droppable: false)
        Task { [weak self] in
            for await bytes in connection.output {
                guard await self?.read(bytes) == true else { break }
            }
            await self?.ended()
        }
    }

    func isReady(_ part: Part) -> Bool { ready.contains(part) }

    /// True when the part can work. False when no helper loads it.
    func waitUntilReady(_ part: Part) async -> Bool {
        if !ready.contains(part), !unavailable.contains(part), connection != nil {
            await withCheckedContinuation { readyWaiters.append((part, $0)) }
        }
        return ready.contains(part)
    }

    /// Ends the helper and each call that waits. Nothing starts after it.
    func close() {
        guard !isClosed else { return }
        isClosed = true
        if let connection {
            connection.closeInput()
            Task.detached {
                try? await Task.sleep(for: Self.closeLimit)
                connection.terminate()
            }
        }
        if connection != nil {
            for part in parts where !unavailable.contains(part) { onHealth(part, nil) }
        }
        connection = nil
        releaseWork()
        releaseWaiters(parts)
    }

    private func ended() {
        guard !isClosed else { return }
        // After a bad frame the helper still runs.
        connection?.terminate()
        connection = nil
        if starts < Self.maximumStarts { start() } else { tellHealth(.stopped) }
        releaseWork()
        // Else they wait for the second helper.
        if connection == nil { releaseWaiters(parts) }
    }

    /// No part can work now, and nobody waits for an answer that cannot come.
    private func releaseWork() {
        ready = []
        for piece in pieces.values { piece.done.resume(returning: nil) }
        pieces = [:]
        for utterance in utterances.values { utterance.finish() }
        utterances = [:]
    }

    private func releaseWaiters(_ parts: [Part]) {
        let due = readyWaiters.filter { parts.contains($0.part) }
        readyWaiters.removeAll { parts.contains($0.part) }
        for (_, waiter) in due { waiter.resume() }
    }

    private func tellHealth(_ health: Health) {
        for part in parts { onHealth(part, health) }
    }

    // MARK: To the helper

    private func send(_ message: VoiceWorkerMessage) {
        guard let frame = try? VoiceWorkerFrameReader.encode(message) else { return }
        connection?.send(frame, droppable: false)
    }

    private func newID() -> UInt32 {
        lastID &+= 1
        return lastID
    }

    /// Makes the sound of one piece of text: 44.1 kHz Float32. The helper makes
    /// the whole piece before it sends the first sound, so this gives a piece out
    /// whole or not at all. Nil after a cancel too.
    func make(_ text: String) async -> Data? {
        let id = newID()
        guard text.count <= VoiceWorkerProtocol.maximumSpeakCharacters else { return nil }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { done in
                // The cancel below runs on this actor too, so it comes before
                // this look or after the frame went out, never in between.
                guard ready.contains(.voice), !Task.isCancelled else {
                    return done.resume(returning: nil)
                }
                pieces[id] = Piece(done: done)
                send(.speak(id: id, text: text))
            }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    /// The call returns at once. The helper cannot stop in a piece: it ends the
    /// one that runs, and its sound finds nobody here.
    private func cancel(_ id: UInt32) {
        guard let piece = pieces.removeValue(forKey: id) else { return }
        send(.cancelSpeak(id: id))
        piece.done.resume(returning: nil)
    }

    /// Opens one utterance, or nil when the helper cannot hear now.
    func openUtterance() -> (id: UInt32, heard: AsyncStream<Heard>)? {
        guard ready.contains(.ears) else { return nil }
        let id = newID()
        let (heard, continuation) = AsyncStream.makeStream(of: Heard.self)
        utterances[id] = continuation
        send(.openUtterance(id: id))
        return (id, heard)
    }

    /// 16 kHz mono PCM16. It is never dropped: a lost frame is a lost word.
    func hear(_ sound: Data, in id: UInt32) {
        guard utterances[id] != nil else { return }
        let size = VoiceWorkerProtocol.maximumHearFrameSamples * 2
        for start in stride(from: 0, to: sound.count, by: size) {
            send(.utteranceSound(id: id, samples: Data(sound.dropFirst(start).prefix(size))))
        }
    }

    /// No more sound: the final text comes.
    func finishUtterance(_ id: UInt32) {
        if utterances[id] != nil { send(.finishUtterance(id: id)) }
    }

    /// Nobody wants the text. It does nothing after the end of the utterance.
    func dropUtterance(_ id: UInt32) {
        guard let utterance = utterances.removeValue(forKey: id) else { return }
        send(.dropUtterance(id: id))
        utterance.finish()
    }

    // MARK: From the helper

    /// False when the helper sent something that is no frame.
    private func read(_ bytes: Data) -> Bool {
        guard !isClosed, let messages = try? reader.append(bytes) else { return false }
        for message in messages {
            switch message {
            case .ready(let part, _, _):
                ready.insert(part)
                onHealth(part, .ready)
                releaseWaiters([part])
            case .partUnavailable(let part, _):
                ready.remove(part)
                unavailable.insert(part)
                onHealth(part, .stopped)
                releaseWaiters([part])
            case .sound(let id, let samples):
                pieces[id]?.samples.append(samples)
            case .pieceEnd(let id, let result):
                guard let piece = pieces.removeValue(forKey: id) else { break }
                piece.done.resume(returning: result == .made ? piece.samples : nil)
            case .partialText(let id, let text):
                utterances[id]?.yield(.partial(text))
            case .finalText(let id, let text):
                let utterance = utterances.removeValue(forKey: id)
                utterance?.yield(.final(text))
                utterance?.finish()
            case .utteranceFailed(let id, _):
                utterances.removeValue(forKey: id)?.finish()
            default:
                break
            }
        }
        return true
    }
}
