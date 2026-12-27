import CoreGraphics
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// A board with one agent, a note and a frame of the user with two cards.
@MainActor
struct ChatFrameFillFixture {
    let agent: CanvasAgentFixture
    let frame: CanvasCardID
    let controllerID: UUID
    let log = CanvasAgentCenter.shared.boardChanges

    var board: CanvasBoardState { agent.board }
    var changes: [ChatBoardChange] { log.entries(controllerID: controllerID).map(\.change) }

    init(title: String = "Message flow", isEmpty: Bool = false) async throws {
        agent = try await CanvasAgentFixture()
        controllerID = try #require(agent.session.terminal.sessions.first?.id)
        frame = try agent.board.createEmptyFrame(title: title, center: CGPoint(x: 900, y: 700))
        if !isEmpty {
            try agent.board.appendToFrame(
                frame,
                cards: [
                    CanvasCard(
                        title: "Mine", rect: CanvasRect(x: 700, y: 600, width: 200, height: 120),
                        content: .note(snapshot: "mine")),
                    CanvasCard(
                        title: "Also mine",
                        rect: CanvasRect(x: 700, y: 800, width: 200, height: 120),
                        content: .note(snapshot: "also mine")),
                ])
        }
        agent.board.setAgentControlMode(.allow)
    }

    static func spec(nodes: Int = 4, frame: String? = nil) -> [String: Any] {
        let icons = ["browser", "api", "database", "server"]
        var spec: [String: Any] = [
            "nodes": (0..<nodes).map {
                [
                    "id": "n\($0)", "label": "Node \($0)", "pack_id": "common",
                    "icon_id": icons[$0 % icons.count],
                ]
            },
            "edges": (1..<max(1, nodes)).map { ["from": "n\($0 - 1)", "to": "n\($0)"] },
        ]
        spec["frame"] = frame
        return spec
    }

    func fill(_ id: CanvasCardID? = nil, nodes: Int = 4) async throws -> CanvasBridgeResponse {
        try await agent.call(
            "diagram_build",
            [
                "spec": Self.spec(nodes: nodes),
                "frame_id": (id ?? frame).rawValue.uuidString,
            ])
    }

    var members: Set<CanvasCardID> {
        Set(board.cards.first { $0.id == frame }?.content.diagramFrame?.memberIDs ?? [])
    }
}

@Suite("An agent fills a frame")
@MainActor
struct ChatFrameFillTests {
    @Test("New nodes go beside the cards of the user, and no card of the user changes")
    func addsOnly() async throws {
        let fixture = try await ChatFrameFillFixture()
        let board = fixture.board
        let chosen = fixture.agent.cards[1].id
        board.select([chosen])
        let before = board.cards
        let links = board.connections
        let response = try await fixture.fill()
        #expect(response.error == nil)
        #expect(response.toolResult?.nodeID == fixture.frame.rawValue.uuidString)

        // Every card that was there is equal, in the same order. The frame has
        // only more members and more room for them.
        let kept = Array(board.cards.prefix(before.count))
        #expect(kept.map(\.id) == before.map(\.id))
        #expect(kept.filter { $0.id != fixture.frame } == before.filter { $0.id != fixture.frame })
        #expect(Array(board.connections.prefix(links.count)) == links)
        let new = board.cards.dropFirst(before.count)
        #expect(new.count == 4 && board.connections.count == links.count + 3)
        let frame = try #require(board.cards.first { $0.id == fixture.frame })
        #expect(frame.title == "Message flow")
        #expect(fixture.members.isSuperset(of: new.map(\.id)))
        #expect(fixture.members.count == 6)
        for card in new {
            #expect(frame.rect.cgRect.contains(card.rect.cgRect))
            for old in before where old.id != fixture.frame {
                #expect(!card.rect.cgRect.intersects(old.rect.cgRect), "\(old.title)")
            }
        }
        #expect(board.selection == [chosen])

        // One Undo step takes all of it back.
        board.performUndo()
        #expect(board.cards == before && board.connections == links)
    }

