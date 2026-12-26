import Foundation

extension WorkspaceSession {
    /// The agents and cards of the board that the note `card` can link to.
    func canvasNoteTargets(board: CanvasBoardState, excluding card: CanvasCardID)
        -> [CanvasNoteMentionTarget]
    {
        board.cards.compactMap { item in
            guard item.id != card else { return nil }
            let program = canvasNoteProgram(of: item)
            let name =
                canvasSearchTerminalInfo(for: item)?.shownTitle
                ?? (program != nil && TerminalNaming.isAutomaticGroupName(item.title)
                    ? program?.displayName : nil)
                ?? CanvasCardPresentation.displayTitle(title: item.title, content: item.content)
            guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            return CanvasNoteMentionTarget(
                id: item.id.rawValue, title: name, isAgent: program != nil,
                hint: program != nil ? "agent" : item.content.kindName.lowercased(),
                icon: program.map(CanvasNoteMenuItem.Icon.agent) ?? .drawn(.of(item.content)))
        }
    }

    /// The marks for links to agents in a note.
    func canvasNoteNodeIcons(board: CanvasBoardState) -> [UUID: ConductorCLIID] {
        board.cards.reduce(into: [:]) { icons, card in
            if let program = canvasNoteProgram(of: card) { icons[card.id.rawValue] = program }
        }
    }

    private func canvasNoteProgram(of card: CanvasCard) -> ConductorCLIID? {
        guard case .terminal = card.content else { return nil }
        let name = canvasSearchTerminalInfo(for: card)?.providerName
        return ConductorCLIID.allCases.first { $0.displayName == name } ?? card.startedBy?.cli
    }
}

extension CanvasNoteIcon {
    fileprivate static func of(_ content: CanvasCardContent) -> CanvasNoteIcon {
        switch content {
        case .terminal: .terminal
        case .web: .web
        case .frame: .frame
        case .mermaid: .diagram
        case .text: .text
        default: .card
        }
    }
}
