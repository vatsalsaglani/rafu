import Foundation

@testable import RafuCore

/// A written timeline around the turn machine: words with instants in, effects
/// with instants out. It plays the recognition, the network and the voice with
/// the times of the measurements (2026-12-31). No clock and no sleep.
struct VoiceTextTurnBench {
    struct Word {
        let text: String
        let start: Duration
        let end: Duration
        /// Of each frame. 0: the machine gets no level.
        var level = 0
    }

    static let frame: Duration = .milliseconds(20)
    /// Partial text: 1.1 s after the first sound, then 300 ms behind.
    static let firstPartial: Duration = .milliseconds(1_100)
    static let partialDelay: Duration = .milliseconds(300)
    static let finalDelay: Duration = .milliseconds(54)

    var machine = VoiceTextTurnMachine()
    private(set) var now: Duration = .zero
    private(set) var log: [(at: Duration, effect: VoiceTextTurnMachine.Effect)] = []
    var words: [Word] = []
    /// Loud frames that are no words: a cough, a key.
    var noises: [Range<Duration>] = []
    var noiseLevel = 0
    /// What the network answers to the request with this number, from 0. The
    /// time counts from the request.
    var answer: (Int) -> [(after: Duration, event: VoiceResponsesEvent)] = { _ in [] }
    /// The result of each tool call, or nil for a call that does not end.
    var toolTime: Duration? = .milliseconds(50)
    /// The time of one spoken word. The first sound comes after 150 ms.
    var spokenWord: Duration = .milliseconds(300)

    /// The steps of the text, for a recognition that hears whole chunks. The
    /// first chunk begins 400 ms before the utterance.
    var textSteps: Duration?
    /// Who gives the final texts.
    var recognizer = VoiceHeard.Recognizer.apple
    var finalDelay = Self.finalDelay

    private var queue: [(at: Duration, event: VoiceTextTurnMachine.Event)] = []
    private var mic = VoiceMicMode.off
    private var nextFrame: Duration = .zero
    private var hearing: [Int: (from: Duration, to: Duration?, text: String)] = [:]
    private var cancelled: Set<Int> = []
    private var voiceFreeAt: Duration = .zero
    private var requests = 0
    private var fillIDs: Set<Int> = []
    static let fillLength: Duration = .milliseconds(500)
    /// The events of the sentences wait here while Rafu is silent.
    private var held: (at: Duration, events: [(at: Duration, event: VoiceTextTurnMachine.Event)])?

    /// Adds words that follow each other, 300 ms each, and returns their end.
    @discardableResult
    mutating func say(_ text: String, at start: Duration, level: Int = 0) -> Duration {
        var time = start
        for word in text.split(separator: " ") {
            words.append(
                Word(
                    text: String(word), start: time, end: time + .milliseconds(300), level: level))
            time += .milliseconds(300)
        }
        return time
    }

    /// Another voice that talks with no pause. Its words are numbers of their own.
    mutating func talk(from start: Duration, to end: Duration, level: Int) {
        let count = Int((end - start) / .milliseconds(300))
        say((0..<count).map { "other\($0)" }.joined(separator: " "), at: start, level: level)
    }

    mutating func at(_ time: Duration, _ event: VoiceTextTurnMachine.Event) {
        queue.append((time, event))
    }

    /// The microphone, at the instant of now.
    mutating func microphone(_ mode: VoiceMicMode) { send(.microphone(mode)) }

    mutating func run(until end: Duration) {
        while true {
            var time = end
            if mic != .off { time = min(time, max(nextFrame, now)) }
            if let first = queue.map(\.at).min() { time = min(time, max(first, now)) }
            if let deadline = machine.nextDeadline {
                precondition(deadline > now || deadline == now, "a deadline in the past")
                time = min(time, deadline)
            }
            guard time < end else { break }
            now = time
            if let index = queue.indices.filter({ queue[$0].at <= now }).min(by: {
                queue[$0].at < queue[$1].at
            }) {
                send(queue.remove(at: index).event)
            } else if mic != .off, nextFrame <= now {
                nextFrame = now + Self.frame
                hearFrame()
            } else {
                send(.tick)
            }
        }
        now = end
    }

