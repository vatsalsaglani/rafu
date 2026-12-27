import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Chat messages about a frame: composer, rows and the result card")
@MainActor
struct ChatFrameMessageTests {
    private let agents = ChatFixtures.agents
    private let session = WorkspaceSession()
    private let board = CanvasBoardState(document: CanvasDocument(title: "Orb redesign"))
    private let reference = "In the frame “Message flow”:"

    /// A model that the user asked about a new frame, with its words in place.
    private func asked(_ model: ChatScreenModel = ChatScreenModel()) throws -> (
        ChatScreenModel, CanvasCardID
    ) {
        let frame = try board.createEmptyFrame(title: "Message flow", center: .zero)
        model.ask(aboutFrame: frame)
        #expect(model.answerFocusRequest(on: board))
        return (model, frame)
    }

    private func send(_ model: ChatScreenModel, _ sender: ChatFixtureSender) {
        model.send(agents: agents, board: board, session: session, sender: sender)
    }

    // MARK: Composer

    @Test("The words for the frame come before the text, one time")
    func words() throws {
        let model = ChatScreenModel()
        model.draft = "draw the flow"
        let (_, frame) = try asked(model)
        #expect(model.draft == "\(reference) draw the flow")
        #expect(model.frameReference == frame)
        #expect(!model.answerFocusRequest(on: board))
        // Again, and then another frame: never two references.
        model.ask(aboutFrame: frame)
        #expect(model.answerFocusRequest(on: board))
        #expect(model.draft == "\(reference) draw the flow")
        let other = try board.createEmptyFrame(title: "Second", center: .zero)
        model.ask(aboutFrame: other)
        #expect(model.answerFocusRequest(on: board))
        #expect(model.draft == "In the frame “Second”: draw the flow")
        #expect(model.frameReference == other)
    }

    @Test("A send gives the frame to the sender one time, and a refusal keeps it")
    func sends() throws {
        let (model, frame) = try asked()
        let sender = ChatFixtureSender()
        // The reference alone is no message.
        #expect(model.isDraftEmpty && !model.canSend(in: agents))
        send(model, sender)
        #expect(sender.sent.isEmpty)
        model.draft += "draw it"
        #expect(model.canSend(in: agents))
        sender.refusal = "No."
        send(model, sender)
        #expect(model.frameReference == frame && model.refusal == "No.")
        sender.refusal = nil
        sender.hold = .stopped
        send(model, sender)
        #expect(sender.sent.map(\.text) == ["\(reference) draw it"])
        #expect(sender.frames == [frame])
        #expect(model.frameReference == nil && model.draft.isEmpty)
        model.draft = "Next"
        send(model, sender)
        #expect(sender.frames == [frame, nil])
    }

    @Test("Without its words the message is not about the frame")
    func deleted() throws {
        for text in ["", "draw it", "In the frame “Message”: draw it"] {
            let (model, _) = try asked()
            model.draft = text
            #expect(model.frameReference == nil && model.draft == text)
        }
        // The user can write round the words.
        let (model, frame) = try asked()
        model.draft = "Hi. \(reference) draw it"
        #expect(model.frameReference == frame)
    }

    @Test("When the frame is gone, the text stays, the user reads why, and nothing is sent")
    func frameGone() throws {
        let (model, frame) = try asked()
        model.draft += "draw it"
        let sender = ChatFixtureSender()
        try board.removeFromBoard([frame])
        send(model, sender)
        #expect(sender.sent.isEmpty)
        #expect(model.draft == "draw it" && model.frameReference == nil)
        #expect(model.frameNotice != nil)
        send(model, sender)
        #expect(sender.frames == [nil])
        #expect(model.frameNotice == nil || model.draft.isEmpty)
        // It went away before the composer could show.
        model.ask(aboutFrame: frame)
        #expect(model.answerFocusRequest(on: board))
        #expect(model.frameReference == nil && model.draft.isEmpty)
    }

    @Test("The node ID counts for the size of a line with a file")
    func size() async throws {
        let folder = try ChatAttachmentTestFolder()
        defer { folder.remove() }
        let (model, frame) = try asked(ChatScreenModel(files: folder.files))
        await model.addFiles([try folder.file("a.txt")]).value
        let id = ChatFrameLine.make(text: "", frameID: frame.rawValue).utf8.count
        let line = ChatAttachmentLine.make(text: model.draft, attachments: model.attachments)
        let room = ChatMessageSender.maximumBytes - line.utf8.count
        let words = model.draft
        model.draft = words + String(repeating: "x", count: room - id)
        #expect(model.canSend(in: agents))
        model.draft = words + String(repeating: "x", count: room)
        #expect(!model.canSend(in: agents))
    }

