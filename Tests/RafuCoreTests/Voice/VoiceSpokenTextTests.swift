import Testing

@testable import RafuCore

@Suite("The text a voice speaks")
struct VoiceSpokenTextTests {
    @Test("No tag ever reaches a voice, for both voices, wherever it sits")
    func effectTagsStripped() {
        #expect(
            VoiceSpokenText.prepare("<laugh> That is funny.", for: .natural) == "That is funny.")
        #expect(
            VoiceSpokenText.prepare("<laugh> That is funny.", for: .apple) == "That is funny.")
        #expect(
            VoiceSpokenText.prepare("Wait, <SIGH> this failed again.", for: .natural)
                == "Wait, this failed again.")
        #expect(VoiceSpokenText.prepare("One. <breath> Two.", for: .natural) == "One. Two.")
        #expect(
            VoiceSpokenText.prepare("No tag here at all.", for: .natural) == "No tag here at all.")
    }

    @Test("Version with v")
    func version() {
        #expect(
            VoiceSpokenText.prepare("This build is v0.1.28.", for: .natural)
                == "This build is version 0 point 1 point 28.")
    }

    @Test("Model name with a number")
    func modelName() {
        #expect(
            VoiceSpokenText.prepare("This build is GPT-6.1 Terra.", for: .natural)
                == "This build is G P T 6 point 1 Terra.")
    }

    @Test("Dollars below one cent")
    func subCent() {
        #expect(
            VoiceSpokenText.prepare("It cost $0.0006 today.", for: .natural)
                == "It cost 0 point 0 0 0 6 dollars today.")
    }

    @Test("Dollars and cents")
    func dollarsAndCents() {
        #expect(
            VoiceSpokenText.prepare("That is $1.25 total.", for: .natural)
                == "That is 1 dollar and 25 cents total.")
        #expect(VoiceSpokenText.prepare("$1.00 even.", for: .natural) == "1 dollar even.")
        #expect(
            VoiceSpokenText.prepare("$2.01 only.", for: .natural) == "2 dollars and 1 cent only.")
    }

    @Test("File name")
    func fileName() {
        #expect(
            VoiceSpokenText.prepare("Open VoiceSession.swift now.", for: .natural)
                == "Open VoiceSession dot swift now.")
        #expect(
            VoiceSpokenText.prepare("See plan.md for it.", for: .natural)
                == "See plan dot M D for it.")
    }

    @Test("Names the first spike heard dropped or wrong")
    func names() {
        #expect(VoiceSpokenText.prepare("Run agy now.", for: .natural) == "Run A G Y now.")
        #expect(
            VoiceSpokenText.prepare("Ask Khadi about it.", for: .natural) == "Ask Kah-dee about it."
        )
    }

    @Test("A text with no match of any rule comes back the same, apart from the tag strip")
    func noMatch() {
        let text = "How many agents are waiting? Assume it is three."
        #expect(VoiceSpokenText.prepare(text, for: .natural) == text)
        #expect(VoiceSpokenText.prepare(text, for: .apple) == text)
    }

    @Test("A rule for the natural voice only does not change the Apple text")
    func appleUnaffected() {
        let text = "This build is GPT-6.1 Terra, v0.1.28, costs $1.25, see plan.md, ask agy."
        #expect(VoiceSpokenText.prepare(text, for: .apple) == text)
        #expect(VoiceSpokenText.prepare(text, for: .natural) != text)
    }

    @Test("A second prepare on the output changes nothing more")
    func idempotent() {
        let text = "GPT-6.1 Terra costs $0.0006, or $1.25, see plan.md, ask agy and Khadi, v0.1.28."
        let once = VoiceSpokenText.prepare(text, for: .natural)
        let twice = VoiceSpokenText.prepare(once, for: .natural)
        #expect(once == twice)
    }

    @Test("A long text with many matches ends in bounded time and length")
    func bounded() {
        let text = String(repeating: "agy $1.25 v0.1.28 plan.md GPT-6.1 Terra Khadi ", count: 20)
        #expect(text.count > 300)
        let result = VoiceSpokenText.prepare(text, for: .natural)
        #expect(result.count <= 300)
    }

    @Test("An answer that holds only a tag gives no piece: prepare, then cut, finds nothing to say")
    func onlyATagGivesNoPiece() {
        #expect(VoiceSpokenText.piecesToSpeak("<laugh>", for: .natural) == [])
        #expect(VoiceSpokenText.piecesToSpeak("   ", for: .natural) == [])
        #expect(VoiceSpokenText.piecesToSpeak("", for: .apple) == [])
    }

    @Test("prepare lengthens the text before the cut, so a piece from it can still pass 70 chars")
    func cutRunsAfterPrepareLengthensIt() {
        // 70 characters raw (one piece on its own); "GPT-6.1" becomes
        // "G P T 6 point 1", 78 characters, past the limit: a cut that ran
        // before prepare would miss this and send one over-long piece.
        let text = "Talk to GPT-6.1 about the full plan today, it should go just fine now."
        #expect(text.count == 70)
        let prepared = VoiceSpokenText.prepare(text, for: .natural)
        #expect(prepared.count == 78)
        let pieces = VoiceSpokenText.piecesToSpeak(text, for: .natural)
        #expect(pieces.count > 1)
        for piece in pieces {
            #expect(!piece.isEmpty)
            #expect(piece.count <= 70)
        }
        #expect(pieces.joined(separator: " ") == prepared)
    }

    @Test("A long sentence is cut into more pieces and loses no word")
    func longSentenceKeepsEachWord() {
        let text = (1...60).map { "word\($0)" }.joined(separator: " ")
        #expect(text.count > 300)
        let pieces = VoiceSpokenText.piecesToSpeak(text, for: .natural)
        #expect(pieces.joined(separator: " ") == text && pieces.allSatisfy { $0.count <= 70 })
    }
}