    private mutating func hearFrame() {
        send(.frame(isLoud: isLoud, level: level))
        for id in hearing.keys.sorted() {
            guard let open = hearing[id], open.to == nil else { continue }
            if let textSteps {
                let chunks = Int((now - open.from) / textSteps)
                let text = heard(from: open.from, to: open.from + textSteps * chunks)
                guard text != open.text else { continue }
                hearing[id]?.text = text
                send(.partial(utterance: id, text: text))
                continue
            }
            let first = words.first { $0.end > open.from }?.start ?? now
            guard now >= first + Self.firstPartial else { continue }
            let text = heard(from: open.from, to: now - Self.partialDelay)
            guard text != open.text else { continue }
            hearing[id]?.text = text
            send(.partial(utterance: id, text: text))
        }
    }

    private var isLoud: Bool {
        words.contains { $0.start < now && now <= $0.end } || noises.contains { $0.contains(now) }
    }

    /// The loudest sound of now.
    private var level: Int {
        max(
            words.filter { $0.start < now && now <= $0.end }.map(\.level).max() ?? 0,
            noises.contains { $0.contains(now) } ? noiseLevel : 0)
    }

    /// The recognition hears each voice.
    private func heard(from: Duration, to: Duration) -> String {
        words.filter { $0.start >= from - .milliseconds(40) && $0.end <= to }
            .sorted { $0.start < $1.start }.map(\.text).joined(separator: " ")
    }

    mutating func send(_ event: VoiceTextTurnMachine.Event) {
        if case .microphone(let mode) = event {
            if mic == .off { nextFrame = now + Self.frame }
            mic = mode
        }
        for effect in machine.handle(event, at: now) {
            log.append((now, effect))
            perform(effect)
        }
    }

    private mutating func perform(_ effect: VoiceTextTurnMachine.Effect) {
        switch effect {
        case .startHearing(let id, let earlier):
            hearing[id] = (now - earlier, nil, "")
            if textSteps != nil { at(now, .hearing(utterance: id, isStepped: true)) }
        case .finishHearing(let id):
            guard let open = hearing[id] else { return }
            hearing[id]?.to = now
            at(
                now + finalDelay,
                .final(
                    utterance: id,
                    VoiceHeard(heard(from: open.from, to: now), recognizer: recognizer)))
        case .dropHearing(let id):
            hearing[id] = nil
            queue.removeAll { if case .final(id, _) = $0.event { true } else { false } }
        case .request(let id, _):
            for (after, event) in answer(requests) {
                at(now + after, .response(request: id, event))
            }
            requests += 1
        case .cancelRequest(let id):
            queue.removeAll { if case .response(id, _) = $0.event { true } else { false } }
        case .speak(let id, let text):
            let start = max(voiceFreeAt, now + .milliseconds(150))
            voiceFreeAt = start + spokenWord * text.split(separator: " ").count
            at(start, .sentenceStarted(id))
            at(voiceFreeAt, .sentenceEnded(id))
            if let held { self.held = (held.at, held.events + takeSpeech()) }
        case .holdSpeaking:
            held = (now, takeSpeech())
        case .resumeSpeaking:
            guard let held else { return }
            self.held = nil
            voiceFreeAt += now - held.at
            for (time, event) in held.events { at(time + (now - held.at), event) }
        case .stopSpeaking:
            voiceFreeAt = now
            held = nil
            _ = takeSpeech()
        case .emit(.functionCall(let callID, _, _)):
            if let toolTime {
                at(now + toolTime, .toolOutput(callID: callID, output: "{\"status\":\"ok\"}"))
            }
        case .fill(let id, _):
            fillIDs.insert(id)
            at(now, .sentenceStarted(id))
            at(now + Self.fillLength, .sentenceEnded(id))
        case .dropFills:
            queue.removeAll {
                switch $0.event {
                case .sentenceStarted(let id), .sentenceEnded(let id): fillIDs.contains(id)
                default: false
                }
            }
        case .emit, .soundEffect: break
        }
    }

