import Foundation
import RafuCore
import Synchronization

@testable import RafuApp

/// Time that moves only when a test moves it.
final class VoiceStepClock: Sendable {
    private struct State {
        var now: Duration = .zero
        var sleepers: [UUID: (until: Duration, waiter: CheckedContinuation<Void, any Error>)] = [:]
    }
    private let state = Mutex(State())

    var now: Duration { state.withLock { $0.now } }

    var clock: VoiceEngineClock {
        VoiceEngineClock(now: { self.now }, sleep: { try await self.sleep(until: $0) })
    }

    func move(to time: Duration) {
        let due = state.withLock { state in
            state.now = max(state.now, time)
            let due = state.sleepers.filter { $0.value.until <= state.now }
            for id in due.keys { state.sleepers[id] = nil }
            return due.values.map(\.waiter)
        }
        for waiter in due { waiter.resume() }
    }

    private func sleep(until time: Duration) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiter in
                let isOver = state.withLock { state in
                    guard state.now < time, !Task.isCancelled else { return true }
                    state.sleepers[id] = (time, waiter)
                    return false
                }
                if isOver { waiter.resume() }
            }
        } onCancel: {
            state.withLock { $0.sleepers.removeValue(forKey: id) }?.waiter.resume(
                throwing: CancellationError())
        }
        try Task.checkCancellation()
    }
}

/// Recognition with written text. The final text comes when the frames end.
final class ScriptedHearing: VoiceUtteranceHearing {
    struct Failure: Error {}
    private struct State {
        var frames: [Int] = []
        var partial: (@Sendable (String) async -> Void)?
        var finals: [String?] = []
        var ended = 0
        var cancelled = 0
    }
    private let state = Mutex(State())
    private let problem: VoiceError?

    init(problem: VoiceError? = nil) { self.problem = problem }

    /// What the next utterances give. Nil: the recognition fails.
    func next(_ texts: String?...) { state.withLock { $0.finals += texts } }
    /// Frames of each utterance until now.
    var frames: [Int] { state.withLock { $0.frames } }
    var ended: Int { state.withLock { $0.ended } }
    var cancelled: Int { state.withLock { $0.cancelled } }
    /// The newest utterance has this text now.
    func partial(_ text: String) async { await state.withLock { $0.partial }?(text) }

    func prepare() async throws { if let problem { throw problem } }

    func hear(
        _ frames: AsyncStream<Data>, partial: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        let index = state.withLock { state in
            state.partial = partial
            state.frames.append(0)
            return state.frames.count - 1
        }
        for await _ in frames { state.withLock { $0.frames[index] += 1 } }
        if Task.isCancelled { state.withLock { $0.cancelled += 1 } }
        try Task.checkCancellation()
        let text = state.withLock { state -> String? in
            state.ended += 1
            return state.finals.isEmpty ? "" : state.finals.removeFirst()
        }
        guard let text else { throw Failure() }
        return text
    }
}

/// A voice of 100 ms for each word, all at once.
final class ScriptedSpeaker: VoiceTextSpeaking {
    private struct State {
        var sentences: [VoiceSentence] = []
        var pieces: [@Sendable (Data) async -> Void] = []
        var closes = 0
        var fills: [String] = []
    }
    private let state = Mutex(State())

    var sentences: [VoiceSentence] { state.withLock { $0.sentences } }
    var texts: [String] { sentences.map(\.text) }
    var closes: Int { state.withLock { $0.closes } }

    static func loud(milliseconds: Int) -> Data {
        Data((0..<milliseconds * 24).flatMap { _ in [UInt8(0x00), 0x20] })
    }

    /// Sound that comes after the sentence was stopped.
    func lateSound() async {
        for piece in state.withLock({ $0.pieces }) { await piece(Self.loud(milliseconds: 500)) }
    }

    /// Nil: a voice with no sounds for the wait.
    let fillSound: Data?
    var fills: [String] { state.withLock { $0.fills } }

    init(fillSound: Data? = nil) { self.fillSound = fillSound }

    func sound(of fill: VoiceFill) async -> Data? {
        state.withLock { $0.fills.append(fill.id) }
        return fillSound
    }

    func prepare() async {}

    func close() async { state.withLock { $0.closes += 1 } }

    func speak(_ sentence: VoiceSentence, piece: @escaping @Sendable (Data) async -> Void) async {
        state.withLock {
            $0.sentences.append(sentence)
            $0.pieces.append(piece)
        }
        for _ in sentence.text.split(separator: " ") { await piece(Self.loud(milliseconds: 100)) }
    }
}

/// OpenAI, as the test plays it.
final class ScriptedResponses: VoiceResponsesStreaming {
    private struct State {
        var bodies: [Data] = []
        var streams: [AsyncStream<VoiceResponsesEvent>.Continuation] = []
        var cancelled: Set<Int> = []
        var isClosed = false
    }
    private let state = Mutex(State())

    var count: Int { state.withLock { $0.bodies.count } }
    var cancelled: Set<Int> { state.withLock { $0.cancelled } }
    var isClosed: Bool { state.withLock { $0.isClosed } }

    func text(_ index: Int) -> String {
        state.withLock { String(decoding: $0.bodies[index], as: UTF8.self) }
    }

    /// Answers the newest request.
    func answer(_ events: VoiceResponsesEvent...) {
        let stream = state.withLock { $0.streams.last }
        for event in events { stream?.yield(event) }
    }

    static let usage = VoiceResponsesUsage(
        input: 1_000, cached: 900, output: 10, model: "gpt-6.1-terra")

    func call(_ name: String, id: String) {
        answer(
            .ignored("response.created"),
            .callStarted(itemID: "fc_\(id)", callID: id, name: name),
            .call(callID: id, name: name, argumentsJSON: "{}"), .completed(Self.usage))
    }

    func say(_ text: String) {
        answer(.ignored("response.created"), .textDelta(text), .completed(Self.usage))
    }

    func stream(
        _ body: Data, onEvent: @escaping @Sendable (VoiceResponsesEvent) async -> Void
    ) async {
        let (events, continuation) = AsyncStream.makeStream(of: VoiceResponsesEvent.self)
        let index = state.withLock { state in
            state.bodies.append(body)
            state.streams.append(continuation)
            return state.bodies.count - 1
        }
        for await event in events {
            await onEvent(event)
            if event.isLast { return }
        }
        state.withLock { _ = $0.cancelled.insert(index) }
    }

    func close() { state.withLock { $0.isClosed = true } }
}
