import Foundation
import Testing

@testable import RafuCore

// The lines of the session files are those of a capture on 2026-12-31 with invented
// text, shortened to the keys that the readers use.

private let good = "```rafu\nsteps: Plan of a small garden\n- Dig the ground | 2 h\n```"
private let wrong = "```rafu\ngarden: Plan of a small garden\n- Dig the ground | 2 h\n```"
private let wrongToo = "```rafu\nchoice\nground | Dig first\nseeds | Plant first\n```"
private let captured =
    "Rafu could not draw a view block of your last reply. Block 1, line 2: a step needs a mark (+, >, -, x or !) at the start of its row. Write only the corrected rafu block now, complete, with no other text. Do not write the rest of your reply again."

@Suite("The note about a view that Rafu cannot draw")
struct ChatViewCheckNoteTests {
    @Test("It names the block and the line, and holds no word of the agent")
    func words() throws {
        let note = try #require(ChatViewCheckNote.text(for: "Text.\n\n\(good)\n\n\(wrong)"))
        #expect(
            note
                == "Rafu could not draw a view block of your last reply. Block 2, line 1: The first line must start with one of these kinds: facts, tests, steps, files, compare, chart, timeline, choice, link, show, view. Write only the corrected rafu block now, complete, with no other text. Do not write the rest of your reply again."
        )
        #expect(!note.contains("garden") && !note.contains("\n"))
        #expect(ChatViewCheckNote.blocks(in: note) == [2])
    }

    @Test("Several blocks, in the order of the reply")
    func several() throws {
        let note = try #require(ChatViewCheckNote.text(for: "\(wrong)\nA\n\(good)\n\(wrongToo)"))
        #expect(note.contains("Write only the 2 corrected rafu blocks now"))
        #expect(ChatViewCheckNote.blocks(in: note) == [1, 3])
    }

    @Test("No rule holds a word of the reply, and the longest note stays small")
    func size() throws {
        #expect(!ChatViewBlockError.unknownKind("secret").rule.contains("secret"))
        let reply = Array(repeating: wrong, count: ChatViewLimits.viewsPerReply)
            .joined(separator: "\n")
        let note = try #require(ChatViewCheckNote.text(for: reply))
        #expect(note.utf8.count <= ChatViewCheckNote.maximumBytes)
        #expect(
            ChatViewCheckNote.blocks(in: note) == Array(1...ChatViewLimits.viewsPerReply))
    }

    @Test("No note for what the agent cannot correct or need not correct")
    func none() {
        // A step with no mark is a good block since the forgiving reader.
        let repaired = "```rafu\nsteps: Plan\nDig the ground | 2 h\nPlant the seeds | 1 h\n```"
        let tooMany = Array(repeating: good, count: ChatViewLimits.viewsPerReply + 1)
            .joined(separator: "\n")
        let long = wrong + String(repeating: "x", count: ChatViewLimits.replyBytes)
        let hidesText = "```rafu\nsteps: Plan\n- Dig\n\nThis text is important."
        for reply in ["", "Text.", good, repaired, tooMany, long, hidesText] {
            #expect(ChatViewCheckNote.text(for: reply) == nil)
        }
        #expect(ChatViewCheckNote.text(for: "```rafu\nsteps: Plan\n- Dig") != nil)
    }

    @Test("The captured note is a note, also when a terminal broke its line")
    func capture() {
        #expect(ChatViewCheckNote.blocks(in: captured) == [1])
        #expect(
            ChatViewCheckNote.blocks(in: captured.replacing(" Block", with: "\n  Block")) == [1])
        #expect(ChatViewCheckNote.blocks(in: "Why? " + captured) == nil)
        #expect(ChatViewCheckNote.blocks(in: "Rafu could not draw a view block.") == nil)
        #expect(ChatViewCheckNote.blocks(in: "") == nil)
    }
}

@Suite("A corrected view goes in the place of the wrong one")
struct ChatViewCorrectionTests {
    private func events(_ kinds: [ChatEvent.Kind]) -> [ChatEvent] {
        kinds.enumerated().map {
            ChatEvent(
                id: .init(sessionID: "s", line: UInt64($0.offset)), order: UInt64($0.offset),
                timestamp: nil, kind: $0.element, folder: nil)
        }
    }

    private func apply(_ kinds: ChatEvent.Kind...) -> [ChatEvent] {
        ChatViewCorrection.applied(to: events(kinds))
    }

    private func reply(_ text: String) -> ChatEvent.Kind { .agentReply(text: text) }

