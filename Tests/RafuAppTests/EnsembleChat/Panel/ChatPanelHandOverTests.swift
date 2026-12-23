import AppKit
import Foundation
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// One board has one presenter. The chat panel and the board pass it, and the
/// terminal lease with it, and the shell never stops.
@Suite("Ensemble Chat panel hand-over")
@MainActor
struct ChatPanelHandOverTests {
    private func block(
        _ fixture: CanvasTerminalStartFixture, _ groupID: TerminalGroupID, seenFrom view: UUID
    ) -> CanvasTerminalCardBlock {
        let session = fixture.session
        let resources = session.canvasResources[fixture.board.id]
        return CanvasTerminalCardBlock.decide(
            isRunning: true,
            holder: session.canvasTerminalLeaseHolder(
                groupID, board: fixture.board.id, presentationID: view),
            boardCanPresent: resources?.permitsLiveContent == true
                && resources?.canPresent(owner: view) == true)
    }

    @Test("The panel takes a free board, and asks when another view presents it")
    func decision() {
        #expect(ChatPanelHandOver.decide(.free) == .take)
        #expect(ChatPanelHandOver.decide(.mine) == .show)
        #expect(ChatPanelHandOver.decide(.other(.board)) == .notice(.board))
        #expect(ChatPanelHandOver.decide(.other(.chatPanel)) == .notice(.chatPanel))
    }

    @Test("Board to panel to board: each side goes live with no click, the other reads held")
    func leaseMovesBothWays() async throws {
        let fixture = try await CanvasTerminalStartFixture(presented: false)
        let session = fixture.session
        let resources = try #require(session.canvasResources[fixture.board.id])
        let boardView = UUID()
        let panel = UUID()
        resources.present(owner: boardView)
        session.addCanvasTerminal(fixture.board.id)
        let card = try #require(fixture.board.cards.first)
        let groupID = try fixture.groupID(of: card)
        let controller = try session.terminal.terminalController(for: fixture.pane(of: card).id)
        #expect(controller != nil)
        #expect(block(fixture, groupID, seenFrom: boardView) == .live)
        #expect(resources.standing(of: panel) == .other(.board))

        resources.present(owner: panel, as: .chatPanel)
        #expect(block(fixture, groupID, seenFrom: panel) == .live)
        #expect(block(fixture, groupID, seenFrom: boardView) == .heldElsewhere(.chatPanel))

        resources.present(owner: boardView)
        #expect(block(fixture, groupID, seenFrom: boardView) == .live)
        #expect(resources.standing(of: panel) == .other(.board))
        // The panel's late hide must not take the board's lease.
        resources.hide(owner: panel)
        for _ in 0..<5 { await Task.yield() }
        #expect(resources.canPresent(owner: boardView))
        #expect(session.canvasTerminalOwners[groupID] == fixture.board.id)
        #expect(
            try session.terminal.terminalController(for: fixture.pane(of: card).id) === controller)
        session.teardownTerminalGroups()
    }

    @Test("Closing the panel releases the lease and the shell keeps running")
    func closeReleases() async throws {
        let fixture = try await CanvasTerminalStartFixture(presented: false)
        let session = fixture.session
        let resources = try #require(session.canvasResources[fixture.board.id])
        session.addCanvasTerminal(fixture.board.id)
        let card = try #require(fixture.board.cards.first)
        let groupID = try fixture.groupID(of: card)
        let panel = UUID()
        resources.present(owner: panel, as: .chatPanel)
        #expect(block(fixture, groupID, seenFrom: panel) == .claim)
        #expect(session.claimCanvasTerminalLease(groupID, for: fixture.board.id))
        #expect(block(fixture, groupID, seenFrom: panel) == .live)

        resources.hide(owner: panel)
        for _ in 0..<20 where resources.isPresented { await Task.yield() }
        #expect(resources.standing(of: panel) == .free)
        #expect(session.canvasTerminalOwners[groupID] == nil)
        #expect(try fixture.pane(of: card).status == .live)
        session.teardownTerminalGroups()
    }

    @Test("While the panel presents, a new terminal starts in the background and asks no card")
    func startsDoNotWaitForACard() async throws {
        let fixture = try await CanvasTerminalStartFixture(presented: false)
        let session = fixture.session
        let board = fixture.board
        session.canvasResources[board.id]?.present(owner: UUID(), as: .chatPanel)
        session.addCanvasTerminal(board.id)
        let added = try #require(board.cards.first)
        #expect(try fixture.pane(of: added).status == .live)
        #expect(!board.contentIsActive)

        let id = try #require(session.addCanvasStoppedTerminal(board.id))
        let card = try #require(board.cards.first { $0.id == id })
        let report = try await CanvasTerminalStarter.start(
            card: card, groupID: fixture.groupID(of: card), line: nil, board: board,
            session: session, onGiveUp: {})
        #expect(report.running)
        #expect(!report.viewMoved)
        #expect(board.terminalStartRequest == nil)
        session.teardownTerminalGroups()
    }

    @Test("A mounted panel takes the board, survives an item change, and lets go when it closes")
    func mountedPanel() async throws {
        let fixture = try await CanvasTerminalStartFixture(presented: false)
        let session = fixture.session
        let board = fixture.board
        session.addCanvasNote(board.id)
        let note = try #require(board.cards.first)
        let resources = try #require(session.canvasResources[board.id])
        let selection = ChatPanelSelection(item: .card(note.id))
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(
            rootView: HStack(spacing: 0) {
                Color.clear
                EnsembleChatPanel(board: board, session: session, selection: selection)
            })
        window.contentView = host
        defer { window.contentView = nil }

        func settle(_ done: () -> Bool) async {
            for _ in 0..<1_000 where !done() {
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
        await settle { resources.presenter == .chatPanel && resources.isPresented }
        #expect(resources.isPresented)
        #expect(resources.presenter == .chatPanel)

        selection.item = .links
        host.layoutSubtreeIfNeeded()
        for _ in 0..<5 { await Task.yield() }
        #expect(resources.isPresented)

        // A board view that appears wins; when it goes, the panel takes over again.
        let boardView = UUID()
        resources.present(owner: boardView)
        resources.hide(owner: boardView)
        await settle { resources.presenter == .chatPanel && resources.isPresented }
        #expect(resources.presenter == .chatPanel)

        selection.item = nil
        await settle { !resources.isPresented }
        #expect(!resources.isPresented)
    }
}
