import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// "Open terminal" on the approval peek and on an Up next row calls
/// `NotchCompanionModel.focusAgent` with a row from `allAgentRows`, which
/// carries no board or node. It must still take the person to the agent's
/// Ensemble node, or to its terminal tab, in its own window.
@Suite("Open terminal from the peek and Up next")
@MainActor
struct NotchFocusAgentTests {
    private func row(for sessionID: UUID, windowID: UUID) -> NotchAgentRow {
        NotchAgentRow(
            id: sessionID, title: "grok", cli: .grokBuild, phase: .needsYou, windowID: windowID)
    }

    @Test("A row with no board shows the agent's Ensemble node and focuses its terminal")
    func rowWithoutBoardFocusesNode() async throws {
        let fixture = try await CanvasTerminalStartFixture()
        let session = fixture.session
        let board = fixture.board
        session.addCanvasTerminal(board.id)
        let card = try #require(board.cards.first)
        let sessionID = try #require(try fixture.pane(of: card).sessionID)
        // The person is on another Ensemble, away from the node.
        board.backToBoard()
        let other = try #require(await session.canvas.create(title: "Other"))
        session.presentCanvasBoard(other)
        #expect(session.selectedCanvasID == other.id)

        let model = NotchCompanionModel()
        var revealed: [UUID] = []
        model.revealSession = { revealed.append($0) }
        model.register(session)
        let windowID = try #require(model.editorRows.first?.id)

        model.focusAgent(row(for: sessionID, windowID: windowID))

        #expect(session.selectedCanvasID == board.id)
        #expect(board.focusedCardID == card.id)
        #expect(board.selection == [card.id])
        #expect(board.contentIsActive)
        // No route through the attention center, which may not know the window.
        #expect(revealed.isEmpty)
        #expect(model.hoverState == .resting)
        session.teardownTerminalGroups()
    }

    @Test("A terminal on no Ensemble is shown as its editor tab, in its own window")
    func terminalOutsideEnsembleShowsTab() async throws {
        let fixture = try await CanvasTerminalStartFixture()
        let session = fixture.session
        let shell = TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true)
        let profile = TerminalPaneLaunchProfile(shell: .preferredShell, startingFolder: .root)
        let group = try session.terminal.createLiveGroup(
            instantiation: .ordinaryShell(
                startingDirectory: fixture.scratch.url.path, shell: shell, profile: profile))
        let sessionID = try #require(group.panes.first?.sessionID)
        #expect(!fixture.hasEditorTab(group.id))

        let model = NotchCompanionModel()
        var revealed: [UUID] = []
        model.revealSession = { revealed.append($0) }
        model.register(session)
        let windowID = try #require(model.editorRows.first?.id)

        model.focusAgent(row(for: sessionID, windowID: windowID))

        #expect(fixture.hasEditorTab(group.id))
        #expect(session.selectedTerminalGroupID == group.id)
        #expect(revealed.isEmpty)
        session.teardownTerminalGroups()
    }

    @Test("A row whose terminal is not in its window does nothing")
    func unknownTerminalIsIgnored() async throws {
        let fixture = try await CanvasTerminalStartFixture()
        let model = NotchCompanionModel()
        var revealed: [UUID] = []
        model.revealSession = { revealed.append($0) }
        model.register(fixture.session)
        let windowID = try #require(model.editorRows.first?.id)
        let selectedBefore = fixture.session.selectedCanvasID

        model.focusAgent(row(for: UUID(), windowID: windowID))

        #expect(fixture.session.selectedCanvasID == selectedBefore)
        #expect(revealed.isEmpty)
    }

    @Test("A window whose only terminal is an Ensemble node is known to the attention center")
    func ensembleOnlyWindowRegistersWithAttentionCenter() async throws {
        let fixture = try await CanvasTerminalStartFixture()
        let session = fixture.session
        let board = fixture.board
        session.addCanvasTerminal(board.id)
        let card = try #require(board.cards.first)
        let sessionID = try #require(try fixture.pane(of: card).sessionID)
        board.backToBoard()
        #expect(board.focusedCardID == nil)

        // The feed's "Open" and notification replies route through the
        // center; before the fix it never registered this window.
        TerminalAttentionCenter.shared.revealTerminalSession(sessionID)

        #expect(board.focusedCardID == card.id)
        session.teardownTerminalGroups()
    }
}
