import AppKit
import RafuCore

/// What the buttons of the What's New window do in a workspace. Each one does
/// what the user would do by hand: with no folder it asks for one, and with no
/// Ensemble it opens the last one or makes the first one.
@MainActor
struct WhatsNewActions {
    enum Outcome: Equatable {
        case done
        /// What the user must do first.
        case message(String)
    }

    static let folderFirst = "One thing first: pick a folder to work in. Then press this again."
    static let noEnsemble = "Rafu could not open an Ensemble here."

    /// The front workspace window, one with a folder before one without.
    var frontSession: () -> WorkspaceSession? = { Self.sessionInFront() }
    var showWindow: (WorkspaceSession) -> Void = {
        _ = WorkspaceWindowRegistry.shared.focus(session: $0)
    }
    var openWorkspaceWindow: () -> Void = {
        _ = WorkspaceWindowRegistry.shared.openWorkspaceWindow()
    }
    var chooseFolder: (WorkspaceSession) -> Void = { $0.requestOpenFolder() }
    var modes = CanvasViewModeStore.ensemble
    var fields = CanvasMessageFieldStates.shared
    var settings = AppearanceSettings.shared

    func openChat() async -> Outcome {
        await onBoard { board, _ in EnsembleViewSwitching.set(.chat, for: board, in: modes) }
    }

    /// Shows the field when it is hidden, and puts the caret in it.
    func focusMessageField() async -> Outcome {
        await onBoard { board, _ in
            EnsembleViewSwitching.set(.board, for: board, in: modes)
            if settings.effective.boardMessageField {
                fields.state(for: board).requestKeys()
            } else {
                CanvasMessageFieldState.toggle(on: board, settings: settings, states: fields)
            }
        }
    }

    func newNote() async -> Outcome {
        await onBoard { board, session in
            EnsembleViewSwitching.set(.board, for: board, in: modes)
            session.addCanvasNote(board.id)
        }
    }

    private func onBoard(
        _ action: (CanvasBoardState, WorkspaceSession) -> Void
    ) async -> Outcome {
        guard let session = frontSession() else {
            openWorkspaceWindow()
            return .message(Self.folderFirst)
        }
        guard session.rootURL != nil else {
            showWindow(session)
            chooseFolder(session)
            return .message(Self.folderFirst)
        }
        guard let board = await board(in: session) else {
            return .message(session.canvas.libraryNotice ?? Self.noEnsemble)
        }
        showWindow(session)
        action(board, session)
        return .done
    }

    /// The Ensemble that shows, else an open one, else the saved one that
    /// changed last, else a new one.
    private func board(in session: WorkspaceSession) async -> CanvasBoardState? {
        if let board = session.selectedCanvas { return board }
        let tabs = session.editorLayout.groupIDs
            .flatMap { session.editorLayout.group(id: $0)?.tabs ?? [] }
        for tab in tabs {
            if case .canvas(let id) = tab.resource, let board = session.canvas.boards[id] {
                session.presentCanvasBoard(board)
                return board
            }
        }
        await session.prepareCanvasLibrary()
        if let last = session.canvas.library.max(by: {
            ($0.modified ?? .distantPast) < ($1.modified ?? .distantPast)
        }) {
            await session.openCanvas(last.id)
        } else {
            _ = await session.createCanvas(named: "Ensemble")
        }
        return session.selectedCanvas
    }

    /// The registry puts the key window first, and here that is this window. So
    /// the order on the screen decides.
    private static func sessionInFront() -> WorkspaceSession? {
        let order = NSApp.orderedWindows
        let sessions = WorkspaceWindowRegistry.shared.entries.values
            .compactMap { entry -> (place: Int, session: WorkspaceSession)? in
                guard let window = entry.window, let session = entry.session else { return nil }
                // A window in the Dock is not in the list.
                return (order.firstIndex(of: window) ?? order.count, session)
            }
            .sorted { $0.place < $1.place }
            .map(\.session)
        return sessions.first { $0.rootURL != nil } ?? sessions.first
    }
}
