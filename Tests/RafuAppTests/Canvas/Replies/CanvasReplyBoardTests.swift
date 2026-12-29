import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// Invented replies, and a board of replies with a time of its own.
nonisolated struct ReplyWorld {
    typealias ID = CanvasReplyGroup.ID

    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    let claude = CanvasCardID()
    let codex = CanvasCardID()
    let neon = CanvasCardID()
    var board = CanvasReplyBoard()
    var context = CanvasReplyBoard.Context(now: Self.start)
    private var line: UInt64 = 0

    init() { context.names = [claude: "Claude", codex: "Codex", neon: "Neon"] }

    static func reply(_ card: CanvasCardID) -> ID { ID(card: card, kind: .reply) }
    static func question(_ card: CanvasCardID) -> ID { ID(card: card, kind: .question) }

    @discardableResult
    mutating func send(_ event: CanvasReplyBoard.Event) -> [CanvasReplyBoard.Effect] {
        board.apply(event, context)
    }

    @discardableResult
    mutating func say(_ card: CanvasCardID, _ text: String = "Done.")
        -> [CanvasReplyBoard.Effect]
    {
        line += 1
        return send(
            .replied(
                CanvasReplyItem(
                    id: .init(sessionID: "s", line: line), card: card, date: context.now,
                    text: text, isMarkdown: true)))
    }

    /// Lets the time go, with a call at each time that the board asks for.
    @discardableResult
    mutating func wait(_ seconds: TimeInterval) -> [CanvasReplyBoard.Effect] {
        let end = context.now.addingTimeInterval(seconds)
        var effects: [CanvasReplyBoard.Effect] = []
        var calls = 0
        while let wake = board.nextWake(context), wake <= end, calls < 100 {
            context.now = max(context.now, wake)
            effects += send(.refresh)
            calls += 1
        }
        #expect(calls < 100, "The board asks again and again")
        context.now = end
        return effects
    }

    /// The requests of the agents, after the time in which a short one shows nothing.
    @discardableResult
    mutating func ask(_ requests: [CanvasCardID: CanvasReplyRequest])
        -> [CanvasReplyBoard.Effect]
    {
        send(.requests(requests)) + wait(CanvasReplyBoard.requestWait)
    }

    mutating func tell(
        _ from: CanvasCardID, _ to: CanvasCardID, _ text: String = "PING", id: UUID = UUID()
    ) {
        send(
            .message(
                CanvasReplyMessage(id: id, from: from, to: to, date: context.now, text: text)))
    }

    mutating func point(_ group: ID?) {
        context.pointerGroup = group
        send(.refresh)
    }

    mutating func typeKey() {
        context.lastKeyAt = context.now
        send(.refresh)
    }

    /// Without the sentences for VoiceOver.
    static func actions(_ effects: [CanvasReplyBoard.Effect]) -> [CanvasReplyBoard.Effect] {
        effects.filter { if case .announce = $0 { false } else { true } }
    }

    static func sentences(_ effects: [CanvasReplyBoard.Effect]) -> [String] {
        effects.compactMap { if case .announce(let text, _) = $0 { text } else { nil } }
    }

    var kinds: [CanvasReplyGroup.Kind] { board.groups.map(\.kind) }
    var cards: [CanvasCardID] { board.groups.map(\.card) }
}

@Suite("Replies on the board: the rules")
struct CanvasReplyBoardTests {
    private static let long = String(repeating: "word ", count: 60)

    // MARK: What opens

    @Test("R1: the first reply is the open sheet, only when nothing else needs the user")
    func firstReplyOpens() {
        var world = ReplyWorld()
        world.say(world.claude)
        #expect(world.board.open == ReplyWorld.reply(world.claude))

        var typing = ReplyWorld()
        typing.context.draftIsEmpty = false
        typing.say(typing.claude)
        #expect(typing.board.open == nil)
        #expect(typing.board.groups.count == 1)

        var away = ReplyWorld()
        away.send(.presence(false))
        away.say(away.claude)
        #expect(away.board.open == nil)

        var busy = ReplyWorld()
        busy.ask([busy.codex: .init(key: UUID(), title: "Run command")])
        busy.say(busy.claude)
        #expect(busy.board.open == nil)
    }

    @Test("R2: each other arrival is a slip at the top, and nothing below it moves")
    func arrivalsOnTop() {
        var world = ReplyWorld()
        world.say(world.claude)
        world.say(world.codex)
        world.say(world.neon)
        #expect(world.cards == [world.claude, world.codex, world.neon])
        world.say(world.codex, "More.")
        #expect(world.cards == [world.claude, world.codex, world.neon])
        #expect(world.board.open == ReplyWorld.reply(world.claude))
    }

