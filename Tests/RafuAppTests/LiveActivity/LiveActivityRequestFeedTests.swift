import Foundation
import RafuCore
import RafuWidgetShared
import Testing

@testable import RafuApp

// The request feed: which requests get buttons, the whole-request rule, the
// "Show the request text" setting, the slot order and the oldest-first
// choice across terminals.

@MainActor
final class RequestFeedFixture {
    let store = AgentRequestStore()
    let clock = LiveActivityTestClock()
    var rows: [NotchAgentRow]
    var showsText = true
    private(set) var feed: LiveActivityRequestFeed!

    init(terminals: [UUID] = [UUID()], cli: ConductorCLIID = .claudeCode) {
        rows = terminals.enumerated().map { index, id in
            NotchAgentRow(
                id: id, title: "Terminal \(index)", cli: cli, phase: .needsYou, windowID: UUID())
        }
        feed = LiveActivityRequestFeed(
            store: store, rows: { [unowned self] in self.rows },
            showsText: { [unowned self] in self.showsText }, clock: clock)
    }

    var terminal: UUID { rows[0].id }

    func part() -> RafuActivityState.RequestPart? {
        var state = RafuActivityState(scene: .request, writtenAt: clock.now)
        feed.contribute(to: &state, now: clock.now)
        return state.request
    }

    @discardableResult
    func open(_ request: CanvasAgentRequest, on terminal: UUID? = nil) -> CanvasAgentRequest {
        _ = store.open(request, controllerID: terminal ?? self.terminal)
        feed.refresh()
        return request
    }
}

private func command(_ text: String, at seconds: TimeInterval = 0) -> CanvasAgentRequest {
    CanvasAgentRequest(
        kind: .command, command: text, receivedAt: Date(timeIntervalSince1970: seconds))
}

