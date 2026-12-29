import RafuCore

/// The voice session and the message fields. There is one session for the app
/// and a field for each Ensemble; the field that the user clicked last has it.
extension VoiceSession: VoiceComposeHost {
    /// The click on the orb of a field. In the field that has the voice it does
    /// what the floating orb does. A click in another field moves an open session
    /// there and opens no second one.
    func talk(on board: CanvasBoardState, in workspace: WorkspaceSession) {
        if case .error = blobState {
            dismissError()
            return
        }
        guard blobState.isOpen else {
            toggleLatched()
            bind(board, in: workspace)
            return
        }
        guard isFor(board) else { return bind(board, in: workspace) }
        if blobState == .speaking { stopSpeaking() } else { toggleLatched() }
    }

    /// The words, the questions and the messages show only in this field.
    func isFor(_ board: CanvasBoardState) -> Bool {
        if let composeBoard { return composeBoard === board }
        return activeBoardID == board.id
    }

    func composeTarget() -> VoiceTarget? {
        guard let board = composeBoard else { return voiceTarget() }
        guard let workspace = composeWorkspace, workspace.canvas.boards[board.id] === board else {
            unbind()
            return voiceTarget()
        }
        return VoiceTarget(session: workspace, board: board)
    }
}