    @Test("R3: a reply of the open agent goes below, and the sheet keeps its height")
    func openAgentRepliesAgain() throws {
        var world = ReplyWorld()
        let id = ReplyWorld.reply(world.claude)
        world.say(world.claude)
        world.send(.measured(id, .init(height: 84)))
        #expect(world.board[id]?.heightLock == nil)
        world.say(world.claude, "Second.")
        world.send(.measured(id, .init(height: 84, scrolls: true)))
        world.say(world.claude, "Third.")
        let group = try #require(world.board[id])
        #expect(group.items.map(\.text) == ["Done.", "Second.", "Third."])
        #expect(group.heightLock == 84)
        #expect(world.board.open == id)
        // The user opens it again: it has its own height.
        world.send(.toggle(id))
        world.send(.toggle(id))
        #expect(world.board[id]?.heightLock == nil)
    }

    @Test("R4: one sheet at a time, and a click on its top row closes it")
    func oneOpen() {
        var world = ReplyWorld()
        world.say(world.claude)
        world.say(world.codex)
        let codex = ReplyWorld.reply(world.codex)
        world.send(.toggle(codex))
        #expect(world.board.open == codex)
        #expect(world.board.groups.count == 2)
        world.send(.toggle(codex))
        #expect(world.board.open == nil)
        #expect(world.board.groups.count == 2)
    }

    // MARK: Seen

    @Test("R5: each way to see a reply marks its agent read, one time")
    func seen() {
        typealias Look = (inout ReplyWorld, CanvasReplyGroup.ID) -> [CanvasReplyBoard.Effect]
        let ways: [(String, Look)] = [
            (
                "open",
                { world, id in
                    world.send(.toggle(id)) + world.send(.toggle(id))
                }
            ),
            (
                "pointer",
                { world, id in
                    world.context.pointerGroup = id
                    return world.send(.refresh) + world.wait(0.7) + world.wait(5)
                }
            ),
            ("dismiss", { world, id in world.send(.dismiss(id)) }),
            ("reply", { world, id in world.send(.reply(id)) }),
            ("time", { world, _ in world.wait(5) }),
        ]
        for (name, look) in ways {
            var world = ReplyWorld()
            world.context.draftIsEmpty = false
            world.say(world.claude)
            let effects = look(&world, ReplyWorld.reply(world.claude))
            #expect(effects.count { $0 == .markRead(world.claude) } == 1, "\(name)")
            #expect(world.board.unseenCount == 0, "\(name)")
        }

        // The end of the text, in the sheet that opened by itself.
        var world = ReplyWorld()
        let id = ReplyWorld.reply(world.claude)
        world.say(world.claude)
        world.send(.measured(id, .init(height: 300, scrolls: true)))
        #expect(world.board.unseenCount == 1)
        #expect(world.send(.reachedEnd(id)) == [.markRead(world.claude)])
    }

    @Test("R5: a pointer that only crosses a slip sees nothing")
    func pointerCrosses() {
        var world = ReplyWorld()
        world.context.draftIsEmpty = false
        world.say(world.claude)
        world.point(ReplyWorld.reply(world.claude))
        world.wait(0.4)
        world.point(nil)
        world.wait(0.4)
        #expect(world.board.unseenCount == 1)
    }

    // MARK: Time

    @Test(
        "R6: the reading time follows the length",
        arguments: [(0, 4.0), (30, 4), (100, 7), (388, 19.96), (2_000, 20)])
    func readingTime(_ characters: Int, _ seconds: TimeInterval) {
        #expect(abs(CanvasReplyBoard.readingTime(characters: characters) - seconds) < 0.001)
    }

    @Test("R6: the front reply leaves after its time, then the next one gets its own")
    func leaves() {
        var world = ReplyWorld()
        world.say(world.claude)
        world.say(world.codex)
        #expect(world.board.readingTime?.group == ReplyWorld.reply(world.claude))
        world.wait(3.9)
        #expect(world.board.groups.count == 2)
        world.wait(0.2)
        #expect(world.cards == [world.codex])
        #expect(world.board.open == nil, "No other reply opens by itself")
        world.wait(3.9)
        #expect(world.board.groups.isEmpty)
        #expect(world.board.nextWake(world.context) == nil, "No time at rest")
    }

    @Test("R6: no time when the user must do something, or has more to read")
    func noTime() {
        typealias Change = (inout ReplyWorld, CanvasReplyGroup.ID) -> Void
        let cases: [(String, Change)] = [
            ("pinned", { $0.send(.pin($1)) }),
            (
                "works",
                { world, id in
                    world.context.workingCards = [id.card]
                    world.send(.refresh)
                }
            ),
            ("scrolls", { $0.send(.measured($1, .init(height: 300, scrolls: true))) }),
            (
                "more than one item in a slip",
                { world, id in
                    world.say(id.card, "Two.")
                    world.send(.toggle(id))
                }
            ),
            (
                "the line is cut",
                { world, id in
                    world.send(.toggle(id))
                    world.send(.measured(id, .init(isLineCut: true)))
                }
            ),
        ]
        for (name, change) in cases {
            var world = ReplyWorld()
            let id = ReplyWorld.reply(world.claude)
            world.say(world.claude)
            #expect(world.board.readingTime != nil, "\(name)")
            change(&world, id)
            #expect(world.board.readingTime == nil, "\(name)")
            world.wait(60)
            #expect(world.board.groups.count == 1, "\(name)")
        }

        // More text than the one line of the slip.
        var world = ReplyWorld()
        world.context.draftIsEmpty = false
        world.say(world.claude, Self.long)
        #expect(world.board.readingTime == nil)

        // The time starts when the agent stops.
        var working = ReplyWorld()
        working.context.workingCards = [working.claude]
        working.say(working.claude)
        working.wait(30)
        working.context.workingCards = []
        working.send(.refresh)
        working.wait(3.9)
        #expect(working.board.groups.count == 1)
        working.wait(0.2)
        #expect(working.board.groups.isEmpty)
    }

