import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Replies on the board: which replies are for the user")
struct CanvasReplyReaderTests {
    /// Rafu starts at minute 10 and looks at the conversation at minute 20.
    private static let appStart = ChatFixtures.time(10)
    private static let firstLook = ChatFixtures.time(20)
    private let card = CanvasCardID()

    private struct Log {
        var events: [ChatEvent] = []
        var pending: [ChatPendingMessage] = []
        let session: String
        let hasTimes: Bool

        init(session: String = "s", hasTimes: Bool = true) {
            self.session = session
            self.hasTimes = hasTimes
        }

        mutating func add(_ kind: ChatEvent.Kind, at minute: Int) {
            let line = UInt64(events.count + 1)
            events.append(
                ChatEvent(
                    id: .init(sessionID: session, line: line), order: line,
                    timestamp: hasTimes ? ChatFixtures.time(minute) : nil, kind: kind))
        }

        /// A line that Rafu typed for `author`, and that the file now has.
        mutating func type(
            _ text: String, by author: ChatPendingMessage.Author, at minute: Int
        ) {
            add(.userMessage(text: text, attachments: []), at: minute)
            pending.append(
                ChatPendingMessage(
                    text: text, author: author, sentAt: ChatFixtures.time(minute),
                    state: .recorded(events[events.count - 1].id)))
        }

        mutating func ask(_ text: String = "Do it.", at minute: Int) {
            add(.userMessage(text: text, attachments: []), at: minute)
        }

        mutating func answer(_ text: String, at minute: Int) {
            add(.agentReply(text: text), at: minute)
        }

        mutating func receive(from name: String, at minute: Int) {
            add(
                .peerMessage(
                    ChatPeerMessage(
                        direction: .received, peerName: name, text: "From \(name).",
                        state: .delivered, form: .channelUserLine)), at: minute)
        }
    }

    private func reader() -> CanvasReplyReader {
        CanvasReplyReader(firstLook: Self.firstLook, appStart: Self.appStart)
    }

    private func read(
        _ reader: inout CanvasReplyReader, _ log: Log, program: ChatProgram = .claudeCode
    ) -> [CanvasReplyItem] {
        reader.read(
            log.events, pending: log.pending, program: program, card: card,
            now: ChatFixtures.time(99))
    }

    @Test("Each block of an answer is one item, and it comes one time")
    func blocks() {
        var reader = reader()
        var log = Log()
        #expect(read(&reader, log).isEmpty)
        log.ask(at: 21)
        log.answer("First.", at: 22)
        #expect(read(&reader, log).map(\.text) == ["First."])
        log.add(.step(ChatStep(callID: "1", toolName: "Read", summary: "a")), at: 23)
        log.answer("Second.", at: 24)
        #expect(read(&reader, log).map(\.text) == ["Second."])
        #expect(read(&reader, log).isEmpty)
    }

    @Test("A line from before the look is old, but its prompt addresses the agent")
    func oldLines() {
        var reader = reader()
        var log = Log()
        log.ask(at: 11)
        log.answer("Old.", at: 12)
        // The file comes in parts after the first look.
        #expect(read(&reader, log).isEmpty)
        log.answer("Also old.", at: 13)
        #expect(read(&reader, log).isEmpty)
        #expect(reader.isAddressed)
        log.answer("New.", at: 21)
        #expect(read(&reader, log).map(\.text) == ["New."])
    }

    @Test("A prompt of an earlier run of Rafu does not address the agent")
    func earlierRun() {
        var reader = reader()
        var log = Log()
        log.ask(at: 1)
        log.answer("To an agent.", at: 22)
        #expect(read(&reader, log).isEmpty)
    }

    @Test("Only the agent that the user addressed shows, also after a message of an agent")
    func addressedAgents() {
        var claude = reader()
        var codex = reader()
        var claudeLog = Log(session: "claude")
        var codexLog = Log(session: "codex")

        // The user asks Claude. Claude asks Codex. Codex answers Claude.
        claudeLog.ask(at: 21)
        claudeLog.answer("I ask Codex.", at: 22)
        #expect(read(&claude, claudeLog).map(\.text) == ["I ask Codex."])
        codexLog.receive(from: "Claude", at: 23)
        codexLog.answer("I looked.", at: 24)
        #expect(read(&codex, codexLog, program: .codex).isEmpty)
        // The message of Codex starts the last turn of Claude.
        claudeLog.receive(from: "Codex", at: 25)
        claudeLog.answer("Codex found the cause.", at: 26)
        let last = read(&claude, claudeLog)
        #expect(last.map(\.text) == ["Codex found the cause."])
        #expect(last.map(\.peerCount) == [1])
        #expect(last.first?.peers.map(\.name) == ["Codex"])
        #expect(last.first?.peers.map(\.isSent) == [false])
        #expect(!codex.isAddressed)

        // The user writes to Codex: from now on it shows.
        codexLog.ask(at: 27)
        codexLog.answer("For you.", at: 28)
        #expect(read(&codex, codexLog, program: .codex).map(\.text) == ["For you."])
    }