    @Test("A message that comes back has its frame again")
    func putBack() throws {
        let frame = try board.createEmptyFrame(title: "Message flow", center: .zero)
        let model = ChatScreenModel()
        model.putBack("\(reference) draw it", attachments: [], frame: frame)
        #expect(model.frameReference == frame && !model.isDraftEmpty)
        // One message is about one frame: the first one stays.
        model.putBack("In the frame “B”: x", attachments: [], frame: CanvasCardID())
        #expect(model.frameReference == frame)
        let plain = ChatScreenModel()
        plain.putBack("draw it", attachments: [], frame: frame)
        #expect(plain.frameReference == nil)
    }

    @Test("The composer puts the words in and takes the keyboard")
    func composer() async throws {
        let frame = try board.createEmptyFrame(title: "Message flow", center: .zero)
        let model = ChatScreenModel()
        model.ask(aboutFrame: frame)
        let view = NSHostingView(
            rootView: ChatComposer(
                agents: agents, model: model, board: board, session: session, sender: nil))
        view.frame = CGRect(x: 0, y: 0, width: 600, height: 200)
        let window = hiddenWindow(view)
        defer { window.close() }
        try await until("the words") { model.draft == "\(reference) " }
        try board.removeFromBoard([frame])
        try await until("the frame goes") { model.frameReference == nil }
        #expect(model.draft.isEmpty && model.frameNotice != nil)
    }

    // MARK: Rows