    @Test("In an empty frame the diagram starts at its top left, and wide ones go below")
    func places() async throws {
        let fixture = try await ChatFrameFillFixture(isEmpty: true)
        let empty = try #require(fixture.board.cards.first { $0.id == fixture.frame }).rect
        #expect(try await fixture.fill().error == nil)
        let first = fixture.board.cards.filter { fixture.members.contains($0.id) }.map(\.rect)
        #expect(first.map(\.x).min() == empty.x + CanvasFrameLayout.padding)
        #expect(first.allSatisfy { $0.y >= empty.y + CanvasFrameLayout.padding })
        // The second one is at the right. More of them would make the frame too
        // wide to show, so they go below.
        var bottom = first.map { $0.y + $0.height }.max() ?? 0
        var wentBelow = false
        for _ in 0..<4 {
            let old = fixture.members
            #expect(try await fixture.fill().error == nil)
            let new = fixture.board.cards.filter {
                fixture.members.contains($0.id) && !old.contains($0.id)
            }.map(\.rect)
            wentBelow = wentBelow || (new.map(\.y).min() ?? 0) > bottom
            bottom = max(bottom, new.map { $0.y + $0.height }.max() ?? 0)
        }
        #expect(wentBelow)
        #expect(
            fixture.changes.map(\.place) == [.filledFrame]
                + Array(repeating: .changedFrame, count: 4))
    }

    @Test("Only a frame of this board, and never more than the limits")
    func refusals() async throws {
        let fixture = try await ChatFrameFillFixture()
        let other = CanvasBoardState(document: CanvasDocument(title: "Other"))
        let foreign = try other.createEmptyFrame(title: "Private title", center: .zero)
        // Also with Ask: no question comes for a wrong ID.
        for mode in [CanvasAgentControlMode.allow, .ask] {
            fixture.board.setAgentControlMode(mode)
            let before = fixture.board.cards
            for id in [foreign, fixture.agent.cards[1].id, CanvasCardID()] {
                let error = try #require(try await fixture.fill(id).error)
                #expect(error.contains("not a frame in this Ensemble"))
                #expect(!error.contains("Private"))
            }
            #expect(fixture.board.cards == before)
            #expect(CanvasAgentCenter.shared.approvals(for: fixture.board.id).isEmpty)
        }
        fixture.board.setAgentControlMode(.allow)
        let room = CanvasLimits.cards - fixture.board.cards.count
        try fixture.board.edit { document in
            for index in 0..<(room - 3) {
                document.cards.append(
                    CanvasCard(
                        title: "n\(index)",
                        rect: CanvasRect(x: 0, y: Double(index) * 200, width: 200, height: 120),
                        content: .note(snapshot: "")))
            }
        }
        let full = fixture.board.cards
        #expect(try await fixture.fill().error != nil)
        #expect(fixture.board.cards == full)
        guard case .failed = fixture.changes.last?.outcome else {
            Issue.record("The chat does not tell that the board is full")
            return
        }
    }

    @Test("The question has the title that the board has, whatever the request says")
    func title() async throws {
        let fixture = try await ChatFrameFillFixture(title: "Orders\u{202E} “A”")
        fixture.board.setAgentControlMode(.ask)
        var call = try CanvasAgentToolCall.parse(
            tool: "diagram_build",
            arguments: [
                "spec": ChatFrameFillFixture.spec(),
                "frame_id": fixture.frame.rawValue.uuidString,
            ])
        call.frameTitle = "Another frame"
        let request = CanvasBridgeRequest(
            token: fixture.agent.token, operation: "tool", clientID: fixture.agent.client,
            provider: "claude", agentCall: call)
        let task = Task { await fixture.agent.bridge.handle(request) }
        let approval = try #require(await fixture.agent.pendingApproval())
        #expect(approval.call.frameTitle == "Orders 'A'")
        #expect(approval.call.approvalSummary.contains("Frame: Orders 'A'"))
        #expect(
            ChatDiagramApprovalCard.question(
                approval.call, name: "Claude", addsToDiagram: false)
                == "Claude asks to build a diagram in the frame “Orders 'A'”")
        #expect(
            ChatDiagramApprovalCard.detail(approval.call)
                == "4 nodes and 3 arrows. Agents make diagrams. They do not draw by hand.")
        // The card never makes the minimum size of the window tall.
        let card = NSHostingController(
            rootView: ChatApprovalBlock(
                controllerID: fixture.controllerID, board: fixture.board,
                session: fixture.agent.session, panel: ChatPanelSelection()))
        #expect((60...400).contains(card.sizeThatFits(in: .zero).height))
        let before = fixture.board.cards
        CanvasAgentCenter.shared.decide(approval.id, .deny)
        #expect(await task.value.error == CanvasAgentActions.deniedMessage)
        #expect(fixture.board.cards == before)
        #expect(fixture.changes.map(\.outcome) == [.denied])
        #expect(fixture.changes.first?.title == "Orders 'A'")
    }

    @Test("A frame that goes away while the question waits is not filled")
    func goneFrame() async throws {
        let fixture = try await ChatFrameFillFixture()
        fixture.board.setAgentControlMode(.ask)
        let task = Task { try await fixture.fill() }
        let approval = try #require(await fixture.agent.pendingApproval())
        try fixture.board.removeFromBoard([fixture.frame])
        let before = fixture.board.cards
        CanvasAgentCenter.shared.decide(approval.id, .once)
        #expect(try await task.value.error != nil)
        #expect(fixture.board.cards == before)
    }

    @Test("Agent control Off changes nothing, and the chat says so")
    func off() async throws {
        let fixture = try await ChatFrameFillFixture()
        fixture.board.setAgentControlMode(.off)
        let before = fixture.board.cards
        #expect(try await fixture.fill().error != nil)
        #expect(fixture.board.cards == before)
        #expect(fixture.changes.map(\.outcome) == [.blocked])
    }

    @Test("Undo in the chat is there only until the next change of the board")
    func undo() async throws {
        let fixture = try await ChatFrameFillFixture()
        let board = fixture.board
        let before = board.cards
        #expect(try await fixture.fill(nodes: 1).error == nil)
        let first = try #require(fixture.changes.last)
        guard case .built(let nodeIDs, let links) = first.outcome else {
            Issue.record("No diagram")
            return
        }
        #expect(nodeIDs.count == 1 && links == 0 && first.frameID == fixture.frame.rawValue)
        #expect(ChatFrameResultText.counts(nodes: 1, links: 0) == "1 node, 0 arrows")
        #expect(ChatFrameResultText.note(first, on: board) == "You can edit it.")
        #expect(fixture.log.canUndo(first.id, on: board))

        // Another edit: Undo would take that one back.
        try board.add(title: "Later", content: .note(snapshot: ""))
        #expect(!fixture.log.canUndo(first.id, on: board))
        fixture.log.undo(first.id, on: board)
        #expect(board.cards.contains { $0.title == "Later" })
        board.performUndo()
        #expect(fixture.log.canUndo(first.id, on: board))

        // Only the newest diagram has Undo.
        #expect(try await fixture.fill(nodes: 2).error == nil)
        let second = try #require(fixture.changes.last)
        #expect(!fixture.log.canUndo(first.id, on: board))
        fixture.log.undo(second.id, on: board)
        #expect(!fixture.log.canUndo(second.id, on: board))
        let undone = try #require(fixture.changes.last)
        #expect(undone.isUndone)
        #expect(ChatFrameResultText.note(undone, on: board) == "Undone. The frame is as before.")
        #expect(board.cards.count == before.count + 1)
        // Redo on the board brings the diagram back, so the card says that.
        board.performRedo()
        #expect(ChatFrameResultText.note(undone, on: board) == "You can edit it.")
    }

    @Test("The voice can fill a frame, also with a card in focus, and the chat has no card")
    func voice() async throws {
        let fixture = try await ChatFrameFillFixture()
        let suite = TestDefaultsSuite.name("dev.rafu.frame-voice-tests")
        defer { TestDefaultsSuite.remove(suite) }
        let host = FakeVoiceToolHost(
            session: fixture.agent.session, board: fixture.board, viewHost: nil, suite: suite)
        fixture.board.select([fixture.agent.cards[1].id])
        func run(_ frame: CanvasCardID) async throws -> VoiceToolOutcome {
            let arguments: [String: Any] = [
                "spec": ChatFrameFillFixture.spec(), "frame_id": frame.rawValue.uuidString,
            ]
            let json = String(
                decoding: try JSONSerialization.data(withJSONObject: arguments), as: UTF8.self)
            return await VoiceToolExecutor.run(
                name: "diagram_build", argumentsJSON: json, host: host)
        }
        #expect(try await run(CanvasCardID()).output.contains("not a frame in this Ensemble"))
        #expect(fixture.members.count == 2)
        _ = try await run(fixture.frame)
        #expect(fixture.members.count == 6)
        #expect(fixture.changes.isEmpty)
        #expect(fixture.log.entries(controllerID: host.callerID).isEmpty)
    }

    @Test("A diagram with a new frame is one step, and Undo takes the frame too")
    func newFrame() async throws {
        let fixture = try await ChatFrameFillFixture()
        let before = fixture.board.cards
        let response = try await fixture.agent.call(
            "diagram_build", ["spec": ChatFrameFillFixture.spec(frame: "Checkout")])
        #expect(response.error == nil)
        let change = try #require(fixture.changes.last)
        #expect(change.place == .newFrame && change.title == "Checkout")
        #expect(change.frameID?.uuidString == response.toolResult?.nodeID)
        #expect(fixture.board.selection.map(\.rawValue) == [change.frameID])
        fixture.log.undo(change.id, on: fixture.board)
        #expect(fixture.board.cards == before)
    }

    @Test("The log keeps 50 entries for a terminal, and none after the terminal is gone")
    func limits() async throws {
        let log = ChatBoardChangeLog()
        let (one, two) = (UUID(), UUID())
        let call = try CanvasAgentToolCall.parse(
            tool: "diagram_build", arguments: ["spec": ChatFrameFillFixture.spec()])
        for second in 0..<60 {
            log.noteRefused(
                call, .denied, controllerID: one,
                now: Date(timeIntervalSince1970: Double(second)))
        }
        log.noteRefused(call, .expired, controllerID: two)
        log.noteRefused(CanvasAgentToolCall(tool: .noteCreate), .denied, controllerID: two)
        let dates = log.entries(controllerID: one).map(\.date.timeIntervalSince1970)
        #expect(dates.count == ChatBoardChangeLog.entryLimit && dates.first == 10)
        #expect(log.entries(controllerID: two).count == 1)
        let revision = log.revision
        log.clear(controllerID: one)
        #expect(log.entries(controllerID: one).isEmpty && log.revision != revision)

        let fixture = try await ChatFrameFillFixture()
        #expect(try await fixture.fill().error == nil)
        #expect(fixture.changes.count == 1)
        fixture.agent.bridge.remove(
            try #require(fixture.agent.session.terminal.sessions.first))
        #expect(fixture.changes.isEmpty)
    }

    @Test("The diagrams stand between the lines of the file, by their time")
    func order() throws {
        func date(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }
        var log = ChatConversationLog()
        log.append(
            [1.0, 5.0].enumerated().map { index, seconds in
                ChatEvent(
                    id: .init(sessionID: "s", line: UInt64(index)), order: UInt64(index),
                    timestamp: date(seconds), kind: .agentReply(text: "\(Int(seconds))"))
            }, arrival: nil)
        let changes = [3.0, 9.0].map {
            ChatBoardChangeLog.Entry(
                date: date($0),
                change: ChatBoardChange(
                    place: .board, frameID: nil, title: "\(Int($0))", outcome: .denied))
        }
        let events = log.content(with: [], changes: changes).events
        #expect(
            events.map { event -> String? in
                switch event.kind {
                case .agentReply(let text): text
                case .boardChange(let change): change.title
                default: nil
                }
            } == ["1", "3", "5", "9"])
        #expect(Set(events.map(\.id)).count == 4)
        #expect(events.map(\.order) == events.map(\.order).sorted())
    }
}