    @Test("The board keeps the newest messages between agents, as short lines, and counts all")
    func manyPeers() throws {
        var reader = reader()
        var log = Log()
        log.ask(at: 21)
        for _ in 0..<30 { log.receive(from: "Codex", at: 22) }
        log.answer("Done.", at: 23)
        let item = try #require(read(&reader, log).last)
        #expect(item.peerCount == 30)
        #expect(item.peers.count == CanvasReplyPeer.limit)
        let long = CanvasReplyPeer(
            ChatPeerMessage(
                direction: .sent, peerName: "Codex", text: String(repeating: "SECRET ", count: 900),
                state: .delivered, form: .bridgeLog))
        #expect(long.line.count == CanvasReplyPeer.lineLimit)
        #expect(!"\(long)".contains("SECRET") && !"\(item)".contains("Done"))
    }

    @Test("A prompt that an agent wrote does not address the agent")
    func promptOfAgent() {
        let claude = ChatPendingMessage.Author.agent(cardID: UUID(), name: "Claude")
        var reader = reader()
        var log = Log()
        log.type("Run the tests.", by: claude, at: 21)
        log.answer("They pass.", at: 22)
        #expect(read(&reader, log).isEmpty)
        log.type("And the lint?", by: .user, at: 23)
        log.answer("It is clean.", at: 24)
        #expect(read(&reader, log).map(\.text) == ["It is clean."])
    }

    @Test("The fixed line that tells of a waiting message is not a prompt of the user")
    func linesOfRafu() {
        for name in ["rafu", "rafu-lightning"] {
            for line in [
                AntigravityMessageNote.typedLine(entryName: name),
                GrokMessageNote.typedLine(entryName: name),
                "  " + GrokMessageNote.noteText(entryName: name) + " More.\n",
            ] {
                var reader = reader()
                var log = Log()
                log.ask(line, at: 21)
                log.answer("To an agent.", at: 22)
                #expect(read(&reader, log).isEmpty)
            }
        }
        #expect(!CanvasReplyReader.isLineOfRafu("Read the messages of Rafu."))
    }

    @Test("The text of a subagent, of thinking and of a peer gives no item")
    func otherKinds() {
        var reader = reader()
        var log = Log()
        log.ask(at: 21)
        for kind in ChatFixtures.subagentKinds + ChatFixtures.claudeKinds {
            if case .agentReply = kind { continue }
            log.add(kind, at: 22)
        }
        #expect(read(&reader, log).isEmpty)
    }

    @Test("A reply shows as in the chat")
    func shownText() {
        var reader = reader()
        var log = Log()
        let directive = #"::browser-complete{title="Opened"}"#
        log.ask(at: 21)
        log.answer("Done.\n\n\(directive)", at: 22)
        log.answer(directive, at: 23)
        log.answer(String(repeating: "a", count: ChatRowMapper.markdownByteLimit + 1), at: 24)
        let items = read(&reader, log, program: .codex)
        #expect(items.count == 2)
        #expect(items.first?.text == "Done.")
        #expect(items.map(\.isMarkdown) == [true, false])
    }

    @Test("A session that its source sends again gives nothing again")
    func sessionAgain() {
        var reader = reader()
        var log = Log()
        log.ask(at: 21)
        log.answer("One.", at: 22)
        #expect(read(&reader, log).count == 1)
        var again = log
        again.events = log.events.map {
            ChatEvent(
                id: $0.id, order: $0.order + 50, timestamp: $0.timestamp, kind: $0.kind)
        }
        #expect(read(&reader, again).isEmpty)
        reader.conversationChanged()
        #expect(read(&reader, log).isEmpty)
        log.answer("Two.", at: 23)
        #expect(read(&reader, log).map(\.text) == ["Two."])
    }

    @Test("With no times, the first part is old, except after a line that Rafu typed")
    func noTimes() {
        var reader = reader()
        var log = Log(hasTimes: false)
        log.ask(at: 0)
        log.answer("Old or new.", at: 0)
        #expect(read(&reader, log, program: .grokBuild).isEmpty)
        log.ask(at: 0)
        log.answer("New.", at: 0)
        #expect(read(&reader, log, program: .grokBuild).map(\.text) == ["New."])

        var other = CanvasReplyReader(firstLook: Self.firstLook, appStart: Self.appStart)
        var typed = Log(session: "t", hasTimes: false)
        typed.answer("Old.", at: 0)
        typed.type("Do it.", by: .user, at: 21)
        typed.answer("New.", at: 0)
        #expect(read(&other, typed, program: .grokBuild).map(\.text) == ["New."])
    }

    @Test("The unread events are the newest replies and received messages")
    func unread() {
        var log = Log()
        log.answer("1", at: 21)
        log.answer("2", at: 22)
        log.ask(at: 23)
        log.receive(from: "Codex", at: 24)
        #expect(
            CanvasReplyReader.unread(log.events, count: 2)
                == [log.events[1].id, log.events[3].id])
        #expect(CanvasReplyReader.unread(log.events, count: 0).isEmpty)
        #expect(CanvasReplyReader.unread(log.events, count: 9).count == 3)
    }
}