@MainActor
@Suite("Live Activity request feed")
struct LiveActivityRequestFeedTests {
    @Test("A command, permissions and a tool call get answer buttons")
    func answerableKinds() {
        let requests: [(CanvasAgentRequest, RafuActivityState.RequestPart.Kind)] = [
            (CanvasAgentRequest(kind: .command, command: "swift test"), .command),
            (CanvasAgentRequest(kind: .permissions, permissions: ["Network access"]), .permissions),
            (
                CanvasAgentRequest(
                    kind: .toolCall, command: #"{"title":"Bug"}"#, reason: "github.create_issue"),
                .toolCall
            ),
        ]
        for (request, kind) in requests {
            let fixture = RequestFeedFixture()
            fixture.open(request)
            let part = fixture.part()
            #expect(part?.kind == kind)
            #expect(part?.offersDeny == true)
            #expect(part?.offersAllow == true)
        }
    }

    @Test("A file change offers Deny but never Allow (no whole text)")
    func fileChangeHasNoAllow() {
        let fixture = RequestFeedFixture()
        fixture.open(
            CanvasAgentRequest(
                kind: .fileChange,
                fileChanges: [.init(path: "a.txt", kind: .create, body: "hi", isDiff: false)]))
        let part = fixture.part()
        #expect(part?.kind == .fileChange)
        #expect(part?.summary == nil)
        #expect(part?.offersAllow == false)
        #expect(part?.offersDeny == true)
    }

    @Test("Terminal-only requests, plans and questions show Open Rafu only")
    func terminalOnlyKinds() {
        let requests = [
            CanvasAgentRequest(kind: .command, command: "ls", terminalOnly: true),
            CanvasAgentRequest(kind: .plan, text: "Step one"),
            CanvasAgentRequest(
                kind: .userInput,
                questions: [
                    .init(
                        id: "q", header: "Pick", text: "Which?",
                        choices: [.init(label: "A", detail: "")])
                ]),
        ]
        for request in requests {
            let fixture = RequestFeedFixture()
            fixture.open(request)
            let part = fixture.part()
            #expect(part != nil)
            #expect(part?.offersAllow == false)
            #expect(part?.offersDeny == false)
            let buttons = RafuActivityPresentation.requestButtons(for: part!, showsControls: true)
            #expect(buttons.openRafu)
            #expect(!buttons.allow && !buttons.deny)
        }
    }

    @Test("Text longer than 120 characters gives no Allow")
    func longTextHasNoAllow() {
        let fixture = RequestFeedFixture()
        fixture.open(command(String(repeating: "a", count: 121)))
        let part = fixture.part()
        #expect(part?.offersAllow == false)
        #expect(part?.offersSession == false)
        #expect(part?.offersDeny == true)
        #expect(part?.summary?.count == 120)
    }

    @Test("A command with an extra fact (more than one line) gives no Allow")
    func extraFactsAreNotWhole() {
        let fixture = RequestFeedFixture()
        fixture.open(
            CanvasAgentRequest(
                kind: .command, command: "curl example.com",
                permissions: ["Network: https example.com"]))
        #expect(fixture.part()?.offersAllow == false)
    }

    @Test("Show the request text off: no text and no Allow")
    func textOff() {
        let fixture = RequestFeedFixture()
        fixture.showsText = false
        fixture.open(command("ls"))
        let part = fixture.part()
        #expect(part?.summary == nil)
        #expect(part?.offersAllow == false)
        #expect(part?.offersDeny == true)
    }

    @Test("Slots go 0, 1, 2, 0")
    func slotOrder() {
        let fixture = RequestFeedFixture()
        var slots: [Int] = []
        for index in 0..<4 {
            let request = fixture.open(command("step \(index)", at: Double(index)))
            slots.append(fixture.part()?.slot ?? -1)
            fixture.store.close(controllerID: fixture.terminal, key: request.key)
            fixture.feed.refresh()
        }
        #expect(slots == [0, 1, 2, 0])
        #expect(fixture.part() == nil)
    }

    @Test("A slot that a different request used in the last 5 s gives Open Rafu only")
    func slotReuseBlocksAnswers() {
        let fixture = RequestFeedFixture()
        for index in 0..<3 {
            let request = fixture.open(command("step \(index)", at: Double(index)))
            fixture.clock.advance(by: 1)
            fixture.store.close(controllerID: fixture.terminal, key: request.key)
            fixture.feed.refresh()
        }
        // Slot 0 was released 2 s ago, by "step 0".
        let reused = fixture.open(command("step 3", at: 3))
        var part = fixture.part()
        #expect(part?.slot == 0)
        #expect(part?.offersAllow == false)
        #expect(part?.offersDeny == false)
        #expect(part?.summary == "step 3")
        let buttons = RafuActivityPresentation.requestButtons(for: part!, showsControls: true)
        #expect(buttons == .init(deny: false, allowForSession: false, allow: false, openRafu: true))
        fixture.feed.noteOnScreen(true)
        fixture.clock.advance(by: 1)
        #expect(!fixture.feed.answer(.deny, slot: 0))
        #expect(fixture.store.decision(for: fixture.terminal, key: reused.key) == nil)

        // 5 s after the release: the timer gives the buttons back, and the
        // quiet time starts again.
        #expect(fixture.clock.pendingTimers == 1)
        fixture.clock.advance(by: 2)
        #expect(fixture.clock.pendingTimers == 0)
        fixture.feed.noteOnScreen(true)
        part = fixture.part()
        #expect(part?.offersAllow == true)
        #expect(part?.offersDeny == true)
        #expect(!fixture.feed.answer(.allow, slot: 0))
        fixture.clock.advance(by: 0.6)
        #expect(fixture.feed.answer(.allow, slot: 0))
        #expect(fixture.store.decision(for: fixture.terminal, key: reused.key) == .accept)
    }

    @Test("A slot used more than 5 s ago gives the answer buttons at once")
    func slotReuseAfterTheInterval() {
        let fixture = RequestFeedFixture()
        for index in 0..<3 {
            let request = fixture.open(command("step \(index)", at: Double(index)))
            fixture.store.close(controllerID: fixture.terminal, key: request.key)
            fixture.feed.refresh()
            fixture.clock.advance(by: 3)
        }
        fixture.open(command("step 3", at: 3))
        let part = fixture.part()
        #expect(part?.slot == 0)
        #expect(part?.offersAllow == true)
        #expect(part?.offersDeny == true)
        #expect(fixture.clock.pendingTimers == 0)
    }

    @Test("The oldest request across terminals shows first")
    func oldestFirst() {
        let fixture = RequestFeedFixture(terminals: [UUID(), UUID()])
        fixture.open(command("newer", at: 20), on: fixture.rows[0].id)
        let older = fixture.open(command("older", at: 10), on: fixture.rows[1].id)
        #expect(fixture.feed.shown?.key == older.key)
        #expect(fixture.part()?.terminalTitle == "Terminal 1")
        #expect(fixture.part()?.agentID == "claudeCode")
    }

    @Test("An answered request shows Sending and keeps its slot")
    func sendingKeepsSlot() {
        let fixture = RequestFeedFixture()
        let request = fixture.open(command("ls"))
        fixture.clock.advance(by: 1)
        fixture.feed.noteOnScreen(true)
        fixture.clock.advance(by: 1)
        #expect(fixture.feed.answer(.allow, slot: 0))
        #expect(fixture.store.decision(for: fixture.terminal, key: request.key) == .accept)
        #expect(fixture.part()?.sending == true)
        #expect(fixture.part()?.slot == 0)
        #expect(!fixture.feed.answer(.deny, slot: 0))
    }
}
