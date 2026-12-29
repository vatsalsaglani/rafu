import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Replies with views, from the events to the rows")
@MainActor
struct ChatReadReplyTests {
    nonisolated static let facts = "```rafu\nfacts\na | 1\nb | 2\n```"
    nonisolated static let choice = "```rafu\nchoice: Which?\na | A\nb | B\n```"

    private func id(_ line: UInt64) -> ChatEvent.ID { .init(sessionID: "s", line: line) }

    private func content(
        _ kinds: [ChatEvent.Kind], pending: [ChatPendingMessage] = [],
        program: ChatProgram? = .claudeCode
    ) async -> ChatConversationContent {
        let events = ChatFixtures.events(kinds)
        let reader = ChatReplyReader()
        let replies = await withCheckedContinuation { done in
            reader.read(events, program: program, cache: ChatReadReplyCache()) {
                done.resume(returning: $0)
            }
        }
        return ChatRowMapper(events: events, pending: pending, program: program)
            .content(replies: replies)
    }

    @Test("A reply with a block has its parts, and any other row is as before")
    func parts() async throws {
        let text = "Before\n\n\(Self.facts)\n\nAfter"
        let kinds: [ChatEvent.Kind] = [
            .userMessage(text: "```rafu\nfacts\na | 1\nb | 2\n```", attachments: []),
            .agentReply(text: "Only words"), .agentReply(text: text),
            .agentReply(text: "> ```rafu\n> facts\n> ```"),
        ]
        let rows = await content(kinds).rows
        #expect(rows.map(\.parts.count) == [0, 0, 3, 0])
        #expect(rows[2].content == .reply(text: text, isMarkdown: true))
        guard case .view(let block, let source) = rows[2].parts[1] else {
            Issue.record("no view")
            return
        }
        #expect(block.kind == .facts && source == Self.facts)
        // Without the reader each reply is the text of today.
        let plain = ChatRowMapper(events: ChatFixtures.events(kinds)).content().rows
        #expect(plain.map(\.parts.count) == [0, 0, 0, 0])
    }

    @Test("The directives of Codex go before the blocks are read")
    func codex() async {
        let directive = #"::browser-complete{title="Opened"}"#
        let text = "Done.\n\(directive)\n\(Self.facts)\n\(directive)"
        let rows = await content([.agentReply(text: text)], program: .codex).rows
        #expect(rows.first?.content == .reply(text: "Done.\n\(Self.facts)", isMarkdown: true))
        #expect(rows.first?.parts.count == 2)
        #expect(rows.first?.parts.first == .text("Done."))
        let other = await content([.agentReply(text: text)], program: .claudeCode).rows
        #expect(other.first?.parts.count == 3)
    }

    @Test("Each reply is read one time, and a reply with no block at no time")
    func reader() async {
        let reader = ChatReplyReader()
        let cache = ChatReadReplyCache()
        var events = ChatFixtures.events([
            .agentReply(text: "Words"), .agentReply(text: Self.facts), .notice("n"),
        ])
        func read(_ program: ChatProgram? = .codex) async -> [ChatEvent.ID: ChatReadReply] {
            await withCheckedContinuation { done in
                reader.read(events, program: program, cache: cache) { done.resume(returning: $0) }
            }
        }
        #expect(reader.unread(in: events, program: .codex, cache: cache).map(\.id.line) == [1])
        #expect(await read().count == 1)
        #expect(reader.unread(in: events, program: .codex, cache: cache).isEmpty)
        // Nothing to read: the answer comes in the same step.
        var isShown = false
        reader.read(events, program: .codex, cache: cache) { _ in isShown = true }
        #expect(isShown)
        // Another program or another text is another reply.
        #expect(reader.unread(in: events, program: nil, cache: cache).count == 1)
        events[1] = ChatEvent(
            id: events[1].id, order: 1, timestamp: nil,
            kind: .agentReply(text: Self.facts + "\nMore"))
        #expect(await read().values.first?.parts.count == 2)
        // The view of another agent finds it in the cache of the window.
        #expect(ChatReplyReader().unread(in: events, program: .codex, cache: cache).isEmpty)
        // An event that is gone leaves nothing.
        events.removeAll()
        #expect(await read().isEmpty)
    }

