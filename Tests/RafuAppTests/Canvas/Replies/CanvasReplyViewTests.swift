import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// A real board view with invented agents that reply. No terminal and no program
/// starts, and nothing speaks: VoiceOver is off in a test.
@MainActor
final class RepliesOnBoard {
    static let agents = (0..<6).map { index in
        MountedFieldBoard.Agent(
            name: "Agent \(index)", cli: index.isMultiple(of: 2) ? .claudeCode : .codex,
            status: .doneUnread,
            rect: .init(
                x: Double(index % 3) * 380 + 20, y: Double(index / 3) * 240 + 60, width: 340,
                height: 200))
    }

    let mounted: MountedFieldBoard
    private var line: UInt64 = 0

    init(
        _ look: CanvasCardAppearance = .init(showsMessageField: true),
        agents: [MountedFieldBoard.Agent] = RepliesOnBoard.agents, theme: String = "indigo",
        size: CGSize = CGSize(width: 1200, height: 760), motion: RafuMotionLevel = .full
    ) async {
        mounted = MountedFieldBoard(
            look, agents, theme: theme, size: size, standsIn: true, motion: motion)
        await mounted.rest()
        // The window of a test is never the key one.
        store?.setWindowIsKey(true)
        for index in agents.indices { add(.userMessage(text: "Do it.", attachments: []), index) }
        await mounted.rest()
    }

    var store: CanvasReplyStore? { CanvasReplyStores.shared.existing(for: mounted.board) }
    var replies: CanvasReplyBoard { store?.replies ?? CanvasReplyBoard() }

    func id(_ agent: Int) -> CanvasReplyGroup.ID {
        .init(card: mounted.board.cards[agent].id, kind: .reply)
    }

    func add(_ kind: ChatEvent.Kind, _ agent: Int) {
        line += 1
        let conversation = mounted.conversations.fixture(mounted.board.cards[agent].id)
        conversation.events.append(
            ChatEvent(
                id: .init(sessionID: "s\(agent)", line: line), order: line, timestamp: Date(),
                kind: kind))
        if case .agentReply = kind { conversation.unreadCount += 1 }
    }

    @discardableResult
    func say(_ agent: Int, _ text: String = "Done. All tests pass.") async -> Bool {
        let count = replies[id(agent)]?.items.count ?? 0
        add(.agentReply(text: text), agent)
        let came = await mounted.settle { (self.replies[self.id(agent)]?.items.count ?? 0) > count }
        await mounted.rest()
        return came
    }

    func close() { mounted.close() }
}

@Suite("Replies on the board: the views", .serialized)
@MainActor
struct CanvasReplyViewTests {
    private static let long = (1...60).map { "Line \($0) of a long reply." }
        .joined(separator: "\n\n")

    private func runs(_ id: CanvasID, _ work: () async -> Void) async -> (cards: Int, board: Int) {
        let cards = CanvasCardShell.bodyRuns[id] ?? 0
        let board = WorkspaceCanvasView.bodyRuns[id] ?? 0
        await work()
        return (
            (CanvasCardShell.bodyRuns[id] ?? 0) - cards,
            (WorkspaceCanvasView.bodyRuns[id] ?? 0) - board
        )
    }

    @Test("A reply comes, opens, closes and leaves: no card and no board runs")
    func noRedraw() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        let board = world.mounted.board.id
        let store = try #require(world.store)
        #expect((CanvasCardShell.bodyRuns[board] ?? 0) > 0)
        var all: [String] = []
        func expectNone(_ name: String, _ work: () async -> Void) async {
            let runs = await runs(board, work)
            all.append("\(name) \(runs.cards)/\(runs.board)")
            #expect(runs == (0, 0), "\(name)")
        }
        await expectNone("comes") { #expect(await world.say(0, Self.long)) }
        #expect(world.replies.open == world.id(0))
        await expectNone("second") { #expect(await world.say(1)) }
        await expectNone("closes") {
            store.perform(.toggle(world.id(0)))
            try? await Task.sleep(for: .milliseconds(700))
        }
        await expectNone("opens") {
            store.perform(.toggle(world.id(1)))
            try? await Task.sleep(for: .milliseconds(700))
        }
        await expectNone("list") {
            for agent in 2..<6 { await world.say(agent) }
            store.perform(.showAll(true))
            await world.mounted.rest()
        }
        await expectNone("leaves") {
            while store.dismissFront() {}
            await world.mounted.rest()
        }
        #expect(world.replies.groups.isEmpty)
        print("RUNS card/board: \(all.joined(separator: ", "))")
    }

    @Test("A pan with a reply on the board runs no card, and no board")
    func pan() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        #expect(await world.say(0))
        var result = (cards: 1, board: 1)
        // A test of another suite can change a shared store during one try.
        for _ in 1...3 where result != (0, 0) {
            result = await runs(world.mounted.board.id) {
                for _ in 1...10 {
                    var next = world.mounted.board.viewport
                    next.x += 3
                    world.mounted.board.setViewport(next)
                    world.mounted.window.contentView?.layoutSubtreeIfNeeded()
                    try? await Task.sleep(for: .milliseconds(5))
                }
                await world.mounted.rest()
            }
        }
        #expect(result == (0, 0))
    }

