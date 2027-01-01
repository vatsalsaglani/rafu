import Foundation
import Testing

@testable import RafuApp
@testable import RafuCore

/// The real engine of `VoiceRealBargeInTests` with a TV in the room: a made
/// voice that reads the news all the time. Nothing plays and nothing is
/// recorded; the text model is a double that answers after one second.
///
/// It needs the folders of `VoiceRealBargeInTests`, and in `RAFU_VOICE_SPEECH_DIR`
/// also `tv-<Moira|Tessa>.wav` (20 s or more of news), and `hey-<voice>.wav` and
/// `ask-<voice>.wav` ("Hey.", and a question of some words) for its four voices.
/// The prints are only numbers.
///
/// Limits: the microphone of a Mac has gain control, and a room has reverberation.
/// This has none of them.
@Suite("The real room: a TV goes on", .serialized, .timeLimit(.minutes(6)))
struct VoiceRealOtherVoiceTests {
    private static var isThere: Bool {
        VoiceRealBargeInTests.isThere && (try? RealEars.frames("tv-Moira")) != nil
    }

    /// dB of the TV against the user; nil: off. One level takes two minutes, and
    /// `RAFU_VOICE_TV_LEVELS`, "-20,-10" for example, selects some.
    private static let levels: [Double?] =
        RealEars.environment["RAFU_VOICE_TV_LEVELS"].map {
            $0.split(separator: ",").map { Double($0) }
        } ?? [nil, -30, -20, -10]

    private static let voices = ["Samantha", "Daniel", "Karen", "Rishi"]
    private static let answer = "Codex works on the parser tests, and Terra waits for you."

    /// When the TV goes on: 3 s before the user, who is then not known yet, or
    /// after the first phrase. The second is what happened on 2027-01-01.
    enum Start: String, CaseIterable { case before, after }

    private struct Run {
        /// From the start of the phrase of the user.
        var requests = 0
        var requestsBefore = 0
        /// Of `requests`: the next one took its place before the commit point.
        var cancelled = 0
        /// From the last loud frame of the user to the first word of Rafu.
        var delay: Int?
        var playedToEnd = false
        /// From the first loud frame of "Stop" to the silence, and to the end.
        var silence: Int?
        var stop: Int?
    }

    /// The mean of the loud frames.
    private static func loudness(_ frames: [Data]) -> Double {
        let levels = frames.map(VoiceAudioLevel.rms(pcm16:)).filter {
            $0 >= VoiceAudioFormat.localSpeechRMS
        }
        return levels.reduce(0, +) / Double(max(1, levels.count))
    }

    /// - Parameters:
    ///   - tv: dB against the phrase of the user, or nil for no TV.
    ///   - stopDecibels: how loud the user says "Stop" in the answer, against the
    ///     recording. Nil: the user says nothing in it.
    @available(macOS 26, *)
    private static func run(
        _ index: Int, tv: Double?, start: Start, stopDecibels: Double?,
        session: VoiceWorkerSession
    ) async throws -> Run {
        let voice = voices[index % voices.count]
        let phrase = try RealEars.frames((index % 2 == 0 ? "hey-" : "ask-") + voice)
        let stop = try RealEars.frames("iaf-stop-\(voice)")
        let news = try RealEars.frames(index % 4 < 2 ? "tv-Moira" : "tv-Tessa")
        let room = try await VoiceRealBargeInTests.room(-30, session: session)
        let gain = tv.map { loudness(phrase) / loudness(news) * pow(10, $0 / 20) }
        if start == .before {
            if let gain { _ = room.say(news, gain: gain) }
            try await room.listen(.seconds(3))
        }

        var run = Run()
        var answered = room.responses.count
        run.requestsBefore = answered
        var due: Duration?
        /// The text model: one second after the newest request.
        func think() {
            if room.responses.count > answered {
                answered = room.responses.count
                due = room.now + .seconds(1)
            }
            if let at = due, room.now >= at {
                due = nil
                room.responses.say(answer)
            }
        }
        func spoken() -> String {
            room.events.map { _, event in
                if case .outputTranscriptDelta(let text, _, _) = event { text } else { "" }
            }.joined()
        }
        let first = room.say(phrase)
        let loud = phrase.indices.filter {
            VoiceAudioLevel.rms(pcm16: phrase[$0]) >= VoiceAudioFormat.localSpeechRMS
        }
        let end = first + .milliseconds(20 * ((loud.last ?? 0) - (loud.first ?? 0)))
        if start == .after {
            try await room.listen(.milliseconds(20 * phrase.count))
            if let gain { _ = room.say(news, gain: gain) }
        }
        try await room.listen(.seconds(18)) {
            think()
            return spoken().contains("Codex")
        }
        guard
            let spokenAt = room.events.first(where: { at, event in
                if at >= first, case .outputTranscriptDelta = event { true } else { false }
            })?.at
        else {
            run.requests = room.responses.count - run.requestsBefore
            run.cancelled = room.responses.cancelled.count { $0 >= run.requestsBefore }
            try await room.leave()
            return run
        }
        run.delay = RealEars.milliseconds(spokenAt - end)
        if let stopDecibels {
            try await room.listen(.milliseconds(900)) {
                think()
                return false
            }
            let begin = room.now
            let loudStop = room.say(stop, gain: pow(10, stopDecibels / 20))
            try await room.listen(.seconds(4)) {
                think()
                return room.first(.outputCleared, since: begin) != nil
            }
            run.silence = room.first(.outputHeld, since: begin).map {
                RealEars.milliseconds($0 - loudStop)
            }
            run.stop = room.first(.outputCleared, since: begin).map {
                RealEars.milliseconds($0 - loudStop)
            }
        } else {
            try await room.listen(.seconds(8)) {
                think()
                return spoken().contains("for you.") && room.isSilent
            }
            run.playedToEnd =
                spoken().contains("for you.") && room.first(.outputCleared, since: spokenAt) == nil
            run.requests = room.responses.count - run.requestsBefore
            run.cancelled = room.responses.cancelled.count { $0 >= run.requestsBefore }
        }
        try await room.leave()
        return run
    }

