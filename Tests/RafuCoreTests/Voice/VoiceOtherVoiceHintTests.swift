import Foundation
import Testing

@testable import RafuCore

@Suite("The hint about another voice")
struct VoiceOtherVoiceHintTests {
    private func shown(
        _ decisions: [VoiceHearingFacts.Decision], every step: Duration = .seconds(5)
    ) -> [Int] {
        var hint = VoiceOtherVoiceHint()
        return decisions.indices.filter {
            hint.note(decisions[$0], at: step * $0, canShow: true)
        }
    }

    @Test("It comes with the third sound in one minute, and one time in a session")
    func thirdSound() {
        #expect(shown([.otherVoice, .quietSound, .otherVoice, .quietSound, .quietSound]) == [2])
        #expect(shown(Array(repeating: .quietSound, count: 8), every: .seconds(31)) == [])
        #expect(shown(Array(repeating: .quietSound, count: 40)) == [2])
    }

    @Test("The user, Rafu and a click are no other voice")
    func otherDecisions() {
        #expect(shown([.heard, .ownVoice, .noText, .userWords, .timedOut, .resumedNoSound]) == [])
        #expect(shown([.quietSound, .heard, .quietSound, .noText, .quietSound]) == [4])
    }

    @Test("When something else shows, it waits for the next sound")
    func waits() {
        var hint = VoiceOtherVoiceHint()
        for second in 0..<4 {
            let isDue = hint.note(.quietSound, at: .seconds(second), canShow: false)
            #expect(!isDue)
        }
        let isDue = hint.note(.quietSound, at: .seconds(4), canShow: true)
        #expect(isDue)
    }
}