    private mutating func takeSpeech() -> [(at: Duration, event: VoiceTextTurnMachine.Event)] {
        func isSpeech(_ event: VoiceTextTurnMachine.Event) -> Bool {
            switch event {
            case .sentenceStarted, .sentenceEnded: true
            default: false
            }
        }
        defer { queue.removeAll { isSpeech($0.event) } }
        return queue.filter { isSpeech($0.event) }
    }

    // MARK: Reading the log

    var emitted: [VoiceLiveServerEvent] {
        log.compactMap { if case .emit(let event) = $0.effect { event } else { nil } }
    }

    /// The names of the tools that ran, with the instants.
    var calls: [(at: Duration, name: String)] {
        log.compactMap {
            if case .emit(.functionCall(_, let name, _)) = $0.effect { ($0.at, name) } else { nil }
        }
    }

    var requestItems: [[VoiceTextItem]] {
        log.compactMap { if case .request(_, let items) = $0.effect { items } else { nil } }
    }

    /// What the model gets after an interruption.
    static func user(_ text: String, afterHearing heard: String) -> VoiceTextItem {
        .user(
            "[You were interrupted. The user heard: \"\(heard)\". The rest was not said.] \(text)")
    }

    /// The words of the newest request, with no note.
    var lastWords: String? {
        guard case .user(let text)? = requestItems.last?.last else { return nil }
        return text.split(separator: "] ").last.map(String.init)
    }

    var cancelledRequests: Int {
        log.filter { if case .cancelRequest = $0.effect { true } else { false } }.count
    }

    var said: [(at: Duration, text: String)] {
        log.compactMap { if case .speak(_, let text) = $0.effect { ($0.at, text) } else { nil } }
    }

    /// The sounds of the wait, with the instants.
    var filled: [(at: Duration, id: String)] {
        log.compactMap { if case .fill(_, let fill) = $0.effect { ($0.at, fill.id) } else { nil } }
    }

    var errors: [String] {
        emitted.compactMap { if case .error(let code, _) = $0 { code } else { nil } }
    }

    var facts: [VoiceHearingFacts] {
        emitted.compactMap { if case .hearingFacts(let facts) = $0 { facts } else { nil } }
    }

    func count(_ effect: VoiceTextTurnMachine.Effect) -> Int {
        log.filter { $0.effect == effect }.count
    }

    /// How many recognitions started.
    var hearings: Int {
        log.filter { if case .startHearing = $0.effect { true } else { false } }.count
    }

    func first(_ effect: VoiceTextTurnMachine.Effect) -> Duration? {
        log.first { $0.effect == effect }?.at
    }

    // MARK: Answers

    static let usage = VoiceResponsesUsage(
        input: 1_000, cached: 900, output: 10, model: "gpt-6.1-terra")

    /// The first token of a real answer came after 1.0 s.
    static func call(_ name: String, id: String) -> [(after: Duration, event: VoiceResponsesEvent)]
    {
        [
            (.milliseconds(1_000), .callStarted(itemID: "fc_\(id)", callID: id, name: name)),
            (.milliseconds(1_020), .call(callID: id, name: name, argumentsJSON: "{}")),
            (.milliseconds(1_040), .completed(usage)),
        ]
    }

    static func text(_ text: String) -> [(after: Duration, event: VoiceResponsesEvent)] {
        [
            (.milliseconds(1_000), .textDelta(text)),
            (.milliseconds(1_020), .completed(usage)),
        ]
    }
}
