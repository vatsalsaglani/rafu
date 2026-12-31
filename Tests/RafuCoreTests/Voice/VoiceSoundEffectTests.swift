import Foundation
import Testing

@testable import RafuCore

@Suite("Sound effects of the natural voice")
struct VoiceSoundEffectTests {
    private static func take(_ pieces: String...) -> [String] {
        var tags = VoiceEffectTags()
        return pieces.compactMap { piece in
            tags.take(piece).map { "\($0.effect.map { "\($0.rawValue): " } ?? "")\($0.text)" }
        }
    }

    @Test("The first tag at the start of a sentence counts, one time in an answer")
    func first() {
        #expect(Self.take("<laugh> Good one.") == ["laugh: Good one."])
        #expect(Self.take("< SIGH >Again.") == ["sigh: Again."])
        #expect(Self.take("Yes.", "<breath> Now the rest.") == ["Yes.", "breath: Now the rest."])
        #expect(Self.take("<laugh> One.", "<sigh> Two.") == ["laugh: One.", "Two."])
        // A piece that is only a tag belongs to the next one.
        #expect(Self.take("<laugh>", "Good one.") == ["laugh: Good one."])
        #expect(Self.take("<laugh>") == [])
    }

    @Test("A tag at another place, or another tag, is only removed")
    func removed() {
        #expect(Self.take("Good <laugh> one.") == ["Good one."])
        #expect(Self.take("Good one <laugh>.") == ["Good one."])
        #expect(
            Self.take("The first part of it", "<laugh> goes on.") == [
                "The first part of it", "goes on.",
            ])
        #expect(Self.take("<scream> No.", "</laugh> Yes.") == ["No.", "Yes."])
        // Not a tag of a voice: the user can talk about code.
        #expect(Self.take("Use a <div> here, if a < b.") == ["Use a <div> here, if a < b."])
    }

    @Test("The machine sends the effect before its sentence, and a tool gets no tag")
    func machine() throws {
        for playsEffects in [true, false] {
            var bench = VoiceTextTurnBench()
            bench.machine.playsEffects = playsEffects
            bench.answer = { request in
                request == 0
                    ? [
                        (
                            .milliseconds(500),
                            .call(
                                callID: "call_1", name: "terminal_send",
                                argumentsJSON: #"{"text":"<sigh> Run the tests."}"#)
                        ), (.milliseconds(520), .completed(nil)),
                    ] : VoiceTextTurnBench.text("<sigh> It failed again. I look at it.")
            }
            _ = bench.say("Run the tests", at: .milliseconds(100))
            bench.microphone(.latched)
            bench.run(until: .seconds(12))
            #expect(bench.said.map(\.text) == ["It failed again.", "I look at it."])
            let effects = bench.log.enumerated().filter {
                if case .soundEffect(_, .sigh) = $0.element.effect { true } else { false }
            }
            #expect(effects.count == (playsEffects ? 1 : 0))
            if let index = effects.first?.offset,
                case .soundEffect(let id, _) = bench.log[index].effect
            {
                #expect(
                    bench.log[index + 1].effect == .speak(sentence: id, text: "It failed again."))
            }
            let arguments = bench.emitted.compactMap {
                if case .functionCall(_, _, let json) = $0 { json } else { nil }
            }
            #expect(
                arguments == [
                    playsEffects
                        ? #"{"text":"Run the tests."}"# : #"{"text":"<sigh> Run the tests."}"#
                ])
        }
    }
}
