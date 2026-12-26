import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Board and Chat switch")
@MainActor
struct EnsembleTabHostTests {
    private func withStore(_ body: (CanvasViewModeStore) async throws -> Void) async throws {
        let suite = TestDefaultsSuite.name("ensemble-tab-host")
        defer { TestDefaultsSuite.remove(suite) }
        try await body(CanvasViewModeStore(defaults: try #require(UserDefaults(suiteName: suite))))
    }

    private func makeBoard(_ title: String = "Orb redesign") -> CanvasBoardState {
        CanvasBoardState(document: CanvasDocument(title: title))
    }

    @Test("An Ensemble with no choice opens in the view used last")
    func defaultRule() async throws {
        try await withStore { store in
            let first = CanvasID()
            #expect(EnsembleViewSwitching.mode(for: first, in: store) == .board)
            store.set(.chat, for: CanvasID())
            #expect(EnsembleViewSwitching.mode(for: first, in: store) == .chat)
            store.set(.board, for: first)
            store.set(.chat, for: CanvasID())
            #expect(EnsembleViewSwitching.mode(for: first, in: store) == .board)
        }
    }

    @Test("A shown Ensemble keeps its view when another one changes")
    func keptAfterFirstShow() async throws {
        try await withStore { store in
            let shown = CanvasID()
            EnsembleViewSwitching.keep(shown, in: store)
            store.set(.chat, for: CanvasID())
            #expect(EnsembleViewSwitching.mode(for: shown, in: store) == .board)
        }
    }

    @Test("The toggle writes the store and takes the keyboard from the card")
    func toggle() async throws {
        try await withStore { store in
            let board = makeBoard()
            try board.add(title: "Note", content: .note(snapshot: ""))
            board.focus(try #require(board.cards.first).id)
            EnsembleViewSwitching.toggle(board, in: store)
            #expect(store.savedMode(for: board.id) == .chat)
            #expect(!board.contentIsActive)
            EnsembleViewSwitching.toggle(board, in: store)
            #expect(store.savedMode(for: board.id) == .board)
        }
    }

    @Test("The menu title names the view it goes to")
    func menuTitle() {
        #expect(EnsembleViewSwitching.menuTitle(for: .board) == "Show Chat")
        #expect(EnsembleViewSwitching.menuTitle(for: .chat) == "Show Board")
    }

    @Test("Show on the Board changes the view and selects the card")
    func showOnBoard() async throws {
        try await withStore { store in
            let board = makeBoard()
            try board.add(title: "Note", content: .note(snapshot: ""))
            let card = try #require(board.cards.first).id
            store.set(.chat, for: board.id)
            let state = EnsembleChatViewState()
            EnsembleViewSwitching.showOnBoard(card, of: board, in: store, state: state)
            #expect(store.savedMode(for: board.id) == .board)
            #expect(board.selection == [card])
            #expect(state.pendingReveal == card)
        }
    }

    @Test("A question about a frame shows the composer and asks for the keyboard")
    func askAboutFrame() {
        let state = EnsembleChatViewState()
        #expect(state.screen.frameReference == nil)
        let frame = CanvasCardID()
        state.panel.item = .frame(frame)
        state.panel.isFullSize = true
        state.screen.draft = "Not sent yet"
        state.ask(aboutFrame: frame)
        #expect(state.screen.frameReference == frame)
        #expect(state.screen.focusRequest == 1)
        #expect(!state.panel.isFullSize)
        #expect(state.panel.item == .frame(frame))
        #expect(state.screen.draft == "Not sent yet")
        // The same frame again must also move the keyboard.
        state.ask(aboutFrame: frame)
        #expect(state.screen.focusRequest == 2)
    }

    @Test("Each open board has one chat state, and it keeps the unsent text")
    func viewStates() {
        let states = EnsembleChatViewStates()
        let board = makeBoard()
        let other = makeBoard("Other")
        states.state(for: board).screen.draft = "Not sent yet"
        #expect(states.state(for: other).screen.draft.isEmpty)
        #expect(states.state(for: board).screen.draft == "Not sent yet")
    }

    @Test("A panel at full size takes the place of the conversation")
    func conversationRoom() {
        #expect(EnsembleChatLayoutRules.showsConversation(item: nil, isFullSize: true))
        #expect(EnsembleChatLayoutRules.showsConversation(item: .links, isFullSize: false))
        #expect(!EnsembleChatLayoutRules.showsConversation(item: .links, isFullSize: true))
    }

    @Test("The panel button opens the newest card or the links, and closes")
    func panelButton() throws {
        let board = makeBoard()
        #expect(EnsembleChatLayoutRules.toggledPanelItem(nil, cards: board.cards) == .links)
        try board.add(title: "Note", content: .note(snapshot: ""))
        let card = try #require(board.cards.first).id
        #expect(EnsembleChatLayoutRules.toggledPanelItem(nil, cards: board.cards) == .card(card))
        #expect(EnsembleChatLayoutRules.toggledPanelItem(.links, cards: board.cards) == nil)
    }

    @Test("A terminal in the panel follows the open agent")
    func terminalFollows() {
        let old = CanvasCardID()
        let new = CanvasCardID()
        #expect(ChatPanelFollow.item(.terminal(old), from: old, to: new) == .terminal(new))
        #expect(ChatPanelFollow.item(.links, from: old, to: new) == .links)
        #expect(ChatPanelFollow.item(nil, from: old, to: new) == nil)
        // The first agent to arrive does not replace a chosen terminal.
        #expect(ChatPanelFollow.item(.terminal(old), from: nil, to: new) == .terminal(old))
        #expect(ChatPanelFollow.item(.terminal(old), from: old, to: nil) == .terminal(old))
    }

    @Test("A switch hands the board's live content from one view to the other")
    func handOver() async throws {
        try await withStore { store in
            let session = WorkspaceSession()
            let board = makeBoard()
            session.installCanvasResources(for: board)
            let resources = try #require(session.canvasResources[board.id])
            var installs = 0
            let services = EnsembleChatServices(installs: [{ installs += 1 }])
            let view = NSHostingView(
                rootView: EnsembleTabHost(
                    board: board, session: session, store: store, services: services))
            view.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
            let window = NSWindow(
                contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.animationBehavior = .none
            window.contentView = view
            view.layoutSubtreeIfNeeded()

            try await until("the board view presents") {
                resources.isPresented && resources.presenter == .board
            }
            #expect(installs == 0)

            // With the panel closed, nothing presents the board in Chat.
            EnsembleViewSwitching.set(.chat, for: board, in: store)
            try await until("the board view lets go") { !resources.isPresented }
            try await until("the chat installs its services") { installs == 1 }

            let panel = EnsembleChatViewStates.shared.state(for: board).panel
            panel.item = .links
            try await until("the panel presents") {
                resources.isPresented && resources.presenter == .chatPanel
            }

            EnsembleViewSwitching.set(.board, for: board, in: store)
            try await until("the board view presents again") {
                resources.isPresented && resources.presenter == .board
            }
            #expect(panel.item == .links)
            #expect(view.frame.size == CGSize(width: 900, height: 700))
        }
    }
}
