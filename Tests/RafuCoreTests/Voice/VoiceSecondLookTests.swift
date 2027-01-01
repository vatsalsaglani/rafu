import Foundation
import Testing

@testable import RafuCore

@Suite("The second look by Apple speech")
struct VoiceSecondLookTests {
    private typealias Bench = VoiceTextTurnBench

    @Test("The same words, a longer text, other words, and no second text")
    func choose() {
        func look(_ nemotron: String, _ apple: String) -> (String, String?, String, String) {
            let heard = VoiceSecondLook.choose(nemotron: nemotron, apple: apple)
            return (
                heard.text, heard.other, heard.secondLook.rawValue, heard.recognizer.rawValue
            )
        }
        #expect(look("Send it.", "send it") == ("Send it.", nil, "same", "both"))
        #expect(look("Send", "Send it.") == ("Send it.", "Send", "longer", "both"))
        #expect(
            look("Send it to Sol", "Send it") == ("Send it to Sol", "Send it", "longer", "both"))
        #expect(look("So", "Stop") == ("Stop", "So", "differs", "both"))
        #expect(look("Do send it", "Do not send it").2 == "differs")
        #expect(look("Send", "") == ("Send", nil, "none", "nemotron"))
        #expect(look("Send", " . ") == ("Send", nil, "none", "nemotron"))
        #expect(VoiceSecondLook.choose(nemotron: "So", apple: "Stop").isDoubtful)
        #expect(!VoiceSecondLook.choose(nemotron: "Send", apple: "Send it").isDoubtful)
    }

    @Test("Only a short sound, or a yes of any length")
    func isNeeded() {
        func needs(_ text: String, _ milliseconds: Int?) -> Bool {
            VoiceSecondLook.isNeeded(
                after: text, loudSound: milliseconds.map { .milliseconds($0) })
        }
        #expect(needs("Send", 700) && needs("Send", 800))
        #expect(!needs("Send", 820) && !needs("Send", nil))
        #expect(needs("Yes, go ahead please", 1_500) && !needs("No, do not", 1_500))
    }

    @Test("A doubtful request tells the model both texts, and the user sees one")
    func doubtfulRequest() {
        var machine = VoiceTextTurnMachine()
        _ = machine.handle(.microphone(.held), at: .zero)
        _ = machine.handle(.microphone(.off), at: .seconds(1))
        let effects = machine.handle(
            .final(
                utterance: 1,
                VoiceSecondLook.choose(nemotron: "Stop [Saul]", apple: "Stop \"Sol\"")),
            at: .seconds(1))
        let items = effects.compactMap { effect -> [VoiceTextItem]? in
            if case .request(_, let items) = effect { items } else { nil }
        }
        #expect(
            items == [
                [
                    .user(
                        "[Speech recognition is not sure. It heard \"Stop 'Sol'\" or "
                            + "\"Stop (Saul)\". Ask the user which one is right before any "
                            + "action.] Stop \"Sol\"")
                ]
            ])
        #expect(
            effects.contains(
                .emit(.inputTranscriptDelta("Stop \"Sol\"", startMS: 0, endMS: 0))))
        // A longer text is no doubt.
        machine = VoiceTextTurnMachine()
        _ = machine.handle(.microphone(.held), at: .zero)
        _ = machine.handle(.microphone(.off), at: .seconds(1))
        #expect(
            machine.handle(
                .final(
                    utterance: 1, VoiceSecondLook.choose(nemotron: "Send", apple: "Send it")),
                at: .seconds(1)
            ).contains(.request(id: 3, items: [.user("Send it")])))
    }

    /// What a card gets from `heard`: the tool, or the tip.
    private static func answer(_ heard: VoiceHeard...) -> String? {
        var machine = VoiceTextTurnMachine()
        _ = machine.handle(.confirmCard(isWaiting: true), at: .zero)
        var result: String?
        for (index, heard) in heard.enumerated() {
            let start = Duration.milliseconds(1_000 + index * 800)
            _ = machine.handle(.microphone(.latched), at: start)
            for step in 1...5 {
                _ = machine.handle(.frame(isLoud: true), at: start + .milliseconds(step * 20))
            }
            _ = machine.handle(
                .partial(utterance: index + 1, text: heard.text), at: start + .milliseconds(100))
            _ = machine.handle(.tick, at: start + .milliseconds(700))
            let effects = machine.handle(
                .final(utterance: index + 1, heard), at: start + .milliseconds(710))
            if effects.contains(.emit(.error(code: "answer_card", message: nil))) {
                result = "tip"
            }
        }
        for effect in machine.handle(.tick, at: .seconds(9)) {
            if case .emit(.functionCall(_, let name, _)) = effect { result = name }
        }
        return result
    }

    @Test("A card: a yes needs both recognitions, and one no is enough")
    func card() {
        func look(_ nemotron: String, _ apple: String) -> String? {
            Self.answer(VoiceSecondLook.choose(nemotron: nemotron, apple: apple))
        }
        #expect(look("Yes", "yes.") == "voice_confirm")
        #expect(look("Yes", "Yes, please") == "voice_confirm")
        #expect(look("Go ahead", "Yes") == "voice_confirm")
        // One recognition alone.
        #expect(look("Yes", "") == "tip")
        #expect(look("Yes", "Yesterday") == "tip")
        #expect(look("Guess", "Yes") == "tip")
        #expect(look("Do", "Do it") == "tip")
        #expect(look("Yes", "Yes but wait") == "tip")
        #expect(Self.answer(VoiceHeard("Yes", recognizer: .nemotron)) == "tip")
        // Nemotron looked and found nothing.
        #expect(Self.answer(VoiceHeard("Yes", recognizer: .both)) == "tip")
        // No Nemotron on this Mac: as before.
        #expect(Self.answer(VoiceHeard("Yes", recognizer: .apple)) == "voice_confirm")
        #expect(look("No", "Know") == "voice_cancel")
        #expect(look("Yes", "No") == "voice_cancel")
        #expect(Self.answer(VoiceHeard("No", recognizer: .both)) == "voice_cancel")
    }

    /// The sound ends with the echo. "Alas" was "The last" of Rafu.
    @Test("Stop by voice: one of two texts is Rafu's own, so it was Rafu, but not with a command")
    func ownInHold() {
        for (nemotron, apple, goesOn) in [
            ("Alas", "the board", true), ("the board", "Alas", true),
            ("the board", "Stop", false), ("Stop", "the board", false),
        ] {
            var machine = VoiceTextTurnMachine()
            machine.stopsByVoice = true
            _ = machine.handle(.microphone(.latched), at: .zero)
            _ = machine.handle(.commentary("Codex works on the board now."), at: .zero)
            _ = machine.handle(.sentenceStarted(1), at: .milliseconds(100))
            for step in 1...35 {
                _ = machine.handle(
                    .frame(isLoud: step <= 10), at: .milliseconds(1_000 + step * 20))
            }
            _ = machine.handle(.tick, at: .milliseconds(1_700))
            let effects = machine.handle(
                .final(utterance: 2, VoiceSecondLook.choose(nemotron: nemotron, apple: apple)),
                at: .milliseconds(1_720))
            #expect(effects.contains(.resumeSpeaking) == goesOn, "\(nemotron) \(apple)")
            #expect(effects.contains(.stopSpeaking) != goesOn, "\(nemotron) \(apple)")
        }
    }

    @Test("Stop by voice: a doubtful word stops Rafu")
    func doubtInHold() {
        for (nemotron, apple) in [("So", "Stop"), ("Show me", "Show Ben")] {
            var machine = VoiceTextTurnMachine()
            machine.stopsByVoice = true
            _ = machine.handle(.microphone(.latched), at: .zero)
            _ = machine.handle(.commentary("Codex works on the board now."), at: .zero)
            _ = machine.handle(.sentenceStarted(1), at: .milliseconds(100))
            for step in 1...10 {
                _ = machine.handle(.frame(isLoud: true), at: .milliseconds(1_000 + step * 20))
            }
            _ = machine.handle(.tick, at: .milliseconds(1_700))
            let effects = machine.handle(
                .final(utterance: 2, VoiceSecondLook.choose(nemotron: nemotron, apple: apple)),
                at: .milliseconds(1_720))
            #expect(effects.contains(.stopSpeaking) && !effects.contains(.resumeSpeaking))
            #expect(
                effects.contains {
                    if case .emit(.hearingFacts(let facts)) = $0 {
                        facts.decision == .userWords && facts.secondLook == .differs
                    } else {
                        false
                    }
                })
            #expect(
                effects.contains {
                    if case .request(_, let items) = $0, case .user(let text)? = items.last {
                        text.hasPrefix("[You were interrupted.")
                            && text.contains(" [Speech recognition is not sure.")
                    } else {
                        false
                    }
                })
        }
    }
}