    @Test("A sent line shows its words without the node ID; a line in doubt shows in full")
    func rows() throws {
        let frame = CanvasCardID()
        let file = try #require(ChatAttachmentRef(path: "/a/b.png", kind: .image))
        func row(_ line: String) -> ChatRow.Content? {
            ChatRowMapper(events: ChatFixtures.events([.userMessage(text: line, attachments: [])]))
                .content().rows.first?.content
        }
        let text = "\(reference) draw it"
        let line = ChatFrameLine.make(text: text, frameID: frame.rawValue)
        #expect(row(line) == .user(text: text, attachments: []))
        #expect(
            row(ChatAttachmentLine.make(text: line, attachments: [file]))
                == .user(text: text, attachments: [file]))
        for doubt in [line + " now", String(line.dropLast()), "x (Rafu frame_id: 1)"] {
            #expect(row(doubt) == .user(text: doubt, attachments: []))
        }
        let pending = ChatPendingMessage(
            text: line, displayText: text, attachments: [], sentAt: Date())
        let rows = ChatRowMapper(events: [], pending: [pending]).content().rows
        #expect(rows.compactMap(\.frame) == [frame])
    }

    @Test("Each result has its words")
    func resultWords() {
        func change(_ outcome: ChatBoardChange.Outcome, undone: Bool = false) -> ChatBoardChange {
            ChatBoardChange(
                place: .filledFrame, frameID: UUID(), title: "Flow", outcome: outcome,
                isUndone: undone)
        }
        let built = ChatBoardChange.Outcome.built(nodeIDs: [UUID()], links: 1)
        #expect(
            ChatFrameResultText.note(change(built), on: board) == "It is not in the Ensemble now.")
        #expect(
            ChatFrameResultText.note(change(built, undone: true), on: board)
                == "Undone. The frame is as before.")
        #expect(
            ChatFrameResultText.spoken(change(built), name: "Claude")
                == "Diagram Flow by Claude, 1 node, 1 arrow")
        #expect(
            ChatFrameResultText.spoken(change(.denied), name: "Claude")
                == "Diagram Flow of Claude: Denied.")
        #expect(ChatFrameResultText.refusal(.failed(reason: "Full.")).reason == "Full.")
        let row = ChatRowMapper(events: ChatFixtures.events([.boardChange(change(.denied))]))
            .content().rows.first
        guard case .boardChange = row?.content else {
            Issue.record("The change has no row")
            return
        }
    }

    // MARK: Pictures

    private func hiddenWindow(_ view: NSView) -> NSWindow {
        let window = NSWindow(
            contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = view
        view.layoutSubtreeIfNeeded()
        return window
    }

    /// Set `RAFU_FRAME_PICTURES` to a folder to get the pictures for the
    /// comparison with the mock. It draws for some seconds.
    @Test(
        "Pictures of each state",
        .enabled(if: ProcessInfo.processInfo.environment["RAFU_FRAME_PICTURES"] != nil))
    func pictures() async throws {
        let folder = URL(
            filePath: try #require(ProcessInfo.processInfo.environment["RAFU_FRAME_PICTURES"]))
        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            for state in ["composer", "approval", "result", "undone", "denied", "blocked"] {
                let picture = try await picture(state, theme: theme)
                let name = "\(state)-\(theme.isDark ? "indigo" : "khadi").png"
                try picture.write(to: folder.appending(path: name))
            }
        }
    }

    private func picture(_ state: String, theme: RafuTheme) async throws -> Data {
        let fixture = try await ChatFrameFillFixture(isEmpty: true)
        let board = fixture.board
        let model = ChatScreenModel()
        let agent = ChatAgentEntry(
            cardID: fixture.agent.cards[0].id, controllerID: fixture.controllerID, name: "Claude",
            mention: "@claude", cli: .claudeCode, program: .claudeCode, status: .working,
            startedBy: .user, runState: .running, startedProgram: .claudeCode, isAgentSeen: true)
        let spec: [String: Any] = [
            "nodes": [
                ["id": "a", "label": "You", "pack_id": "common", "icon_id": "user"],
                ["id": "b", "label": "Claude", "pack_id": "common", "icon_id": "server"],
                ["id": "c", "label": "Codex", "pack_id": "common", "icon_id": "server"],
                ["id": "d", "label": "Neon", "pack_id": "common", "icon_id": "server"],
                ["id": "e", "label": "Grok", "pack_id": "common", "icon_id": "server"],
            ],
            "edges": [
                ["from": "a", "to": "b", "label": "instruction"],
                ["from": "b", "to": "c", "label": "run the tests"],
                ["from": "b", "to": "d", "label": "motion study"],
                ["from": "b", "to": "e", "label": "review"],
            ],
        ]
        let arguments: [String: Any] = [
            "spec": spec, "frame_id": fixture.frame.rawValue.uuidString,
        ]
        let line = ChatFrameLine.make(
            text: "\(reference) draw the message flow between the agents",
            frameID: fixture.frame.rawValue)
        var asking: Task<CanvasBridgeResponse, any Error>?
        switch state {
        case "composer":
            model.ask(aboutFrame: fixture.frame)
        case "approval", "denied":
            board.setAgentControlMode(.ask)
            let task = Task { try await fixture.agent.call("diagram_build", arguments) }
            asking = task
            let approval = try #require(await fixture.agent.pendingApproval())
            if state == "denied" {
                CanvasAgentCenter.shared.decide(approval.id, .deny)
                _ = try await task.value
            }
        case "blocked":
            board.setAgentControlMode(.off)
            _ = try await fixture.agent.call("diagram_build", arguments)
        default:
            #expect(try await fixture.agent.call("diagram_build", arguments).error == nil)
            if state == "undone" {
                fixture.log.undo(try #require(fixture.changes.last?.id), on: board)
            }
        }
        var kinds: [ChatEvent.Kind] = [
            .userMessage(text: state == "composer" ? "Hello" : line, attachments: [])
        ]
        kinds += fixture.changes.map { .boardChange($0) }
        let conversation = ChatFixtureConversation(
            events: ChatFixtures.events(kinds), capabilities: .verified(for: .claudeCode))
        let view = NSHostingView(
            rootView: EnsembleChatScreen(
                board: board, session: fixture.agent.session, panel: ChatPanelSelection(),
                services: .fixture(
                    directory: ChatFixtureDirectory([agent]),
                    conversations: ChatFixtureConversations([agent.id: conversation])),
                keptModel: model
            )
            .environment(\.rafuTheme, theme))
        // The window keeps its size, as the workspace window does.
        view.sizingOptions = []
        view.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        view.frame = CGRect(x: 0, y: 0, width: 790, height: 590)
        let window = hiddenWindow(view)
        defer { window.close() }
        try await until("the conversation") { model.conversations[agent.id] != nil }
        for _ in 0..<40 { await Task.yield() }
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        for approval in CanvasAgentCenter.shared.approvals(for: board.id) {
            CanvasAgentCenter.shared.decide(approval.id, .deny)
        }
        _ = try await asking?.value
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
}
