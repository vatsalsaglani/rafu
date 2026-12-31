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

    @Test("60% of the words decide")
    func ownVoice() {
        let spoken = ["Shall I stop Codex? Say yes or no."]
        #expect(VoiceOwnVoiceFilter.isOwnVoice(heard: "say yes", spoken: spoken))
        #expect(VoiceOwnVoiceFilter.isOwnVoice(heard: "Yes.", spoken: spoken))
        #expect(VoiceOwnVoiceFilter.isOwnVoice(heard: "shall I stop the coder", spoken: spoken))
        #expect(!VoiceOwnVoiceFilter.isOwnVoice(heard: "open the other board", spoken: spoken))
        #expect(!VoiceOwnVoiceFilter.isOwnVoice(heard: "", spoken: spoken))
        #expect(!VoiceOwnVoiceFilter.isOwnVoice(heard: "yes", spoken: []))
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