    @Test("A later call takes the place of one that still reads")
    func replaced() async {
        let reader = ChatReplyReader()
        let cache = ChatReadReplyCache()
        let events = ChatFixtures.events([.agentReply(text: Self.facts)])
        var shown: [String] = []
        await withCheckedContinuation { done in
            reader.read(events, program: nil, cache: cache) { _ in shown.append("first") }
            reader.read(events, program: nil, cache: cache) { _ in
                shown.append("second")
                done.resume()
            }
        }
        #expect(shown == ["second"])
    }

    @Test("The cache of a window has two limits and keeps the replies in use")
    func cache() {
        let cache = ChatReadReplyCache()
        func reply(_ text: String) -> ChatReadReply { ChatReadReply(source: text, program: nil) }
        for line in 0..<32 { cache.add(reply("\(line)"), for: id(UInt64(line))) }
        #expect(cache.reply(id(0), "0", nil) != nil)
        cache.add(reply("new"), for: id(99))
        #expect(cache.count == ChatReadReplyCache.replyLimit)
        #expect(cache.reply(id(0), "0", nil) != nil && cache.reply(id(1), "1", nil) == nil)
        #expect(cache.reply(id(0), "other", nil) == nil)
        for line in UInt64(100)..<120 {
            cache.add(reply(String(repeating: "a", count: 20_000)), for: id(line))
        }
        #expect(cache.byteCount <= ChatReadReplyCache.byteLimit && cache.count == 6)
    }

    @Test("Only the last reply with no message of the user after it has an open question")
    func openQuestion() async {
        let ask = ChatEvent.Kind.agentReply(text: Self.choice)
        func open(_ kinds: [ChatEvent.Kind], pending: [ChatPendingMessage] = []) async -> [Bool] {
            let content = await content(kinds, pending: pending)
            return content.rows.flatMap { row in
                row.parts.compactMap { part in
                    guard case .view(let block, _) = part, block.kind == .choice else { return nil }
                    return content.turn.choice(block, in: row.id) == .open(marked: nil)
                }
            }
        }
        let user = ChatEvent.Kind.userMessage(text: "First the tests", attachments: [])
        #expect(await open([ask]) == [true])
        #expect(await open([ask, ask]) == [false, true])
        #expect(await open([ask, user]) == [false])
        #expect(await open([ask, .agentReply(text: "Done")]) == [false])
        let sent = ChatPendingMessage(text: "b", sentAt: ChatFixtures.time(9))
        #expect(await open([ask], pending: [sent]) == [false])
        // The agent did not get this one.
        let failed = ChatPendingMessage(
            text: "b", sentAt: ChatFixtures.time(9), state: .notSent("No terminal"))
        #expect(await open([ask], pending: [failed]) == [true])
    }

    @Test("A block with no end line is unfinished only in the last turn")
    func unfinished() async {
        let part = ChatEvent.Kind.agentReply(text: "A\n```rafu\nsteps\n+ a")
        let user = ChatEvent.Kind.userMessage(text: "Go", attachments: [])
        let step = ChatEvent.Kind.notice("n")
        #expect(await content([user, part, step]).turn.unfinished.count == 1)
        #expect(await content([part, user]).turn.unfinished.isEmpty)
        #expect(await content([user, .agentReply(text: Self.facts)]).turn.unfinished.isEmpty)
        #expect(AgentCardStatus.working.isInTurn && AgentCardStatus.needsYou(.approval).isInTurn)
        #expect(!AgentCardStatus.done.isInTurn && !AgentCardStatus.background(1).isInTurn)
    }

    @Test("A look that the user chose wins over the word of the agent")
    func looks() {
        #expect(AppearanceReplyViews.agent.look(for: nil) == .tint)
        for wanted in ChatViewLook.allCases {
            #expect(AppearanceReplyViews.agent.look(for: wanted) == wanted)
            #expect(AppearanceReplyViews.tint.look(for: wanted) == .tint)
            #expect(AppearanceReplyViews.card.look(for: wanted) == .card)
            #expect(AppearanceReplyViews.flat.look(for: wanted) == .flat)
        }
    }