    @Test("The new block takes the place of the wrong one, and nothing more shows")
    func corrected() throws {
        let result = apply(
            reply("Before.\r\n\r\n\(wrong)\r\n\r\nAfter."), .viewCheck(blocks: [1]),
            .thinking(text: "I see."), reply(good), .userMessage(text: "Thanks", attachments: []))
        #expect(result.count == 3)
        #expect(result[0].kind == reply("Before.\r\n\r\n\(good)\r\n\r\nAfter."))
        #expect(result[0].viewCheck == .corrected(first: [1: wrong]))
        #expect(result[0].id.line == 0)
    }

    @Test("A short sentence round the block goes away")
    func sentence() {
        let result = apply(
            reply(wrong), .viewCheck(blocks: [1]), reply("Here it is:\n\n\(good)\n"))
        #expect(result.map(\.kind) == [reply(good)])
    }

    @Test("Each block goes to its own place")
    func several() {
        let other = "```rafu\nchart: Hours\nDig | 2 h\nPlant | 1 h\n```"
        let result = apply(
            reply("\(wrong)\nA\n\(good)\nB\n\(wrongToo)"), .viewCheck(blocks: [1, 3]),
            reply("\(good)\n\n\(other)"))
        #expect(result.map(\.kind) == [reply("\(good)\nA\n\(good)\nB\n\(other)")])
        #expect(result[0].viewCheck == .corrected(first: [1: wrong, 3: wrongToo]))
    }

    @Test("While the agent writes, the reply says so")
    func asked() {
        let result = apply(
            reply(wrong), .viewCheck(blocks: [1]),
            .step(ChatStep(callID: "1", toolName: "Read", summary: "a")))
        #expect(result.count == 2)
        #expect(result[0].viewCheck == .asked(blocks: [1]))
    }

    @Test("A second wrong block, then the button, then a good one")
    func again() {
        let two: [ChatEvent.Kind] = [reply(wrong), .viewCheck(blocks: [1]), reply(wrongToo)]
        let failed = ChatViewCorrection.applied(to: events(two))
        #expect(failed.map(\.kind) == [reply(wrongToo)])
        #expect(failed[0].viewCheck == .corrected(first: [1: wrong]))
        let waits = ChatViewCorrection.applied(to: events(two + [.viewCheck(blocks: [1])]))
        #expect(waits[0].viewCheck == .asked(blocks: [1]))
        let done = ChatViewCorrection.applied(
            to: events(two + [.viewCheck(blocks: [1]), reply(good)]))
        #expect(done.map(\.kind) == [reply(good)])
        #expect(done[0].viewCheck == .corrected(first: [1: wrong]))
    }

    @Test("Rafu never hides an answer that is more than the blocks")
    func notMerged() {
        let long = good + "\n\n" + String(repeating: "More words. ", count: 20)
        for answer in ["No, I cannot do that.", "\(good)\n\(good)", long] {
            let result = apply(reply(wrong), .viewCheck(blocks: [1]), reply(answer))
            #expect(result.map(\.kind) == [reply(wrong), reply(answer)])
            #expect(result.allSatisfy { $0.viewCheck == nil })
        }
        // A message of the user has another answer.
        let message = ChatEvent.Kind.userMessage(text: "Stop", attachments: [])
        let result = apply(reply(wrong), .viewCheck(blocks: [1]), message, reply(good))
        #expect(result.map(\.kind) == [reply(wrong), message, reply(good)])
        // The note names a good block, or one that is not there.
        for block in [1, 4] {
            let result = apply(reply(good), .viewCheck(blocks: [block]), reply(good))
            #expect(result.map(\.kind) == [reply(good), reply(good)])
        }
    }

    @Test("A block with no end line gets one")
    func noEndLine() {
        let open = "Text.\n```rafu\nsteps: Plan\n- Dig"
        let result = apply(reply(open), .viewCheck(blocks: [1]), reply(good))
        #expect(result.map(\.kind) == [reply("Text.\n" + good)])
        let answer = apply(
            reply("\(wrong)\nAfter."), .viewCheck(blocks: [1]), reply(String(good.dropLast(4))))
        #expect(answer.map(\.kind) == [reply("\(good)\nAfter.")])
    }

    @Test("Without a note, the events stay the same")
    func untouched() {
        let all = events([reply(wrong), reply(good)])
        #expect(ChatViewCorrection.applied(to: all) == all)
    }
}