    /// Two rooms at a time, each with one helper for all its runs.
    @available(macOS 26, *)
    private static func runs(
        _ count: Int, tv: Double?, start: Start, stopDecibels: Double? = nil
    ) async throws -> [Run] {
        try await withThrowingTaskGroup(of: [Run].self) { group in
            for lane in 0..<2 {
                group.addTask {
                    let session = try await VoiceRealBargeInTests.helper()
                    var runs: [Run] = []
                    for index in stride(from: lane, to: count, by: 2) {
                        runs.append(
                            try await run(
                                index, tv: tv, start: start, stopDecibels: stopDecibels,
                                session: session))
                    }
                    await session.close()
                    return runs
                }
            }
            return try await group.reduce(into: []) { $0 += $1 }
        }
    }

    @Test(
        "A request with the TV on gets one answer, to its end", .enabled(if: isThere),
        arguments: Start.allCases, levels)
    func answers(start: Start, tv: Double?) async throws {
        guard #available(macOS 26, *) else { return }
        let runs = try await Self.runs(10, tv: tv, start: start)
        let name = "\(start) " + (tv.map { "\($0) dB" } ?? "off")
        RealEars.report("TV", name, "requests:", runs.map(\.requests))
        RealEars.report("TV", name, "of them replaced:", runs.map(\.cancelled))
        RealEars.report("TV", name, "requests of the TV before:", runs.map(\.requestsBefore))
        RealEars.report("TV", name, "first word after:", RealEars.summary(runs.compactMap(\.delay)))
        RealEars.report("TV", name, "all delays:", runs.map { $0.delay ?? -1 }.sorted())
        RealEars.report(
            "TV", name, "played to its end:", runs.count(where: \.playedToEnd), "of", runs.count)
        guard (tv ?? -40) <= -20 else { return }
        let whole = runs.count(where: \.playedToEnd)
        #expect(whole == runs.count)
        // Before the first words of the user, a TV that is loud enough is the user.
        let single = runs.count { $0.requests == 1 }
        #expect(start == .before || single == runs.count)
    }

    @Test(
        "\"Stop\" of the user stops Rafu, also with the TV on", .enabled(if: isThere),
        arguments: levels)
    func stops(tv: Double?) async throws {
        guard #available(macOS 26, *) else { return }
        try await stops("\(tv.map { "\($0) dB" } ?? "off")", tv: tv, decibels: 0)
    }

    /// Echo removal can lower the voice of the user while Rafu speaks.
    @Test(
        "A \"Stop\" that is softer than the request", .enabled(if: isThere),
        arguments: [-3.0, -6, -9])
    func softStops(decibels: Double) async throws {
        guard #available(macOS 26, *) else { return }
        try await stops("off, stop at \(decibels) dB", tv: nil, decibels: decibels)
    }

    @available(macOS 26, *)
    private func stops(_ name: String, tv: Double?, decibels: Double) async throws {
        let runs = try await Self.runs(10, tv: tv, start: .after, stopDecibels: decibels)
        RealEars.report("TV", name, "silent after:", RealEars.summary(runs.compactMap(\.silence)))
        RealEars.report("TV", name, "stop after:", RealEars.summary(runs.compactMap(\.stop)))
        RealEars.report(
            "TV", name, "stopped:", runs.count { $0.stop != nil }, "of",
            runs.count { $0.delay != nil })
        let stopped = runs.count { $0.stop != nil }
        #expect(decibels < -3 || stopped == runs.count)
    }

    @Test("With no TV, a request at -10 dB is heard", .enabled(if: isThere))
    func softRequest() async throws {
        guard #available(macOS 26, *) else { return }
        let session = try await VoiceRealBargeInTests.helper()
        var heard = 0
        for index in 0..<10 {
            let phrase = try RealEars.frames("ask-\(Self.voices[index % 4])")
            let room = try await VoiceRealBargeInTests.room(-30, session: session)
            _ = room.say(phrase)
            try await room.listen(.seconds(6)) { room.responses.count == 1 }
            try await room.listen(.milliseconds(1_500))
            await room.engine.interrupt()
            _ = room.say(phrase, gain: pow(10, -0.5))
            try await room.listen(.seconds(6)) { room.responses.count == 2 }
            heard += room.responses.count == 2 ? 1 : 0
            try await room.leave()
        }
        await session.close()
        RealEars.report("TV off, -10 dB request heard:", heard, "of 10")
        #expect(heard == 10)
    }
}
