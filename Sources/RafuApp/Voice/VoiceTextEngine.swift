import Foundation
import RafuCore

/// The engine of this Mac: a speech recognition of this Mac, a text model of
/// OpenAI and a voice of this Mac, with the events of GPT-Live. No sound leaves the Mac.
///
/// The rules are in `VoiceTextTurnMachine`; this actor gives it the events with
/// their time and does what it says. All state is here, and each event is done
/// to its end before the next one: no `await` in between, so a stop is complete
/// at once and nothing of an old turn can follow it. The slow work runs in one
/// task for each utterance, request and sentence, and `end` cancels them all.
/// Nothing here writes a log.
actor VoiceTextEngine: VoiceEngine {
    /// The frames of the last 400 ms, for the start of a word.
    private static let earlierFrames =
        Int(VoiceTextTurnMachine.earlierFrames / .milliseconds(20))
    /// Sound is made this far ahead: about 0.5 MB, also for a long answer.
    private static let soundAhead: Duration = .seconds(10)
    /// 60 s of frames, if the recognition does not keep up.
    private static let bufferedFrames = 3_000

    private struct Hearing {
        let frames: AsyncStream<Data>.Continuation
        let task: Task<Void, Never>
        var heard = VoiceHeard(recognizer: .none)
        var isFinished = false
        /// The recognition ended by itself, before the pause.
        var didEnd = false
    }

    /// Without a limit: a dropped event could be a tool call. The answers have
    /// a limit of their own (4 MiB each), and the sound comes at real speed.
    nonisolated let events: AsyncStream<VoiceLiveServerEvent>
    private nonisolated let continuation: AsyncStream<VoiceLiveServerEvent>.Continuation
    private nonisolated let services: VoiceTextEngineServices
    private let context: VoiceEngineContext

    private var machine = VoiceTextTurnMachine()
    private var pacer = VoiceSpeechPacer()
    private var request: VoiceResponsesRequest?
    private var isClosed = false

    private var isMicrophoneOpen = false
    private var microphoneMode = VoiceMicMode.latched
    private var recentFrames: [Data] = []

    private var hearings: [Int: Hearing] = [:]
    private var requests: [Int: Task<Void, Never>] = [:]
    /// Sentences with no sound yet.
    private var texts: [(id: Int, sentence: VoiceSentence)] = []
    /// The effect of the next sentence.
    private var nextEffect: VoiceSoundEffect?
    private var synthesis: (id: Int, task: Task<Void, Never>)?
    /// The recordings that are read now.
    private var fills: [Int: Task<Void, Never>] = [:]
    private var warmUp: Task<Void, Never>?
    private var timer: (at: Duration, task: Task<Void, Never>)?

    private var queue: [VoiceTextTurnMachine.Event] = []
    private var isWorking = false

    init(context: VoiceEngineContext, services: VoiceTextEngineServices) {
        self.context = context
        self.services = services
        (events, continuation) = AsyncStream.makeStream(of: VoiceLiveServerEvent.self)
        machine.playsEffects = services.hasSoundEffects
        machine.fills = services.fills
        machine.turnsWithoutFills = services.turnsWithoutFills
    }

    private func makeRequest(_ delegation: VoiceDelegationConfig) -> VoiceResponsesRequest {
        VoiceResponsesRequest(delegation: delegation, soundEffects: services.hasSoundEffects)
    }

    /// Tests read it: a closed engine holds nothing.
    var isIdle: Bool {
        hearings.isEmpty && requests.isEmpty && texts.isEmpty && synthesis == nil
            && timer == nil && warmUp == nil && recentFrames.isEmpty && fills.isEmpty
    }

    /// Tests read it: the engine knows of the Confirm card.
    var isCardWaiting: Bool { machine.phase == .cardWaits }

    /// Tests read it: a sentence waits for its sound.
    var isMakingSound: Bool { synthesis != nil || !texts.isEmpty }

    /// Tests read it: when the engine does something by itself.
    var nextTimer: Duration? { timer?.at }

    // MARK: VoiceEngine

    func start() async throws {
        guard !isClosed else { throw VoiceError.disconnected }
        try await services.hearing.prepare()
        guard !isClosed else { throw VoiceError.disconnected }
        let speaker = services.speaker
        warmUp = Task { await speaker.prepare() }
    }

    func send(_ event: VoiceLiveClientEvent) async throws {
        guard !isClosed else { throw VoiceError.disconnected }
        switch event {
        case .sessionStart(let config):
            guard request == nil else { return }
            request = makeRequest(config.delegation)
            continuation.yield(
                .sessionStarted(id: "local_\(UUID().uuidString)", expiresAt: nil, model: nil))
        case .inputAudioUnmute:
            isMicrophoneOpen = true
            await readStopByVoice()
            handle(.microphone(microphoneMode))
        case .inputAudioMute:
            isMicrophoneOpen = false
            recentFrames = []
            handle(.microphone(.off))
        case .inputAudioAppend(let frame):
            hear(frame)
        case .responseItemCreateFunctionOutput(let callID, let output):
            handle(.toolOutput(callID: callID, output: output))
        case .commentaryAppend(_, let text):
            await readStopByVoice()
            handle(.commentary(text))
        case .sessionUpdate(let delegation):
            request = makeRequest(delegation)
            continuation.yield(.sessionUpdated)
        case .responseCreate, .instructionsAppend, .sessionClose:
            // The machine asks again when all results are here.
            break
        }
    }

    func note(_ note: VoiceEngineNote) async {
        switch note {
        case .microphone(let mode):
            microphoneMode = mode
            await readStopByVoice()
            if isMicrophoneOpen { handle(.microphone(mode)) }
        case .confirmCard(let isWaiting):
            handle(.confirmCard(isWaiting: isWaiting))
        }
    }

    func interrupt() { handle(.interrupt) }

    /// There is no server that must agree, so nothing waits here.
    func close(timeout: Duration?) { end() }

    func cancel() { end() }

    nonisolated func cancelNow() {
        services.responses.close()
        continuation.finish()
        Task { await self.end() }
    }

    private func end() {
        guard !isClosed else { return }
        handle(.close)
        isClosed = true
        services.responses.close()
        warmUp?.cancel()
        warmUp = nil
        // Not only when the engine is gone: a helper holds memory.
        let (speaker, hearing) = (services.speaker, services.hearing)
        Task {
            await speaker.close()
            await hearing.close()
        }
        timer?.task.cancel()
        timer = nil
        recentFrames = []
        request = nil
        continuation.finish()
    }

    // MARK: Events in, effects out

    private func handle(_ event: VoiceTextTurnMachine.Event) {
        guard !isClosed else { return }
        queue.append(event)
        // An effect can make an event. It waits for its turn.
        guard !isWorking else { return }
        isWorking = true
        while let event = nextEvent() {
            for effect in machine.handle(event, at: services.clock.now()) { perform(effect) }
        }
        isWorking = false
        makeSound()
        setTimer()
    }

    /// The events that wait, then the sound that is due.
    private func nextEvent() -> VoiceTextTurnMachine.Event? {
        if !queue.isEmpty { return queue.removeFirst() }
        while let output = pacer.next(at: services.clock.now()) {
            switch output {
            case .sound(let pcm): continuation.yield(.outputAudioDelta(pcm))
            case .fill(let pcm): continuation.yield(.outputFill(pcm))
            case .started(let id): return .sentenceStarted(id)
            case .ended(let id): return .sentenceEnded(id)
            }
        }
        return nil
    }

    private func perform(_ effect: VoiceTextTurnMachine.Effect) {
        switch effect {
        case .startHearing(let id, let earlier): startHearing(id, earlier: earlier)
        case .finishHearing(let id): finishHearing(id)
        case .dropHearing(let id):
            let hearing = hearings.removeValue(forKey: id)
            hearing?.task.cancel()
            hearing?.frames.finish()
        case .request(let id, let items): startRequest(id, items: items)
        case .cancelRequest(let id): requests.removeValue(forKey: id)?.cancel()
        case .soundEffect(_, let sound): nextEffect = sound
        case .speak(let id, let text):
            pacer.add(id)
            texts.append((id, VoiceSentence(text, reply: machine.reply, effect: nextEffect)))
            nextEffect = nil
        case .stopSpeaking:
            pacer.clear()
            texts = []
            synthesis?.task.cancel()
            synthesis = nil
            cancelFills()
        case .fill(let id, let fill): startFill(id, fill)
        case .dropFills(let isFlushed):
            cancelFills()
            pacer.dropFills(isFlushed: isFlushed)
            // It empties the ring and ends no reply.
            if isFlushed { continuation.yield(.outputHeld) }
        case .holdSpeaking:
            pacer.hold(at: services.clock.now())
            continuation.yield(.outputHeld)
        case .resumeSpeaking: pacer.resume(at: services.clock.now())
        case .emit(let event): continuation.yield(event)
        }
    }

    /// One timer, for the earlier of the two deadlines. A timer that comes too
    /// early is no problem, so one that waits already can stay: the deadline of
    /// a pause moves with each loud frame.
    private func setTimer() {
        guard !isClosed,
            let next = [machine.nextDeadline, pacer.nextDeadline].compactMap(\.self).min()
        else {
            timer?.task.cancel()
            timer = nil
            return
        }
        if let timer, timer.at <= next { return }
        timer?.task.cancel()
        let sleep = services.clock.sleep
        timer = (
            next,
            Task(priority: .userInitiated) {
                guard (try? await sleep(next)) != nil else { return }
                self.timerEnded()
            }
        )
    }

    /// Runs in the task of the timer, so a cancelled one does nothing.
    private func timerEnded() {
        guard !Task.isCancelled else { return }
        timer = nil
        handle(.tick)
    }

    /// Echo removal belongs to the audio engine, and that can start again with
    /// another result. So the machine learns it before each turn and answer.
    private func readStopByVoice() async {
        let isOn = context.preferences.localBargeIn
        let isRemoved = isOn ? await context.supportsBargeIn() : false
        machine.stopsByVoice = isOn && isRemoved
    }

    // MARK: Hearing

    private func hear(_ frame: Data) {
        guard isMicrophoneOpen else { return }
        // Before the machine: a new utterance gets this frame from here.
        recentFrames.append(frame)
        if recentFrames.count > Self.earlierFrames { recentFrames.removeFirst() }
        for hearing in hearings.values where !hearing.isFinished { hearing.frames.yield(frame) }
        let rms = VoiceAudioLevel.rms(pcm16: frame)
        handle(.frame(isLoud: rms >= VoiceAudioFormat.localSpeechRMS, level: Int(rms)))
    }

    private func startHearing(_ id: Int, earlier: Duration) {
        let (frames, input) = AsyncStream.makeStream(
            of: Data.self, bufferingPolicy: .bufferingOldest(Self.bufferedFrames))
        let count = max(0, Int(earlier / .milliseconds(20)))
        for frame in recentFrames.suffix(count) { input.yield(frame) }
        let hearing = services.hearing
        hearings[id] = Hearing(
            frames: input,
            task: Task(priority: .userInitiated) {
                let heard = try? await hearing.hear(
                    frames, isStepped: { await self.hears(id, isStepped: $0) },
                    partial: { await self.heard($0, in: id) })
                self.heardAll(heard, in: id)
            })
    }

    private func hears(_ id: Int, isStepped: Bool) {
        handle(.hearing(utterance: id, isStepped: isStepped))
    }

    private func heard(_ text: String, in id: Int) {
        guard hearings[id] != nil else { return }
        hearings[id]?.heard.text = text
        handle(.partial(utterance: id, text: text))
    }

    /// `heard` is nil when the recognition failed: then the last partial text
    /// counts. The machine takes the end only as the answer to `finishHearing`.
    private func heardAll(_ heard: VoiceHeard?, in id: Int) {
        guard hearings[id] != nil else { return }
        if let heard { hearings[id]?.heard = heard }
        hearings[id]?.didEnd = true
        sendFinal(id)
    }

    private func finishHearing(_ id: Int) {
        hearings[id]?.isFinished = true
        hearings[id]?.frames.finish()
        sendFinal(id)
    }

    private func sendFinal(_ id: Int) {
        guard let hearing = hearings[id], hearing.didEnd, hearing.isFinished else { return }
        hearings[id] = nil
        handle(.final(utterance: id, hearing.heard))
    }

    // MARK: Requests

    private func startRequest(_ id: Int, items: [VoiceTextItem]) {
        guard let request else { return handle(.response(request: id, .failed(.serverError))) }
        let context = context
        let responses = services.responses
        requests[id] = Task(priority: .userInitiated) {
            await self.readStopByVoice()
            let names = await context.agentNames()
            guard let body = await Self.body(request, items: items, names: names) else {
                return self.answered(.failed(.serverError), to: id)
            }
            guard !Task.isCancelled else { return }
            await responses.stream(body) { event in
                // The first events of an answer have no words. The audio engine
                // is ready by then.
                if case .ignored = event { await self.readStopByVoice() }
                await self.answered(event, to: id)
            }
        }
    }

    /// Away from the actor: the 61 tools are about 60 KB of JSON.
    @concurrent
    private nonisolated static func body(
        _ request: VoiceResponsesRequest, items: [VoiceTextItem], names: [String]
    ) async -> Data? {
        try? request.body(items: items, agentNames: names)
    }

    private func answered(_ event: VoiceResponsesEvent, to id: Int) {
        guard requests[id] != nil else { return }
        if event.isLast { requests[id] = nil }
        handle(.response(request: id, event))
    }

    // MARK: Speech

    private func startFill(_ id: Int, _ fill: VoiceFill) {
        pacer.addFill(id)
        let speaker = services.speaker
        fills[id] = Task(priority: .userInitiated) {
            let sound = await speaker.sound(of: fill)
            self.filled(id, with: sound)
        }
    }

    private func filled(_ id: Int, with sound: Data?) {
        guard fills.removeValue(forKey: id) != nil else { return }
        guard let sound else {
            pacer.remove(id)
            return handle(.sentenceEnded(id))
        }
        pacer.add(sound: sound, to: id)
        pacer.complete(id)
        handle(.tick)
    }

    private func cancelFills() {
        for task in fills.values { task.cancel() }
        fills = [:]
    }

    /// One sentence at a time, and not more than `soundAhead` before its turn.
    private func makeSound() {
        guard synthesis == nil, !texts.isEmpty, pacer.waiting < Self.soundAhead else { return }
        let (id, sentence) = texts.removeFirst()
        let speaker = services.speaker
        synthesis = (
            id,
            Task(priority: .userInitiated) {
                await speaker.speak(sentence) { await self.made($0, for: id) }
                self.madeAll(id)
            }
        )
    }

    private func made(_ sound: Data, for id: Int) {
        guard synthesis?.id == id else { return }
        pacer.add(sound: sound, to: id)
        handle(.tick)
    }

    private func madeAll(_ id: Int) {
        guard synthesis?.id == id else { return }
        synthesis = nil
        pacer.complete(id)
        handle(.tick)
    }
}
