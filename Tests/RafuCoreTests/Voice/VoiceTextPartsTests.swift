import Foundation
import Testing

@testable import RafuCore

@Suite("Voice text parts")
struct VoiceTextPartsTests {
    // MARK: Sentences

    private func split(_ text: String, size: Int) -> [String] {
        var splitter = VoiceSentenceSplitter()
        var pieces: [String] = []
        var rest = Substring(text)
        while !rest.isEmpty {
            pieces += splitter.push(String(rest.prefix(size)))
            rest = rest.dropFirst(size)
        }
        return pieces + [splitter.finish()].compactMap { $0 }
    }

    @Test("Any size of the deltas gives the same pieces", arguments: [1, 3, 7, 500])
    func sentences(size: Int) {
        #expect(split("Four.", size: size) == ["Four."])
        #expect(
            split("Voice cost $0.05 today. GPT-6.1 did it! \"Really?\" Yes", size: size)
                == ["Voice cost $0.05 today.", "GPT-6.1 did it!", "\"Really?\"", "Yes"])
        #expect(
            split("Ask one, e.g. Codex. Then go", size: size) == [
                "Ask one, e.g. Codex.", "Then go",
            ])
        #expect(split("1. Codex\n2. Terra", size: size) == ["1. Codex", "2. Terra"])
        #expect(split("  \n ", size: size).isEmpty)
    }

    @Test("Only the first piece stops at ten words")
    func longSentence() {
        let words = (1...50).map { "w\($0)" }
        let pieces = split(words.joined(separator: " "), size: 4)
        #expect(pieces.map { $0.split(separator: " ").count } == [10, 30, 10])
        #expect(pieces.joined(separator: " ") == words.joined(separator: " "))
    }

    // MARK: Own voice

    @Test("The longest run from the start is Rafu, and the rest is the user")
    func ownVoice() {
        let played = ["Codex runs the tests now.", "Shall I stop it? Say yes or no."]
        func user(
            _ heard: String, _ sound: VoiceOwnVoiceFilter.Sound = .hold
        ) -> String { VoiceOwnVoiceFilter.userText(heard: heard, played: played, sound: sound) }
        // Echo only, also over the end of a sentence.
        #expect(user("runs the tests") == "")
        #expect(user("Tests now, shall I stop it?") == "")
        // Echo, and then the user.
        #expect(user("runs the tests. Stop that!") == "Stop that!")
        #expect(user("Codex runs the don't do it") == "don't do it")
        // Words that Rafu said somewhere are no echo.
        #expect(user("Can you stop it?") == "Can you stop it?")
        #expect(user("now the tests", .noHold) == "now the tests")
        #expect(user("open the other board") == "open the other board")
        // One word is a run only when nothing else was heard.
        #expect(user("tests") == "" && user("Tests, show me") == "Tests, show me")
        #expect(user("") == "" && user(" … ") == "")
        #expect(
            VoiceOwnVoiceFilter.userText(heard: " Yes. ", played: [], sound: .noHold) == "Yes.")
    }

    /// The pairs are from the real models, with made voices.
    @Test("A cut echo that was heard a little wrong is Rafu, and a command never is")
    func ownVoiceNearly() {
        let played = [
            "Codex runs the tests now, and Terra waits for your answer.",
            "There are four agents on this board.", "I opened the note. Do not stop it.",
        ]
        func user(
            _ heard: String, _ sound: VoiceOwnVoiceFilter.Sound = .hold
        ) -> String { VoiceOwnVoiceFilter.userText(heard: heard, played: played, sound: sound) }
        for text in ["X runs", "Codec", "R four", "I hope.", "Open the note."] {
            #expect(user(text) == "", "\(text)")
            #expect(user(text, .wentOnAfterHold) == text && user(text, .noHold) == text)
        }
        // Other words, a word with fewer than four letters, and commands.
        for text in ["Hello", "What is that", "Hey", "Show me Codex", "Codec no", "Wait, R four"] {
            #expect(user(text) == text, "\(text)")
        }
        // With no hold: only a longer text.
        #expect(user("Kodex runs the test now and terror", .noHold) == "")
        #expect(user("Codex runs the other tests first", .noHold) != "")
    }

    @Test("A command in a hold is the user, also when Rafu just said that word")
    func ownVoiceCommands() {
        let played = ["Shall I stop it? Say yes or no."]
        func user(
            _ heard: String, _ sound: VoiceOwnVoiceFilter.Sound
        ) -> String { VoiceOwnVoiceFilter.userText(heard: heard, played: played, sound: sound) }
        for text in ["Stop.", "no", "wait, wait", "okay stop", "Hey Rafu, cancel please"] {
            #expect(user(text, .hold) == text && user(text, .wentOnAfterHold) == text)
        }
        #expect(user("no", .noHold) == "" && user("Stop", .noHold) == "")
        #expect(user("yes or no", .hold) == "")
        // The sound went on after the echo: the command stays, and its rest.
        #expect(user("yes or no", .wentOnAfterHold) == "no")
        #expect(user("shall I stop it", .wentOnAfterHold) == "stop it")
        #expect(user("say yes", .wentOnAfterHold) == "")
        #expect(user("please", .hold) == "please" && user("yes", .hold) == "")
    }

    // MARK: Yes and no

    @Test(
        "A yes needs words of the list only",
        arguments: [
            "yes", "Yes.", "Yes, go ahead!", "allow it", "Do it, please.", "go ahead Rafu",
            "yes yes",
        ])
    func yes(text: String) { #expect(VoiceSpokenAnswer(text) == .yes) }

    @Test(
        "A no",
        arguments: [
            "no", "No, cancel that.", "stop", "do not", "Don't do it", "don\u{2019}t",
            "no, do not allow it",
        ])
    func no(text: String) { #expect(VoiceSpokenAnswer(text) == .no) }

    @Test(
        "All else is no answer",
        arguments: [
            "", "please", "yes but wait", "yes no", "no, do it", "do not stop", "yes do not",
            "yesterday", "I said yes", "allow all", "know",
        ])
    func neither(text: String) { #expect(VoiceSpokenAnswer(text) == nil) }

    // MARK: History

    @Test("Six earlier turns, and only old results are cut")
    func historyLimit() {
        var history = VoiceTextHistory()
        let long = String(repeating: "ä", count: 3_000)
        let turn: [VoiceTextItem] = [
            .user("u"), .call(callID: "c", name: "n", argumentsJSON: "{}"),
            .output(callID: "c", output: long), .assistant("a"),
        ]
        for index in 0..<9 { history.add(turn: [.user("\(index)")]) }
        #expect(history.items(with: []).count == VoiceTextHistory.maximumTurns)
        #expect(history.items(with: []).first == .user("3"))
        history.add(turn: turn)
        let items = history.items(with: turn)
        #expect(items.suffix(4) == turn[...])
        guard case .output(_, let cut) = items[items.count - 6] else {
            Issue.record("no output")
            return
        }
        #expect(cut.utf8.count <= VoiceTextHistory.maximumOldOutputBytes)
        #expect(cut.hasSuffix("ä [cut]"))
        history.add(turn: [])
        #expect(history.turns.count == VoiceTextHistory.maximumTurns)
    }

    @Test("The note of an interruption goes one time, and the six turns stay")
    func historyInterruption() {
        var history = VoiceTextHistory()
        for index in 0..<6 { history.add(turn: [.user("\(index)")]) }
        history.interrupted(after: ["One.", "Two."])
        history.interrupted(after: ["Say \"yes\" [now].", "Three."])
        #expect(history.items(with: []).count == 6)
        let note = history.takeInterruption()
        #expect(
            note
                == "[You were interrupted. The user heard: \"Say 'yes' (now). Three.\". The rest was "
                + "not said.]")
        #expect(history.takeInterruption() == nil)
        history.keep(interruption: note)
        #expect(history.takeInterruption() == note)
        // The end of a long answer.
        let long = VoiceTextNotes.interruption(after: [String(repeating: "word ", count: 500)])
        #expect(long.count < VoiceTextNotes.maximumHeard + 100 && long.contains("\"…"))
    }

    @Test("Each call has one result, also when it comes late or never")
    func historyCalls() {
        var history = VoiceTextHistory()
        let call = VoiceTextItem.call(callID: "c", name: "n", argumentsJSON: "{}")
        history.add(turn: [.user("u"), call])
        #expect(
            history.items(with: []) == [
                .user("u"), call, .output(callID: "c", output: VoiceTextHistory.stillRuns),
            ])
        history.add(output: "late", callID: "c")
        history.add(output: "twice", callID: "c")
        history.add(output: "unknown", callID: "x")
        #expect(
            history.items(with: []) == [.user("u"), call, .output(callID: "c", output: "late")])
    }
}