    @Test("The view tells the height, the scroll and the cut line of a reply")
    func measures() async throws {
        let world = await RepliesOnBoard(size: CGSize(width: 900, height: 600))
        defer { world.close() }
        #expect(await world.say(0, Self.long))
        #expect(await world.mounted.settle { world.replies[world.id(0)]?.measure?.scrolls == true })
        let height = try #require(world.replies[world.id(0)]?.measure?.height)
        let boardHeight = world.mounted.board.visibleSize.height
        #expect(abs(height - CanvasReplyLayout.bodyLimit(boardHeight: boardHeight)) < 0.5)
        #expect(world.replies.readingTime == nil, "The user did not see the end")

        // More text comes below. The text that the user reads does not move.
        #expect(await world.say(0, "One more."))
        #expect(world.replies[world.id(0)]?.measure?.height == height)

        #expect(await world.say(1, "Short."))
        #expect(await world.say(2, String(repeating: "word ", count: 30)))
        #expect(
            await world.mounted.settle { world.replies[world.id(2)]?.measure?.isLineCut == true })
        #expect(world.replies[world.id(1)]?.measure?.isLineCut == false)
        #expect(world.replies.open == world.id(0))
    }

    @Test("A reply never takes the keyboard, the agent of the field, or the draft")
    func keyboard() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        let mounted = world.mounted
        mounted.model.open(mounted.board.cards[3].id)
        mounted.field.requestKeys()
        #expect(await mounted.settle { mounted.field.hasKeys })
        mounted.model.draft = "Look at"
        let responder = mounted.window.firstResponder
        #expect(await world.say(0, Self.long))
        #expect(await world.say(1))
        let store = try #require(world.store)
        store.perform(.toggle(world.id(1)))
        await mounted.rest()
        #expect(mounted.window.firstResponder === responder)
        #expect(mounted.field.hasKeys)
        #expect(mounted.model.openCardID == mounted.board.cards[3].id)
        #expect(mounted.model.draft == "Look at")
        // The user typed, so nothing opened by itself, and the agent changes only now.
        store.perform(.reply(world.id(1)))
        await mounted.rest()
        #expect(mounted.model.openCardID == mounted.board.cards[1].id)
        #expect(mounted.model.draft == "Look at")
        #expect(mounted.window.firstResponder === responder)
    }

    @Test("Escape in the field closes the front reply, then goes to the board")
    func escapeInField() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        let mounted = world.mounted
        mounted.field.requestKeys()
        #expect(await mounted.settle { mounted.field.hasKeys })
        #expect(await world.say(0))
        #expect(await world.say(1))
        let requests = mounted.field.boardRequest
        // Control-Tab leaves the field at once, and the replies stay.
        mounted.press("\t", code: 48, .control)
        #expect(mounted.field.boardRequest == requests + 1)
        #expect(world.replies.groups.count == 2)
        #expect(await mounted.settle { !(mounted.window.firstResponder is ChatMessageEditor) })
        mounted.field.requestKeys()
        #expect(await mounted.settle { mounted.field.hasKeys })

        // The list of the names goes first.
        mounted.model.draft = "@agent"
        await mounted.rest()
        mounted.press("\u{1b}", code: 53)
        #expect(world.replies.groups.count == 2)
        mounted.model.draft = ""
        await mounted.rest()
        for left in [1, 0] {
            mounted.press("\u{1b}", code: 53)
            #expect(world.replies.groups.count == left)
            #expect(mounted.field.hasKeys)
        }
        await mounted.rest()
        mounted.press("\u{1b}", code: 53)
        #expect(mounted.field.boardRequest == requests + 2)
    }

    @Test("Escape on the board closes the front reply before it clears the selection")
    func escapeOnBoard() async throws {
        let world = await RepliesOnBoard()
        defer { world.close() }
        let mounted = world.mounted
        #expect(await world.say(0))
        mounted.field.returnToBoard()
        #expect(await mounted.settle { mounted.window.firstResponder !== mounted.window })
        let card = mounted.board.cards[2].id
        mounted.board.select([card])
        await mounted.rest()
        mounted.pressInWindow("\u{1b}", code: 53)
        #expect(world.replies.groups.isEmpty)
        #expect(mounted.board.selection == [card])
        mounted.pressInWindow("\u{1b}", code: 53)
        #expect(mounted.board.selection.isEmpty)
    }

    @Test("Off shows nothing and reads nothing; so does a board with no field")
    func off() async {
        for look in [
            CanvasCardAppearance(showsMessageField: true, replies: .off), CanvasCardAppearance(),
        ] {
            let world = await RepliesOnBoard(look)
            defer { world.close() }
            #expect(world.store == nil)
        }
    }

    @Test("The replies come above the small button of a hidden field, and stop with the option")
    func hiddenField() async throws {
        var look = CanvasCardAppearance()
        look.offersMessageField = true
        let world = await RepliesOnBoard(look)
        defer { world.close() }
        #expect(await world.say(0))
        world.mounted.appearance.value.replies = .off
        await world.mounted.rest()
        let count = world.replies.groups.count
        world.add(.agentReply(text: "Later."), 1)
        await world.mounted.rest()
        #expect(world.replies.groups.count == count, "The store stopped")
        #expect(try !#require(world.store).dismissFront())
    }

    @Test("Slips: the pointer opens a slip, and it closes when the pointer goes")
    func slips() async throws {
        let world = await RepliesOnBoard(.init(showsMessageField: true, replies: .slips))
        defer { world.close() }
        #expect(await world.say(0))
        let store = try #require(world.store)
        #expect(world.replies.open == nil)
        store.pointer(isOn: true, world.id(0))
        await world.mounted.rest()
        #expect(world.replies.open == world.id(0))
        store.pointer(isOn: false, world.id(0))
        #expect(world.replies.open == nil)
    }

    @Test("The object that the pointer comes to counts, not the one that it leaves later")
    func pointerOrder() async throws {
        let world = await RepliesOnBoard(.init(showsMessageField: true, replies: .slips))
        defer { world.close() }
        #expect(await world.say(0))
        #expect(await world.say(1))
        let store = try #require(world.store)
        store.pointer(isOn: true, world.id(0))
        store.pointer(isOn: true, world.id(1))
        store.pointer(isOn: false, world.id(0))
        #expect(world.replies.open == world.id(1))
    }

    @Test("Each menu item has a key of its own, and none is for an answer to a question")
    func menu() throws {
        #expect(CanvasNavigationShortcuts.replies.count == 7)
        let source = try AppearanceSource.read("Canvas/Replies/CanvasReplyStack.swift")
        let menu = try #require(source.range(of: "struct CanvasReplyMenu"))
        let text = source[menu.lowerBound...]
        #expect(!text.contains("Allow") && !text.contains("Deny"))
        #expect(text.components(separatedBy: ".keyboardShortcut(").count == 8)
    }

    @Test("The live preview shows its own replies, and starts nothing")
    func preview() {
        let sample = PreviewSample()
        for mode in [CanvasReplyMode.flow, .slips] {
            let store = sample.replies(mode)
            #expect(store.replies.groups.count == 2)
            #expect((store.replies.open == nil) == (mode == .slips))
            store.perform(.dismiss(store.replies.groups[0].id))
            store.setPointer(store.replies.groups[0].id)
            #expect(!store.dismissFront())
            #expect(store.replies.groups.count == 2)
        }
    }
}
