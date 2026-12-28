import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("The add keys of an Ensemble")
@MainActor
struct ChatPanelAddingTests {
    private let fixture: CanvasAgentProfileBoard
    private var board: CanvasBoardState { fixture.board }
    private var panel: ChatPanelSelection {
        EnsembleChatViewStates.shared.state(for: board).panel
    }

    init() async throws { fixture = try await CanvasAgentProfileBoard() }

    private func add(
        _ choice: ChatPanelAddChoice, _ view: CanvasViewMode,
        chooser: ChatPanelAdding.Chooser = { _, _, _, _ in Issue.record("No file is asked for") }
    ) {
        ChatPanelAdding.perform(
            choice, on: board, session: fixture.session, view: view, chooser: chooser)
    }

    @Test("In Chat a closed panel opens with the new card")
    func chat() throws {
        for choice in [ChatPanelAddChoice.card(.note), .card(.webApp), .frame, .diagram] {
            panel.item = nil
            let known = Set(board.cards.map(\.id))
            add(choice, .chat)
            let new = try #require(board.cards.first { !known.contains($0.id) })
            #expect(board.cards.count == known.count + 1)
            #expect(panel.item == (choice == .frame ? .frame(new.id) : .card(new.id)))
        }
    }

    @Test("A chosen file opens in the panel. Cancel changes nothing", arguments: [false, true])
    func file(isImage: Bool) throws {
        let choice = ChatPanelAddChoice.card(isImage ? .image : .file)
        let count = board.cards.count
        add(choice, .chat) { _, _, imageOnly, _ in #expect(imageOnly == isImage) }
        #expect(board.cards.count == count)
        #expect(panel.item == nil)
        add(choice, .chat) { _, _, _, place in
            #expect(throws: Never.self) { try place("a.md", .file(path: "a.md")) }
        }
        let new = try #require(board.cards.first { $0.title == "a.md" })
        #expect(panel.item == .card(new.id))
    }

    @Test("In Board view the card goes on the board and the panel stays closed")
    func boardView() throws {
        for (index, choice) in [ChatPanelAddChoice.card(.note), .frame, .diagram].enumerated() {
            add(choice, .board)
            #expect(board.cards.count == index + 2)
        }
        #expect(panel.item == nil)
        #expect(board.selection.count == 1)
    }

    @Test("A full board adds nothing, asks for no file and says why")
    func full() throws {
        try board.edit { value in
            while value.cards.count < CanvasLimits.cards {
                value.cards.append(CanvasCard(title: "N", content: .note(snapshot: "")))
            }
        }
        for choice in ChatPanelAddChoice.all {
            board.dismissNotice()
            add(choice, .chat)
            #expect(
                board.notice?.message == CanvasFrameEditError.boardFull.localizedDescription)
        }
        ChatPanelAdding.openList(on: board, view: .board)
        #expect(board.cards.count == CanvasLimits.cards)
        #expect(panel.item == nil && !panel.isAdding && !board.isAddListPresented)
    }

    @Test("The list key opens the list of the view that is in front")
    func list() {
        ChatPanelAdding.openList(on: board, view: .board)
        #expect(board.isAddListPresented && panel.item == nil)
        ChatPanelAdding.openList(on: board, view: .chat)
        #expect(panel.isAdding && panel.item != nil)
    }

    @Test("A mention of an agent opens its chat, and one of a card opens the side panel")
    func mention() throws {
        let state = EnsembleChatViewStates.shared.state(for: board)
        let note = try board.add(title: "Plan", content: .note(snapshot: ""))
        let agent = try board.add(title: "Codex", content: .terminal(groupID: TerminalGroupID()))
        board.refreshResources { document in
            for index in document.cards.indices where document.cards[index].id == agent {
                document.cards[index].startedBy = .user(.codex)
            }
        }
        func show(_ id: CanvasCardID) throws {
            state.show(
                try #require(board.cards.first { $0.id == id }), on: board,
                session: fixture.session)
        }
        try show(note)
        #expect(state.panel.item == .card(note))
        state.panel.isFullSize = true
        try show(agent)
        #expect(state.screen.openCardID == agent)
        #expect(state.panel.item == .card(note) && !state.panel.isFullSize)
    }
}