@Suite("The note in the session files")
struct ChatViewCheckReaderTests {
    private func read(_ reader: some ChatLineReader, _ lines: [String]) throws -> [ChatEvent.Kind] {
        var reader = reader
        return try lines.enumerated().flatMap { number, line in
            let entry = try #require(AgentHistoryJSON.object(Data(line.utf8)))
            var events = ChatLineEvents(sessionID: "s", line: UInt64(number))
            reader.read(entry, into: &events)
            return events.events.map(\.kind)
        }
    }

    @Test("Claude Code: the answer of the Stop hook")
    func claude() throws {
        let context =
            #"{"type":"attachment","timestamp":"2026-12-31T06:23:19.000Z","attachment":{"type":"hook_additional_context","content":["\#(captured)"],"hookName":"Stop","toolUseID":"1","hookEvent":"Stop"}}"#
        let success =
            #"{"type":"attachment","attachment":{"type":"hook_success","hookName":"Stop","hookEvent":"Stop","stdout":"\#(captured)"}}"#
        #expect(
            try read(ClaudeCodeChatReader(), [success, context]) == [.viewCheck(blocks: [1])])
        // Other hooks of the user, and other events.
        #expect(
            try read(
                ClaudeCodeChatReader(),
                [
                    context.replacing(
                        "\"hookEvent\":\"Stop\"", with: "\"hookEvent\":\"SessionStart\""),
                    context.replacing("Rafu could", with: "They could"),
                ]
            ).isEmpty)
    }

    @Test("Codex: one of its two lines, with the XML escapes")
    func codex() throws {
        let reason = captured.replacing(">", with: "&gt;")
        let lines = [
            #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"<hook_prompt hook_run_id=\"stop:1:/p/hooks.json\">\#(reason)</hook_prompt>"}]}}"#,
            #"{"type":"event_msg","payload":{"type":"item_completed","item":{"type":"HookPrompt","fragments":[{"text":"\#(captured)"}]}}}"#,
        ]
        #expect(try read(CodexChatReader(), lines) == [.viewCheck(blocks: [1])])
    }

    @Test("The line of the button is no message of the user, in each program")
    func typed() throws {
        #expect(
            try read(
                ClaudeCodeChatReader(),
                [#"{"type":"user","message":{"role":"user","content":"\#(captured)"}}"#])
                == [.viewCheck(blocks: [1])])
        #expect(
            try read(
                CodexChatReader(),
                [
                    #"{"type":"response_item","payload":{"type":"message","role":"user","content":[{"type":"input_text","text":"\#(captured)"}]}}"#
                ]) == [.viewCheck(blocks: [1])])
        #expect(
            try read(
                GrokChatReader(),
                [
                    #"{"role":"user","message":{"content":[{"type":"text","text":"<user_query>\#(captured)</user_query>"}]}}"#
                ]) == [.viewCheck(blocks: [1])])
    }

    @Test("The note confirms the line that Rafu typed")
    func pending() {
        let start = Date(timeIntervalSince1970: 100)
        let message = ChatPendingMessage(text: captured, sentAt: start)
        let event = ChatEvent(
            id: .init(sessionID: "s", line: 4), order: 1, timestamp: start.addingTimeInterval(2),
            kind: .viewCheck(blocks: [1]))
        let result = ChatPendingReconciler.reconcile(
            [message], with: [event], now: start.addingTimeInterval(3))
        #expect(result.map(\.state) == [.recorded(event.id)])
        let other = ChatPendingMessage(text: "Hello", sentAt: start)
        #expect(
            ChatPendingReconciler.reconcile(
                [other], with: [event], now: start.addingTimeInterval(3)
            ).map(\.state) == [.waiting])
    }

    @Test("Another agent reads the whole reply with the corrected view")
    func lastReply() throws {
        func assistant(_ text: String) -> String {
            let text = text.replacing("\n", with: "\\n")
            return
                #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"\#(text)"}]}}"#
        }
        let file = FileManager.default.temporaryDirectory
            .appending(path: "rafu-view-check-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        let lines = [
            assistant("Old."), assistant("Text.\n\(wrong)"),
            #"{"type":"attachment","attachment":{"type":"hook_additional_context","content":["\#(captured)"],"hookEvent":"Stop"}}"#,
            assistant(good),
        ]
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: file)
        let lookup = ChatLastReply.read(
            ChatSessionRef(program: .claudeCode, sessionID: "s", fileURL: file),
            windows: ChatLastReply.windows)
        #expect(lookup == .found(ChatLastReply(text: "Text.\n\(good)", timestamp: nil)))
    }
}
