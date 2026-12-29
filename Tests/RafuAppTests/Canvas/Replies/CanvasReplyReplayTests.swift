import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The first real test of the replies (2026-12-29): the user writes in the
/// terminal of Claude on the board, three agents answer Claude, and Rafu types
/// the line of a waiting message for Grok Build.
@Suite("Replies on the board: the first real test")
@MainActor
struct CanvasReplyReplayTests {
    private typealias World = ReplyStoreWorld

    /// The real nudge for the terminal of Grok Build, with the clock of the
    /// store, an invented screen and an invented daemon.
    @MainActor
    private final class Nudge {
        /// The empty prompt of `grok`, as in the tests of the nudge.
        private static let idlePrompt = [
            "    Worked for 22s", "", "  ╭" + String(repeating: "─", count: 40) + "╮",
            "  │ ❯" + String(repeating: " ", count: 37) + "│",
            "  ╰" + String(repeating: "─", count: 22) + " Grok 4.7 (high) ─╯", "",
            "  Shift+Tab:mode  │  Ctrl+x:shortcuts            [unified]", "",
        ]

        let world: World
        var waiting = 0
        private(set) var typed = 0
        private var status: AntigravityStatusSnapshot
        private var sequence = 1
        private(set) var nudge: AntigravityMessageNudge!
        var id: UUID { world.grok.controllerID! }

        init(_ world: World) {
            self.world = world
            status = AntigravityStatusSnapshot(
                status: AntigravityTerminalStatus(state: .done, app: .grok), sequence: 1,
                receivedAt: world.clock.now)
            nudge = AntigravityMessageNudge(
                requests: world.requests, waiting: { [unowned self] _ in waiting },
                waiterHolds: { _ in false }, lookup: { [unowned self] _ in terminal },
                setting: { _ in .init(tellsIdleAgent: true, mode: .allow) },
                schedule: { [unowned world] delay, work in
                    let task = Task { @MainActor in }
                    _ = world.clock.schedule(after: delay) { if !task.isCancelled { work() } }
                    return task
                },
                now: { [unowned world] in world.clock.now }, entryName: "rafu")
        }

        private var terminal: AntigravityMessageNudge.Terminal {
            .init(
                agent: .grokBuild, status: status, lastUserKey: nil,
                readScreen: { Self.idlePrompt },
                typeLine: { [unowned self] _ in
                    typed += 1
                    return true
                }, pressSpace: { true },
                // As in the log: "Grok Build 2.0.25 is not a checked version".
                sendByProtocol: { _ in .unavailable("version=2.0.25") })
        }

        func report(_ state: AntigravityTerminalStatus.State) {
            sequence += 1
            status = AntigravityStatusSnapshot(
                status: AntigravityTerminalStatus(state: state, app: .grok), sequence: sequence,
                receivedAt: world.clock.now)
            nudge.statusChanged(id)
        }

        func messages(_ count: Int) {
            waiting = count
            nudge.waitingChanged(id)
        }
    }

    private static func hasNotice(_ world: World) -> Bool {
        world.grok.controllerID.flatMap(world.requests.current(for:))
            .map(AntigravityMessageNudge.isMessageNotice) == true
    }

    @Test("A request that opens and closes within a second shows nothing and says nothing")
    func shortRequest() async throws {
        for request in [
            CanvasAgentRequest(kind: .command, command: "swift test"),
            CanvasAgentRequest(
                kind: .notice, reason: AntigravityMessageNudge.noticeReason, text: "1 message",
                offersSessionAllow: false, offersCancel: false),
        ] {
            let world = World()
            await world.start()
            let controller = try #require(world.codex.controllerID)
            _ = world.requests.open(request, controllerID: controller)
            await world.settle()
            #expect(world.kinds.isEmpty)
            world.clock.advance(by: 0.3)
            world.requests.close(controllerID: controller, key: request.key)
            await world.settle()
            world.clock.advance(by: 5)
            #expect(world.kinds.isEmpty)
            #expect(world.log.said.isEmpty)
            #expect(world.clock.pendingTimers == 0)
        }
    }