    @Test("R6: a sheet that scrolls leaves 1.5 s after its end and the pointer exit")
    func scrolledSheetLeaves() {
        var world = ReplyWorld()
        let id = ReplyWorld.reply(world.claude)
        world.say(world.claude, Self.long)
        world.send(.measured(id, .init(height: 300, scrolls: true)))
        world.point(id)
        world.send(.reachedEnd(id))
        world.wait(10)
        #expect(world.board.groups.count == 1)
        world.point(nil)
        world.wait(1.3)
        #expect(world.board.groups.count == 1)
        world.wait(0.3)
        #expect(world.board.groups.isEmpty)
    }

    @Test("R7: the time stands still for the pointer, for a key and for an absence")
    func timePauses() {
        var world = ReplyWorld()
        world.say(world.claude)
        world.wait(1)
        world.point(ReplyWorld.reply(world.claude))
        world.wait(30)
        world.point(nil)
        #expect(world.board.readingTime?.remaining(at: world.context.now) == 3)

        world.wait(1)
        world.typeKey()
        world.wait(1)
        world.typeKey()
        world.wait(1.6)
        let left = world.board.readingTime?.remaining(at: world.context.now) ?? 0
        #expect(abs(left - 1.9) < 0.05)

        world.send(.presence(false))
        world.wait(30)
        world.send(.presence(true))
        #expect(world.board.groups.count == 1)
        world.wait(2)
        #expect(world.board.groups.isEmpty)
    }

    // MARK: Questions and problems

    @Test("R8: a question is beside the sheet, has no time, and Escape does not take it")
    func question() {
        var world = ReplyWorld()
        let key = UUID()
        world.say(world.claude)
        world.say(world.neon)
        let effects = world.ask([world.codex: .init(key: key, title: "Run command")])
            .filter { $0.isUrgent }
        #expect(effects == [.announce("Codex asks: Run command.", isUrgent: true)])
        #expect(world.cards == [world.claude, world.codex, world.neon])
        #expect(world.kinds == [.reply, .question, .reply])
        #expect(world.board.open == ReplyWorld.reply(world.claude))
        while world.board.takesEscape { world.send(.escape) }
        #expect(world.kinds == [.question])
        world.wait(300)
        #expect(world.kinds == [.question])

        // With no sheet it is next to the field.
        var closed = ReplyWorld()
        closed.context.draftIsEmpty = false
        closed.say(closed.claude)
        closed.ask([closed.codex: .init(key: key, title: "Run command")])
        #expect(closed.kinds == [.question, .reply])
    }

    @Test("R8: Later hides a question until the agent asks another one")
    func later() {
        var world = ReplyWorld()
        let first = [world.codex: CanvasReplyRequest(key: UUID(), title: "Run command")]
        world.ask(first)
        world.send(.dismiss(ReplyWorld.question(world.codex)))
        #expect(world.ask(first).isEmpty)
        #expect(world.board.groups.isEmpty)
        world.ask([world.codex: .init(key: UUID(), title: "Plan ready")])
        #expect(world.kinds == [.question])
        world.wait(CanvasReplyBoard.shortestStay)
        world.send(.requests([:]))
        #expect(world.board.groups.isEmpty, "The answer closes it")
    }

