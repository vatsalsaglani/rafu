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

    /// 10 s in which each sample has another value than its neighbours.
    private static func ramp(_ milliseconds: Int) -> Data {
        Data(
            (0..<milliseconds * 24).flatMap { index in
                withUnsafeBytes(of: Int16(1_000 + index % 20_000).littleEndian, Array.init)
            })
    }

    @Test("A hold gives nothing more, and after it each sample comes one time and in order")
    func hold() {
        for heldAt in [410, 455, 500, 613] {
            var pacer = VoiceSpeechPacer()
            let (one, two) = (Self.ramp(800), Self.ramp(500))
            for (id, sound) in [(1, one), (2, two)] {
                pacer.add(id)
                pacer.add(sound: sound, to: id)
                pacer.complete(id)
            }
            let held = Duration.milliseconds(heldAt)
            let before = Self.run(&pacer, until: held)
            #expect(Self.time(before, .started(1)) == .zero)
            pacer.hold(at: held)
            pacer.hold(at: held + .milliseconds(20))
            #expect(pacer.nextDeadline == nil)
            #expect(pacer.next(at: .seconds(2)) == nil)
            // Sound of the voice still comes in.
            pacer.add(3)
            pacer.add(sound: Self.sound(100), to: 3)
            pacer.complete(3)
            #expect(pacer.next(at: .seconds(2)) == nil && pacer.nextDeadline == nil)

            let resumed = Duration.seconds(3)
            pacer.resume(at: resumed)
            let after = Self.run(&pacer, from: resumed, until: .seconds(10))
            // What the user heard until the hold, and what came after it.
            let played = Int(held / .milliseconds(1)) * 48
            let sound = Self.blocks(after).reduce(Data()) { $0 + $1.1 }
            let whole = (one + two).dropFirst(played)
            #expect(sound.count == whole.count + 100 * 48 + 7 * 4_800)
            let faded = Self.blocks(after)[0].1.count
            #expect(sound[faded..<whole.count].elementsEqual(whole.dropFirst(faded)))
            // The first block fades in, so there is no click.
            #expect(
                Self.blocks(after)[0].1
                    == VoiceSpeechPacer.scaled(Data(whole.prefix(faded)), from: 0, to: 1))
            #expect(Self.blocks(after)[0].0 == resumed)
            // The marks move by the time of the hold.
            let wait = resumed - held
            #expect(Self.time(after, .started(1)) == nil)
            #expect(Self.time(after, .ended(1)) == .milliseconds(800) + wait)
            #expect(Self.time(after, .started(2)) == .milliseconds(800) + wait)
            #expect(Self.time(after, .ended(2)) == .milliseconds(1_300) + wait)
            #expect(Self.time(after, .ended(3)) == .milliseconds(1_400) + wait)
        }
    }

    @Test("A second hold in the sound that came back, and a stop in a hold")
    func holdAgain() {
        var pacer = VoiceSpeechPacer()
        pacer.add(1)
        let whole = Self.ramp(1_000)
        pacer.add(sound: whole, to: 1)
        pacer.complete(1)
        _ = Self.run(&pacer, until: .milliseconds(400))
        pacer.hold(at: .milliseconds(400))
        pacer.resume(at: .milliseconds(1_000))
        _ = Self.run(&pacer, from: .milliseconds(1_000), until: .milliseconds(1_150))
        // 150 ms played since then.
        pacer.hold(at: .milliseconds(1_150))
        pacer.resume(at: .milliseconds(2_000))
        let log = Self.run(&pacer, from: .milliseconds(2_000), until: .seconds(9))
        let sound = Self.blocks(log).filter { VoiceAudioLevel.rms(pcm16: $0.1) > 0 }
            .reduce(Data()) { $0 + $1.1 }
        #expect(sound.count == whole.count - 550 * 48)
        #expect(sound.suffix(10_000).elementsEqual(whole.suffix(10_000)))
        #expect(Self.time(log, .ended(1)) == .milliseconds(2_450))

        pacer.add(2)
        pacer.add(sound: Self.sound(1_000), to: 2)
        _ = Self.run(&pacer, from: .seconds(10), until: .seconds(10))
        pacer.hold(at: .milliseconds(10_050))
        pacer.clear()
        pacer.resume(at: .milliseconds(10_060))
        #expect(pacer.next(at: .seconds(11)) == nil && pacer.nextDeadline == nil)
        pacer.add(3)
        pacer.add(sound: Self.sound(200), to: 3)
        #expect(pacer.next(at: .seconds(11)) == .sound(Self.sound(100)))
    }

    private static func fills(_ log: [(at: Duration, output: Output)]) -> [(Duration, Data)] {
        log.compactMap { if case .fill(let data) = $0.output { ($0.at, data) } else { nil } }
    }

    @Test("A sound for the wait goes out at most 80 ms ahead, and no silence follows it")
    func fill() {
        var pacer = VoiceSpeechPacer()
        pacer.addFill(1)
        pacer.add(sound: Self.ramp(500), to: 1)
        pacer.complete(1)
        let log = Self.run(&pacer, until: .seconds(5))
        let fills = Self.fills(log)
        #expect(Self.blocks(log).isEmpty && fills.reduce(Data()) { $0 + $1.1 } == Self.ramp(500))
        #expect(fills.prefix(4).map(\.0) == [0, 0, 40, 80].map { Duration.milliseconds($0) })
        #expect(Self.time(log, .started(1)) == .zero)
        #expect(Self.time(log, .ended(1)) == .milliseconds(500))
        #expect(pacer.nextDeadline == nil)
    }

    @Test("The answer waits 120 ms at most for the end of the sound, which fades out")
    func fillThenAnswer() {
        for ready in stride(from: 0, through: 480, by: 17) {
            var pacer = VoiceSpeechPacer()
            for id in [1, 2] {
                pacer.addFill(id)
                pacer.add(sound: Self.ramp(500), to: id)
                pacer.complete(id)
            }
            // The sentence is known before its sound is there.
            pacer.add(3)
            let now = Duration.milliseconds(ready)
            let before = Self.run(&pacer, until: now)
            pacer.add(sound: Self.sound(1_000), to: 3)
            let log = Self.run(&pacer, from: now, until: .seconds(5))
            let start = Self.time(log, .started(3)) ?? .seconds(9)
            #expect(start - now <= .milliseconds(120), "at \(ready) ms")
            #expect(Self.time(log, .ended(1)) ?? .zero <= start)
            // After that the first sound is completely out.
            guard ready < 420 else { continue }
            // One step more, down to nothing.
            let fade = Self.fills(log)
            #expect(fade.count == 1 && fade[0].1.suffix(2) == Data([0, 0]))
            #expect(Self.time(before + log, .started(2)) == nil)
        }
        // With the switch off the answer starts at once.
        var pacer = VoiceSpeechPacer()
        pacer.add(3)
        pacer.add(sound: Self.sound(1_000), to: 3)
        #expect(Self.time(Self.run(&pacer, until: .zero), .started(3)) == .zero)
    }

    @Test("The user ends the sound with a flush, and a sound that has no recording goes")
    func fillDropped() {
        var pacer = VoiceSpeechPacer()
        pacer.addFill(1)
        pacer.add(sound: Self.ramp(500), to: 1)
        _ = Self.run(&pacer, until: .milliseconds(100))
        pacer.dropFills(isFlushed: true)
        #expect(pacer.next(at: .milliseconds(110)) == nil && pacer.nextDeadline == nil)
        pacer.addFill(2)
        pacer.remove(2)
        pacer.add(3)
        pacer.add(sound: Self.sound(200), to: 3)
        #expect(pacer.next(at: .milliseconds(120)) == .sound(Self.sound(100)))
        #expect(pacer.next(at: .milliseconds(120)) == .started(3))
    }

    @Test("A new level moves over the whole block, and the loudest sample stays in its range")
    func scaled() {
        let full = VoiceAudioLevel.rms(pcm16: Self.sound(100))
        let down = VoiceAudioLevel.rms(
            pcm16: VoiceSpeechPacer.scaled(Self.sound(100), from: 1, to: 0.5))
        #expect(down < full && down > full * 0.5)
        let edge = Data([0x00, 0x80, 0xFF, 0x7F])
        #expect(VoiceSpeechPacer.scaled(edge, from: 1, to: 1) == edge)
    }
}
