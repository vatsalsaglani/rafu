import SwiftUI

/// The words of Resume All Agents.
nonisolated enum CanvasResumeAllText {
    static let title = "Resume All Agents"

    static func tooltip(_ count: Int) -> String { "\(title) (\(count))" }
}

/// Resume All Agents in the bar of an Ensemble, only while an agent is stopped.
/// A view of its own, so that a start does not draw the bar again.
struct CanvasResumeAllButton: View {
    let board: CanvasBoardState
    let session: WorkspaceSession

    var body: some View {
        let count = CanvasResumeAllAgents.shared.targets(on: board, session: session).count
        if count > 0 {
            RafuIconButton(
                CanvasResumeAllText.title, icon: "play.circle",
                tooltip: CanvasResumeAllText.tooltip(count), size: 24, iconSize: 13
            ) {
                CanvasResumeAllAgents.shared.startAll(on: board, session: session)
            }
        }
    }
}

/// The same command in the Ensemble menu.
struct CanvasResumeAllMenuItem: View {
    let board: CanvasBoardState?
    let session: WorkspaceSession?

    var body: some View {
        Button(CanvasResumeAllText.title) {
            guard let board, let session else { return }
            CanvasResumeAllAgents.shared.startAll(on: board, session: session)
        }
        .disabled(isEmpty)
    }

    private var isEmpty: Bool {
        guard let board, let session else { return true }
        return CanvasResumeAllAgents.shared.targets(on: board, session: session).isEmpty
    }
}