    @Test("R9: a problem stays until the user dismisses it")
    func problem() {
        var world = ReplyWorld()
        let id = CanvasReplyGroup.ID(card: world.codex, kind: .problem)
        world.say(world.claude)
        let effects = world.send(
            .problem(.init(id: UUID(), reason: "The agent stopped."), world.codex))
        #expect(
            effects == [.announce("Not delivered to Codex. The agent stopped.", isUrgent: true)])
        world.wait(300)
        world.send(.readElsewhere(world.codex))
        while world.board.takesEscape { world.send(.escape) }
        #expect(world.kinds == [.problem])
        #expect(world.send(.showCard(id)) == [.showCard(world.codex)])
        #expect(world.board.groups.isEmpty)
    }

    // MARK: Keys

    @Test("R10: Escape takes the digest, then the sheet, then the newest slip")
    func escape() {
        var world = ReplyWorld()
        #expect(!world.board.takesEscape)
        world.say(world.claude)
        world.say(world.codex)
        world.say(world.neon)
        world.send(.toggle(ReplyWorld.reply(world.codex)))
        world.send(.escape)
        #expect(world.board.open == nil)
        #expect(world.cards == [world.claude, world.neon])
        world.send(.escape)
        #expect(world.cards == [world.claude])
        world.send(.escape)
        #expect(world.board.groups.isEmpty)
        #expect(!world.board.takesEscape)

        var away = ReplyWorld()
        away.send(.presence(false))
        away.say(away.claude)
        away.say(away.codex)
        away.wait(61)
        away.send(.presence(true))
        #expect(away.board.digest != nil)
        #expect(
            Set(ReplyWorld.actions(away.send(.escape)).map(\.card))
                == [away.claude, away.codex])
        #expect(away.board.groups.isEmpty)
    }

    @Test("R13: the last three replies come back and stay")
    func recall() throws {
        var world = ReplyWorld()
        #expect(
            world.send(.recall) == [.announce("There is no reply yet.", isUrgent: false)])
        world.say(world.codex, "Old.")
        world.send(.escape)
        for text in ["1", "2", "3", "4"] { world.say(world.claude, text) }
        world.send(.escape)
        #expect(world.board.groups.isEmpty)
        #expect(world.send(.recall) == [.announce("Claude, last reply: 4", isUrgent: false)])
        let group = try #require(world.board.groups.first)
        #expect(group.items.map(\.text) == ["2", "3", "4"])
        #expect(world.board.open == group.id)
        world.wait(300)
        #expect(world.board.groups.count == 1)

        // With groups, the front one opens.
        world.send(.toggle(group.id))
        world.say(world.codex)
        world.send(.recall)
        #expect(world.board.open == ReplyWorld.reply(world.codex))
        #expect(world.board.groups.count == 2)
    }

    @Test("Next and previous go through the replies, not through a question")
    func nextAndPrevious() {
        var world = ReplyWorld()
        world.say(world.claude)
        world.ask([world.codex: .init(key: UUID(), title: "Run command")])
        world.say(world.neon)
        world.send(.next)
        #expect(world.board.open == ReplyWorld.reply(world.neon))
        world.send(.next)
        #expect(world.board.open == ReplyWorld.reply(world.claude))
        world.send(.previous)
        #expect(world.board.open == ReplyWorld.reply(world.neon))
    }

    @Test("R14: only Reply gives the field another agent, and the reply then leaves")
    func replyToAgent() {
        var world = ReplyWorld()
        let id = ReplyWorld.reply(world.claude)
        var others: [CanvasReplyBoard.Effect] = world.say(world.claude)
        for event in [
            CanvasReplyBoard.Event.toggle(id), .toggle(id), .pin(id), .pin(id), .showCard(id),
            .next, .recall,
        ] {
            others += world.send(event)
        }
        #expect(!others.contains(.address(world.claude)))
        #expect(world.send(.reply(id)) == [.address(world.claude)])
        #expect(world.board.groups.isEmpty)

        world.say(world.claude)
        #expect(world.send(.openChat(id)).first == .openChat(world.claude))
        #expect(world.board.groups.isEmpty)
    }

    // MARK: Requests that open and close

    @Test("A request shows after 0.7 seconds, and VoiceOver speaks at the same time")
    func requestWaits() {
        var world = ReplyWorld()
        let asks = [world.codex: CanvasReplyRequest(key: UUID(), title: "Run command")]
        #expect(world.send(.requests(asks)).isEmpty)
        #expect(world.wait(0.6).isEmpty && world.kinds.isEmpty)
        // The same request again does not start the time again.
        world.send(.requests(asks))
        #expect(world.wait(0.1) == [.announce("Codex asks: Run command.", isUrgent: true)])
        #expect(world.kinds == [.question])
        #expect(world.send(.requests(asks)).isEmpty, "It is in view, and says nothing again")
        #expect(world.board.nextWake(world.context) == nil)
    }

    @Test(
        "The notice about messages that wait shows after 3 seconds, and a new count is no new wait")
    func messageNoticeWaits() {
        var world = ReplyWorld()
        func notice() -> [CanvasCardID: CanvasReplyRequest] {
            [
                world.codex: .init(
                    key: UUID(), title: "Ensemble messages wait", isMessageNotice: true)
            ]
        }
        world.send(.requests(notice()))
        world.wait(2)
        world.send(.requests(notice()))
        #expect(world.wait(0.9).isEmpty && world.kinds.isEmpty)
        #expect(world.wait(0.1).count == 1 && world.kinds == [.question])
        let next = notice()
        #expect(world.send(.requests(next)).isEmpty)
        #expect(world.kinds == [.question])
        #expect(world.board.groups.first?.request == next[world.codex])
        #expect(world.board.groups.first?.isClosed == false)

        // Rafu delivers them before the time: nothing shows, also not later.
        var fast = ReplyWorld()
        fast.send(.requests(notice()))
        fast.wait(2.9)
        fast.send(.requests([:]))
        #expect(fast.wait(60).isEmpty && fast.kinds.isEmpty)
    }

    @Test("A slip stays at least one second, and its buttons are off when its request closes")
    func requestCloses() throws {
        var world = ReplyWorld()
        world.ask([world.codex: .init(key: UUID(), title: "Run command")])
        world.wait(0.2)
        world.send(.requests([:]))
        #expect(world.board.groups.first?.isClosed == true)
        world.wait(0.7)
        #expect(world.kinds == [.question])
        world.wait(0.1)
        #expect(world.kinds.isEmpty)
        #expect(world.board.nextWake(world.context) == nil)

        // After that second it leaves at once.
        world.ask([world.codex: .init(key: UUID(), title: "Run command")])
        world.wait(1)
        world.send(.requests([:]))
        #expect(world.kinds.isEmpty)

        // The next question of the agent comes into the same slip.
        world.ask([world.codex: .init(key: UUID(), title: "Run command")])
        world.wait(5)
        let next = CanvasReplyRequest(key: UUID(), title: "Plan ready")
        world.send(.requests([world.codex: next]))
        #expect(world.board.groups.map(\.isClosed) == [true])
        #expect(world.wait(0.7) == [.announce("Codex asks: Plan ready.", isUrgent: true)])
        #expect(world.board.groups.map(\.isClosed) == [false])
        #expect(world.board.groups.first?.request == next)
    }

    // MARK: The terminal with the keyboard

    @Test("A reply shows when the user cannot read the terminal that has the keyboard")
    func keyboardCardOutOfView() {
        var world = ReplyWorld()
        world.context.keyboardCard = world.claude
        world.context.isKeyboardCardReadable = false
        let effects = world.say(world.claude, "Not in view.")
        #expect(world.cards == [world.claude])
        #expect(ReplyWorld.actions(effects).isEmpty)
        #expect(world.board.unseenCount == 1)
        world.ask([world.claude: .init(key: UUID(), title: "Run command")])
        #expect(world.kinds.contains(.question))
    }

    @Test("A move of the board shows the replies of the last ten seconds, and no older one")
    func boardMovesAway() {
        var world = ReplyWorld()
        world.context.keyboardCard = world.claude
        #expect(!world.board.dependsOnBoard(world.context))
        world.say(world.claude, "Old.")
        world.wait(6)
        world.say(world.claude, "New.")
        #expect(world.board.dependsOnBoard(world.context))
        world.wait(5)
        world.context.isKeyboardCardReadable = false
        world.send(.refresh)
        #expect(world.board.groups.flatMap(\.items).map(\.text) == ["New."])
        #expect(world.board.unseenCount == 1)
        // Back at the terminal the sheet stays until its end, as for a click there.
        world.context.isKeyboardCardReadable = true
        #expect(world.send(.refresh) == [.markRead(world.claude)])
        #expect(world.board.unseenCount == 0)

        var late = ReplyWorld()
        late.context.keyboardCard = late.claude
        late.say(late.claude)
        late.wait(11)
        #expect(!late.board.dependsOnBoard(late.context))
        late.context.isKeyboardCardReadable = false
        late.send(.refresh)
        #expect(late.board.groups.isEmpty)
    }

    @Test("A click in another place shows no reply that was in view in the terminal")
    func keyboardLeaves() {
        var world = ReplyWorld()
        world.context.keyboardCard = world.claude
        world.say(world.claude)
        world.context.keyboardCard = world.codex
        world.send(.refresh)
        #expect(world.board.groups.isEmpty)
        world.context.isKeyboardCardReadable = false
        world.send(.refresh)
        #expect(world.board.groups.isEmpty)
    }

    // MARK: Messages between agents

    @Test("Two agents have one slip, with the count and the newest line")
    func pair() throws {
        var world = ReplyWorld()
        let id = UUID()
        world.tell(world.claude, world.codex, "PING", id: id)
        world.tell(world.claude, world.codex, "PING", id: id)
        world.tell(world.codex, world.claude, "PONG")
        let pair = try #require(world.board.pairs.all.first)
        #expect(world.board.pairs.all.count == 1)
        #expect(pair.count == 2 && pair.messages.map(\.line) == ["PING", "PONG"])
        #expect(pair.messages.last?.ends == .init(from: world.codex, to: world.claude))
        #expect(world.board.pairs.open == nil, "It never opens by itself")
        #expect(world.board.groups.isEmpty && world.board.unseenCount == 0)

        for index in 0..<30 { world.tell(world.codex, world.claude, "\(index)") }
        let many = try #require(world.board.pairs.all.first)
        #expect(many.count == 32 && many.messages.count == CanvasReplyPeer.limit)
    }

    @Test(
        "A pair stays 4 to 8 seconds",
        arguments: [("PING", 4.0), (String(repeating: "word ", count: 20), 7.0), ("long", 8.0)])
    func pairTime(_ text: String, _ seconds: TimeInterval) {
        var world = ReplyWorld()
        let text = text == "long" ? String(repeating: "word ", count: 80) : text
        world.tell(world.claude, world.codex, text)
        #expect(world.wait(seconds - 0.1).isEmpty)
        #expect(world.board.pairs.all.count == 1)
        #expect(world.wait(0.2).isEmpty, "It marks nothing read and says nothing")
        #expect(world.board.pairs.all.isEmpty)
        #expect(world.board.nextWake(world.context) == nil)
    }

    @Test("The time of a pair stands still for the pointer, a key, an absence and a click")
    func pairPauses() throws {
        var world = ReplyWorld()
        world.tell(world.claude, world.codex)
        let id = try #require(world.board.pairs.all.first).id
        world.point(id)
        world.wait(60)
        #expect(world.board.pairs.all.count == 1)
        world.point(nil)
        world.wait(3)
        world.typeKey()
        world.wait(1.4)
        #expect(world.board.pairs.all.count == 1)
        world.send(.presence(false))
        world.wait(100)
        world.send(.presence(true))
        #expect(world.board.pairs.all.count == 1)
        world.send(.toggle(id))
        #expect(world.board.pairs.open == id)
        world.wait(100)
        #expect(world.board.pairs.all.count == 1)
        #expect(world.board.takesEscape)
        world.send(.escape)
        #expect(world.board.pairs.open == nil && world.board.pairs.all.count == 1)
        world.wait(4.1)
        #expect(world.board.pairs.all.isEmpty)
        #expect(!world.board.takesEscape)
    }

    @Test("Two pairs are in view, and the third one waits for its place")
    func threePairs() {
        var world = ReplyWorld()
        world.tell(world.claude, world.codex)
        world.wait(1)
        world.tell(world.claude, world.neon)
        world.tell(world.codex, world.neon)
        let ids = world.board.pairs.all.map(\.id)
        #expect(world.board.pairs.shown.map(\.id) == Array(ids.prefix(2)))
        #expect(world.board.pairs.foldedCount == 1)
        world.wait(3.1)
        #expect(world.board.pairs.shown.map(\.id) == Array(ids.suffix(2)))
        #expect(world.board.pairs.foldedCount == 0)
        world.wait(3.8)
        #expect(world.board.pairs.all.map(\.id) == [ids[2]], "It gets all of its time")
        world.wait(0.3)
        #expect(world.board.pairs.all.isEmpty)
    }

    @Test("One object is open: a pair closes the sheet, and a reply closes the pair")
    func pairAndSheet() throws {
        var world = ReplyWorld()
        world.say(world.claude)
        world.tell(world.claude, world.codex)
        let pair = try #require(world.board.pairs.all.first).id
        let reply = ReplyWorld.reply(world.claude)
        #expect(world.board.open == reply, "A message closes nothing")
        world.send(.toggle(pair))
        #expect(world.board.open == nil && world.board.pairs.open == pair)
        world.say(world.neon)
        #expect(world.board.pairs.open == pair && world.board.open == nil)
        world.send(.toggle(reply))
        #expect(world.board.open == reply && world.board.pairs.open == nil)
        #expect(world.send(.dismiss(pair)).isEmpty)
        #expect(world.board.pairs.all.isEmpty)
        world.tell(world.claude, world.codex)
        world.send(.cards([world.claude]))
        #expect(world.board.pairs.all.isEmpty, "An agent that leaves takes its messages")
    }

    // MARK: Limits

    @Test("R11: at most 20 replies for one agent, and the seen ones go first")
    func agentLimit() throws {
        var world = ReplyWorld()
        world.context.draftIsEmpty = false
        for index in 0..<20 { world.say(world.claude, "\(index)") }
        world.say(world.claude, "20")
        let group = try #require(world.board.groups.first)
        #expect(group.items.count == CanvasReplyBoard.itemsPerAgent)
        #expect(group.items.first?.text == "1")
        #expect(group.items.last?.text == "20")
    }

    @Test("R11: at most 64 replies and 256 KiB in total, with those that left")
    func totalLimits() throws {
        var world = ReplyWorld()
        world.context.draftIsEmpty = false
        let agents = (0..<8).map { _ in CanvasCardID() }
        for round in 0..<12 {
            for agent in agents { world.say(agent, "\(round)") }
            #expect(world.board.itemCount <= CanvasReplyBoard.itemLimit)
        }
        #expect(world.board.itemCount == CanvasReplyBoard.itemLimit)
        // Those that the user saw go before the older ones that he did not see.
        let seen = ReplyWorld.reply(agents[7])
        let count = try #require(world.board[seen]).items.count
        world.send(.toggle(seen))
        world.send(.toggle(seen))
        world.say(agents[0], "new")
        #expect(world.board[seen]?.items.count == count - 1)

        var large = ReplyWorld()
        let text = String(repeating: "a", count: 100 << 10)
        for agent in agents {
            large.say(agent, text)
            #expect(large.board.byteCount <= CanvasReplyBoard.byteLimit)
        }
        #expect(large.board.itemCount == 2)
        #expect(large.board.groups.last?.card == agents[7], "The newest reply stays")
    }

    @Test("R11: a reply that a limit removed does not count as read")
    func removedIsNotRead() {
        var world = ReplyWorld()
        world.context.draftIsEmpty = false
        let text = String(repeating: "a", count: 200 << 10)
        world.say(world.claude, text)
        let effects = world.say(world.codex, text)
        #expect(world.cards == [world.codex])
        #expect(ReplyWorld.actions(effects).isEmpty)
    }

    // MARK: Absence

    @Test("R12: after a minute with two or more replies, one digest shows")
    func digest() throws {
        var world = ReplyWorld()
        world.send(.presence(false))
        world.say(world.claude, "One.")
        world.say(world.codex, "Two.")
        world.wait(30)
        world.say(world.claude, "Three.")
        world.wait(31)
        let effects = world.send(.presence(true))
        #expect(
            effects == [
                .announce("3 replies from 2 agents while you were away.", isUrgent: false)
            ])
        let digest = try #require(world.board.digest)
        #expect(digest.rows.map(\.count) == [2, 1])
        #expect(digest.rows.map(\.line) == ["Three.", "Two."])
        #expect(world.board.front == nil)
        #expect(world.board.readingTime == nil)

        world.send(.open(digest.rows[1].id))
        #expect(world.board.digest == nil)
        #expect(world.board.open == digest.rows[1].id)
        #expect(world.cards == [world.claude, world.codex], "The others are slips again")
    }

    @Test("R12: no digest for a short absence or for one reply")
    func noDigest() {
        var short = ReplyWorld()
        short.send(.presence(false))
        short.say(short.claude)
        short.say(short.codex)
        short.wait(59)
        short.send(.presence(true))
        #expect(short.board.digest == nil)
        #expect(short.board.groups.count == 2)

        var one = ReplyWorld()
        one.send(.presence(false))
        one.say(one.claude)
        one.wait(600)
        one.send(.presence(true))
        #expect(one.board.digest == nil)
        #expect(one.board.groups.count == 1)
    }

    @Test("Mark all as read keeps what the user pinned")
    func markAllRead() {
        var world = ReplyWorld()
        world.say(world.claude)
        world.say(world.codex)
        world.send(.pin(ReplyWorld.reply(world.claude)))
        let effects = world.send(.markAllRead)
        #expect(Set(effects.map(\.card)) == [world.claude, world.codex])
        #expect(world.cards == [world.claude])
    }

    // MARK: Other places

    @Test("R15: a card that leaves, or a look in Chat, takes the slips but not the sheet")
    func readElsewhere() {
        for event in [true, false] {
            var world = ReplyWorld()
            world.say(world.claude)
            world.say(world.codex)
            world.say(world.neon)
            world.send(.pin(ReplyWorld.reply(world.neon)))
            var effects: [CanvasReplyBoard.Effect] = []
            if event {
                effects = world.send(.cards([]))
            } else {
                for card in [world.claude, world.codex, world.neon] {
                    effects += world.send(.readElsewhere(card))
                }
            }
            #expect(world.cards == [world.claude, world.neon])
            #expect(effects.isEmpty, "It is read there already")
            #expect(world.board.unseenCount == 0)
        }
    }

    @Test("R16: no group for the terminal that has the keyboard")
    func keyboardCard() {
        var world = ReplyWorld()
        world.context.keyboardCard = world.claude
        let effects = world.say(world.claude, "In the terminal.")
        #expect(world.board.groups.isEmpty)
        #expect(ReplyWorld.actions(effects) == [.markRead(world.claude)])
        #expect(ReplyWorld.sentences(world.wait(1)).isEmpty)

        world.ask([world.claude: .init(key: UUID(), title: "Run command")])
        #expect(world.board.groups.isEmpty)
        world.context.keyboardCard = nil
        world.send(.refresh)
        #expect(world.kinds == [.question])

        // The user goes to the terminal of a slip.
        var goes = ReplyWorld()
        goes.context.draftIsEmpty = false
        goes.say(goes.claude)
        goes.context.keyboardCard = goes.claude
        #expect(goes.send(.refresh) == [.markRead(goes.claude)])
        #expect(goes.board.groups.isEmpty)
    }

    @Test("R17: in Slips no reply opens by itself, and one opens under the pointer")
    func slips() {
        var world = ReplyWorld()
        world.context.mode = .slips
        world.say(world.claude)
        world.say(world.codex)
        #expect(world.board.open == nil)
        let claude = ReplyWorld.reply(world.claude)
        let codex = ReplyWorld.reply(world.codex)
        world.point(claude)
        #expect(world.board.open == claude)
        world.point(codex)
        #expect(world.board.open == codex)
        world.point(nil)
        #expect(world.board.open == nil)
        #expect(world.board.groups.count == 2)
        // The key opens one that stays open.
        world.send(.recall)
        #expect(world.board.open == codex)
        // So does a click.
        world.point(claude)
        world.send(.toggle(claude))
        world.point(nil)
        #expect(world.board.open == claude)
    }

    // MARK: VoiceOver

    @Test("Replies that come together make one sentence")
    func announcements() {
        var world = ReplyWorld()
        world.say(world.codex, "**Done.** All `tests` pass.")
        #expect(ReplyWorld.sentences(world.wait(0.8)) == ["Codex replied: Done. All tests pass."])

        world.say(world.codex)
        world.wait(0.3)
        world.say(world.claude)
        world.say(world.codex)
        #expect(ReplyWorld.sentences(world.wait(0.5)) == ["3 replies: Codex, Claude."])

        world.say(world.neon)
        world.send(.presence(false))
        #expect(ReplyWorld.sentences(world.wait(5)).isEmpty)
    }

    // MARK: The text

    @Test("The line has the words, not the Markdown marks")
    func line() {
        func item(_ text: String, isMarkdown: Bool = true) -> CanvasReplyItem {
            CanvasReplyItem(
                id: .init(sessionID: "s", line: 1), card: CanvasCardID(), date: ReplyWorld.start,
                text: text, isMarkdown: isMarkdown)
        }
        let markdown = """
            ## Result

            - The **row** is [deleted](https://example.com)
            - [x] 14 tests

            | Agent | Sent |
            |---|---|
            | Codex | Yes |

            ```swift
            let a = 1
            ```
            """
        #expect(
            item(markdown).line
                == "Result The row is deleted 14 tests Agent Sent Codex Yes let a = 1")
        #expect(item(markdown).isLineWhole)
        #expect(item("# A", isMarkdown: false).line == "# A")
        let exact = item(String(repeating: "a", count: 160))
        #expect(exact.line.count == 160 && exact.isLineWhole)
        let cut = item(String(repeating: "a", count: 161))
        #expect(cut.line.count == 160 && cut.line.hasSuffix("…") && !cut.isLineWhole)
        let large = item(String(repeating: "word ", count: 20_000))
        #expect(!large.isLineWhole)
        #expect(large.characterCount >= CanvasReplyText.limit)
        #expect(large.characterCount <= CanvasReplyText.limit * 4)
    }

    @Test("No description has the text of a reply, a reason or a name")
    func descriptions() throws {
        let secret = "SECRET"
        var world = ReplyWorld()
        world.context.names = [world.claude: secret, world.codex: secret]
        world.say(world.claude, secret)
        world.say(world.codex, secret)
        world.send(.problem(.init(id: UUID(), reason: secret), world.codex))
        world.ask([world.claude: .init(key: UUID(), title: secret)])
        world.tell(world.claude, world.codex, secret)
        let group = try #require(world.board.groups.first)
        let item = try #require(group.items.first)
        world.send(.presence(false))
        world.wait(61)
        let effects = world.send(.presence(true)) + [.announce(secret, isUrgent: false)]
        let digest = try #require(world.board.digest)
        let problem = CanvasReplyProblem(id: UUID(), reason: secret)
        let request = CanvasReplyRequest(key: UUID(), title: secret)
        let event = ChatFixtures.events([.agentReply(text: secret)])
        let conversation = CanvasReplyFeed.Conversation(
            events: event, pending: [], unreadCount: 1)
        let agent = CanvasReplyFeed.Agent(
            card: world.claude,
            shown: .init(name: secret, cli: .codex, controllerID: nil, isWorking: false),
            program: nil, conversation: conversation, request: request)
        let values: [Any] = [
            world.board, world.context, world.board.groups, group, item, digest, digest.rows,
            effects, problem, request, conversation, agent,
            CanvasReplyFeed.Reading(agents: [agent]), CanvasReplyBoard.Event.replied(item),
            CanvasReplyBoard.Event.problem(problem, world.claude),
            CanvasReplyBoard.Event.requests([world.claude: request]), world.board.pairs,
            world.board.pairs.all, world.board.pairs.all[0].messages,
            CanvasReplyBoard.Event.message(world.board.pairs.all[0].messages[0]),
        ]
        for value in values {
            var dumped = ""
            dump(value, to: &dumped)
            for text in [String(describing: value), String(reflecting: value), dumped] {
                #expect(!text.contains(secret), "\(type(of: value))")
            }
        }
    }

    @Test("The list of the folded agents opens, and Escape folds it before it closes a reply")
    func foldedList() {
        var world = ReplyWorld()
        world.say(world.claude)
        world.send(.showAll(true))
        #expect(!world.board.showsAll, "One agent has no list")
        world.say(world.codex)
        world.send(.showAll(true))
        #expect(world.board.showsAll)
        world.send(.escape)
        #expect(!world.board.showsAll && world.board.groups.count == 2)
        world.send(.escape)
        #expect(world.board.groups.count == 1)

        world.say(world.neon)
        world.send(.showAll(true))
        world.send(.open(ReplyWorld.reply(world.neon)))
        #expect(!world.board.showsAll && world.board.open == ReplyWorld.reply(world.neon))
    }
}

nonisolated extension CanvasReplyBoard.Effect {
    var isUrgent: Bool { if case .announce(_, true) = self { true } else { false } }

    /// The card of an effect that has one.
    fileprivate var card: CanvasCardID? {
        switch self {
        case .markRead(let card), .address(let card), .showCard(let card), .openChat(let card):
            card
        case .announce: nil
        }
    }
}