    @Test("Nothing prints the text of a reply")
    func redaction() {
        let reply = ChatReadReply(source: "secret\n\(Self.facts)", program: nil)
        #expect(!"\(reply) \([1: reply])".contains("secret"))
    }

    @Test("On the board each block is its plain text")
    func board() {
        var reader = CanvasReplyReader(
            firstLook: ChatFixtures.time(-1), appStart: ChatFixtures.time(-1))
        let events = ChatFixtures.events([
            .userMessage(text: "Go", attachments: []),
            .agentReply(text: "**Done**\n\n\(Self.facts)"), .agentReply(text: "Only words"),
        ])
        let items = reader.read(
            events, pending: [], program: .claudeCode, card: CanvasCardID(),
            now: ChatFixtures.time(5))
        #expect(items.map(\.text) == ["**Done**\n\na: 1\nb: 2", "Only words"])
        #expect(items.map(\.parts.count) == [2, 0])
        #expect(items.first?.line == "Done a: 1 b: 2")
    }

    /// A full buffer: 1,000 events, 2 MiB, views in each fifth reply.
    nonisolated static func fullBuffer(hasViews: Bool) -> [ChatEvent] {
        let block = """
            ```rafu
            steps: Release 0.1.41-beta
            + Build | 6 min 12 s
            x Tests | 2 failed
            - Sign and send to Apple
            - Publish on GitHub
            ```

            ```rafu
            facts card: Review
            x Must correct | 1
            ! Can be better | 2
            + New tests | 212, all pass
            ```
            """
        return ChatFixtures.events(
            (0..<1_000).map { index in
                let isView = hasViews && index % 5 == 0
                let head = "Reply \(index) with **some** words.\n\n" + (isView ? block : "")
                return .agentReply(
                    text: head + "\n\n"
                        + String(repeating: "word ", count: (2_097 - head.utf8.count) / 5))
            })
    }

    /// Only the reading: not the wait for the main actor after it.
    @concurrent nonisolated private static func timedRead(
        _ requests: [ChatReplyReader.Request]
    ) async -> ([ChatReadReply], Duration) {
        let clock = ContinuousClock()
        let start = clock.now
        let read = await ChatReplyReader.read(requests)
        return (read, clock.now - start)
    }

    @Test("Numbers for a full buffer: the main actor only searches")
    func numbers() async {
        let clock = ContinuousClock()
        func text(_ time: Duration) -> String {
            (time / .milliseconds(1)).formatted(.number.precision(.fractionLength(2))) + " ms"
        }
        for hasViews in [false, true] {
            let events = Self.fullBuffer(hasViews: hasViews)
            let reader = ChatReplyReader()
            let cache = ChatReadReplyCache()
            var requests: [ChatReplyReader.Request] = []
            let search = clock.measure {
                requests = reader.unread(in: events, program: .claudeCode, cache: cache)
            }
            #expect(requests.count == (hasViews ? 200 : 0))
            let (read, parse) = await Self.timedRead(requests)
            #expect(read.allSatisfy { $0.parts.count == 4 })
            let all: [ChatEvent.ID: ChatReadReply] = await withCheckedContinuation { done in
                reader.read(events, program: .claudeCode, cache: cache) {
                    done.resume(returning: $0)
                }
            }
            let again = clock.measure {
                requests = reader.unread(in: events, program: .claudeCode, cache: cache)
            }
            #expect(requests.isEmpty)
            let mapper = ChatRowMapper(events: events, program: .claudeCode)
            var rows = 0
            let map = clock.measure { rows = mapper.content(replies: all).rows.count }
            #expect(rows == 1_000)
            print(
                "RAFU-NUMBERS views \(hasViews): first search (main) \(text(search)), "
                    + "parse of 200 replies (not main) \(text(parse)), "
                    + "each later update (main) \(text(again)), rows (main) \(text(map))")
        }
    }
}
