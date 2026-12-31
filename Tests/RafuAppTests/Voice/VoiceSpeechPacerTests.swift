import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Voice sound at real speed")
struct VoiceSpeechPacerTests {
    private typealias Output = VoiceSpeechPacer.Output

    /// `milliseconds` of one sample value.
    private static func sound(_ milliseconds: Int, _ value: UInt8 = 0x20) -> Data {
        Data((0..<milliseconds * 24).flatMap { _ in [UInt8(0), value] })
    }

    /// Everything that comes out until `end`, with its time.
    private static func run(
        _ pacer: inout VoiceSpeechPacer, from start: Duration = .zero, until end: Duration
    ) -> [(at: Duration, output: Output)] {
        var log: [(Duration, Output)] = []
        var now = start
        while true {
            while let output = pacer.next(at: now) { log.append((now, output)) }
            guard let next = pacer.nextDeadline, next <= end else { return log }
            #expect(next > now, "a timer that spins")
            now = next
        }
    }

    private static func blocks(_ log: [(at: Duration, output: Output)]) -> [(Duration, Data)] {
        log.compactMap { if case .sound(let data) = $0.output { ($0.at, data) } else { nil } }
    }

    private static func time(_ log: [(at: Duration, output: Output)], _ output: Output) -> Duration?
    {
        log.first { $0.output == output }?.at
    }

    @Test("Sound that is ready goes out 300 ms ahead, and the marks are at the ear")
    func realSpeed() {
        var pacer = VoiceSpeechPacer()
        pacer.add(1)
        pacer.add(sound: Self.sound(1_000), to: 1)
        pacer.complete(1)
        pacer.add(2)
        pacer.add(sound: Self.sound(250), to: 2)
        pacer.complete(2)
        #expect(pacer.waiting == .milliseconds(1_250))
        let log = Self.run(&pacer, until: .seconds(10))
        let audible = Self.blocks(log).filter { VoiceAudioLevel.rms(pcm16: $0.1) > 0 }
        // Four blocks at once (now, and 300 ms ahead), then one each 100 ms.
        #expect(
            audible.prefix(6).map(\.0)
                == [0, 0, 0, 0, 100, 200].map { Duration.milliseconds($0) })
        #expect(audible.reduce(0) { $0 + $1.1.count } == 1_250 * 48)
        #expect(Self.time(log, .started(1)) == .zero)
        #expect(Self.time(log, .ended(1)) == .milliseconds(1_000))
        #expect(Self.time(log, .started(2)) == .milliseconds(1_000))
        #expect(Self.time(log, .ended(2)) == .milliseconds(1_250))
        // Then 700 ms of silence, so that the session ends the reply.
        let silent = Self.blocks(log).filter { VoiceAudioLevel.rms(pcm16: $0.1) == 0 }
        #expect(silent.count == 7)
        #expect(silent.first?.0 == .milliseconds(1_250))
        #expect(silent.last.map { $0.0 - (audible.last?.0 ?? .zero) } ?? .zero > .milliseconds(600))
        #expect(pacer.nextDeadline == nil)
    }

    @Test("A sentence that is not ready waits, and one with no sound still has both marks")
    func lateSound() {
        var pacer = VoiceSpeechPacer()
        pacer.add(1)
        #expect(pacer.next(at: .zero) == nil && pacer.nextDeadline == nil)
        pacer.add(sound: Self.sound(60), to: 1)
        #expect(pacer.next(at: .zero) == nil)
        pacer.complete(1)
        #expect(pacer.next(at: .milliseconds(500)) == .sound(Self.sound(60)))
        #expect(pacer.next(at: .milliseconds(500)) == .started(1))
        #expect(pacer.next(at: .milliseconds(560)) == .ended(1))
        pacer.clear()
        pacer.add(2)
        pacer.complete(2)
        #expect(pacer.next(at: .seconds(1)) == .started(2))
        #expect(pacer.next(at: .seconds(1)) == .ended(2))
        #expect(pacer.next(at: .seconds(1)) == nil && pacer.nextDeadline == nil)
    }

    @Test("Stop drops all, and the next sentence starts at once")
    func clear() {
        var pacer = VoiceSpeechPacer()
        pacer.add(1)
        pacer.add(sound: Self.sound(5_000), to: 1)
        _ = Self.run(&pacer, until: .milliseconds(400))
        pacer.clear()
        #expect(pacer.next(at: .milliseconds(410)) == nil && pacer.nextDeadline == nil)
        // Sound that comes late is for nobody.
        pacer.add(sound: Self.sound(1_000), to: 1)
        #expect(pacer.waiting == .zero)
        pacer.add(2)
        pacer.add(sound: Self.sound(1_000), to: 2)
        let log = Self.run(&pacer, from: .milliseconds(420), until: .milliseconds(420))
        #expect(Self.blocks(log).count == 4)
        #expect(Self.time(log, .started(2)) == .milliseconds(420))
    }

    @Test("A quieter level moves over one block and changes no block that went out")
    func level() {
        var pacer = VoiceSpeechPacer()
        pacer.add(1)
        pacer.add(sound: Self.sound(1_000), to: 1)
        #expect(pacer.next(at: .zero) == .sound(Self.sound(100)))
        pacer.level = 0.5
        guard case .started = pacer.next(at: .zero),
            case .sound(let first) = pacer.next(at: .zero),
            case .sound(let second) = pacer.next(at: .zero)
        else {
            Issue.record("two blocks")
            return
        }
        let full = VoiceAudioLevel.rms(pcm16: Self.sound(100))
        #expect(VoiceAudioLevel.rms(pcm16: first) < full)
        #expect(VoiceAudioLevel.rms(pcm16: first) > full * 0.5)
        #expect(abs(VoiceAudioLevel.rms(pcm16: second) - full * 0.5) < 1)
        // The loudest negative sample stays in its range.
        let edge = Data([0x00, 0x80, 0xFF, 0x7F])
        #expect(VoiceSpeechPacer.scaled(edge, from: 1, to: 1) == edge)
    }
}