    @Test("The line that Rafu types for Grok Build makes no flash")
    func nudgeMakesNoFlash() async {
        let world = World()
        world.directory.entries = [world.claude, world.codex, world.antigravity, world.grok]
        await world.start()
        let nudge = Nudge(world)
        world.clock.advance(by: 3)
        nudge.messages(1)
        world.clock.advance(by: 2)
        await world.settle()
        #expect(nudge.typed == 1)
        #expect(!Self.hasNotice(world), "One message and one line open no notice")

        // The message of another agent comes before Grok Build reports its turn.
        nudge.messages(2)
        #expect(Self.hasNotice(world))
        await world.settle()
        #expect(world.kinds.isEmpty)
        world.clock.advance(by: 0.3)
        nudge.report(.working)
        #expect(!Self.hasNotice(world))
        await world.settle()
        #expect(world.kinds.isEmpty)
        #expect(world.log.said.isEmpty)
        world.store.stop()
    }

    /// The user writes to Claude in its terminal. Claude writes to the three others,
    /// and they answer Claude. The times are those of the log, after 10:02:43.
    ///
    /// - Parameter isReadable: False when the board is so small that no terminal
    ///   shows its text.
    @Test("The exchange of the agents shows, step by step", arguments: [true, false])
    func exchange(isReadable: Bool) async throws {
        let world = World()
        let card = try world.addCard()
        let claude = world.agent(on: card)
        let (codex, antigravity, grok) = (world.codex, world.antigravity, world.grok)
        world.directory.entries = [claude, codex, antigravity, grok]
        world.board.visibleSize = CGSize(width: 1400, height: 800)
        world.board.setViewport(.init(scale: isReadable ? 1 : 0.4, x: 0, y: 0))
        world.board.focus(card)
        await world.start()
        let nudge = Nudge(world)
        let store = world.store
        func titles() -> [String] {
            store.replies.pairs.shown.compactMap { pair in
                pair.messages.last.map { "\($0.ends.title(store.agents)): \($0.line)" }
            }
        }
        /// A reply of Claude shows only when nobody can read its terminal.
        let replies: [CanvasReplyGroup.Kind] = isReadable ? [] : [.reply]

        // 10:02:43, and the first answer of Claude at 10:02:54.
        world.ask(claude)
        world.clock.advance(by: 11)
        await world.say(claude, "I resume the links and start the ping pong.")
        #expect(world.kinds == replies)
        #expect(store.replies.pairs.all.isEmpty)

        // 10:02:57: Claude writes to each agent.
        world.clock.advance(by: 3)
        for agent in [codex, antigravity, grok] {
            world.send(from: claude, to: agent, "PING \(agent.name)")
        }
        nudge.messages(1)
        await world.settle()
        #expect(
            titles() == [
                "Claude Code to Codex: PING Codex",
                "Claude Code to Antigravity: PING Antigravity",
            ])
        #expect(store.replies.pairs.foldedCount == 1)

        // 10:02:59: Codex answers. Its slip has the new line, and no second slip comes.
        world.clock.advance(by: 2)
        world.send(from: codex, to: claude, "PONG from Codex")
        world.add(.agentReply(text: "I sent the PONG."), to: codex)
        await world.settle()
        #expect(titles().first == "Codex to Claude Code: PONG from Codex")
        #expect(store.replies.pairs.all.map(\.count) == [2, 1, 1])
        #expect(world.kinds.isEmpty, "The reply of Claude had its time, and Codex shows none")

        // 10:03:02: Rafu types the line for Grok Build. A notice opens and closes.
        world.clock.advance(by: 3)
        await world.settle()
        #expect(nudge.typed == 1)
        nudge.messages(2)
        #expect(Self.hasNotice(world))
        await world.settle()
        #expect(world.kinds.isEmpty)
        world.clock.advance(by: 0.3)
        nudge.report(.working)
        await world.settle()
        #expect(world.kinds.isEmpty, "No flash")

        // 10:03:06: the two others answer.
        world.clock.advance(by: 0.7)
        await world.say(claude, "Codex answered.")
        #expect(world.kinds == replies)
        world.clock.advance(by: 3)
        world.send(from: antigravity, to: claude, "PONG from Antigravity")
        world.send(from: grok, to: claude, "PONG from Grok Build")
        await world.settle()
        #expect(
            titles() == [
                "Antigravity to Claude Code: PONG from Antigravity",
                "Grok Build to Claude Code: PONG from Grok Build",
            ])
        #expect(world.kinds == replies)
        #expect(store.replies.unseenCount == 0 || !isReadable)

        // Then all of it leaves, and nothing runs.
        world.clock.advance(by: 60)
        await world.settle()
        #expect(store.replies.pairs.all.isEmpty)
        #expect(world.kinds.isEmpty)
        #expect(world.clock.pendingTimers == 0)
        #expect(!world.log.said.contains { $0.contains("asks") })
        #expect(Set(world.log.marked) == [card], "Only the conversation of Claude is read")
        store.stop()
    }
}
