import RafuCore
import SwiftUI

/// "Start the first agent", for an Ensemble with no agent.
struct ChatEmptyStart: View {
    let board: CanvasBoardState
    let session: WorkspaceSession

    @Environment(\.rafuTheme) private var theme
    @State private var model = ChatStartModel()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Start the first agent")
                    .font(.system(size: 30, design: .serif))
                    .foregroundStyle(theme.palette.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(
                    "An agent runs in a visible terminal on the board. This chat and that terminal show the same conversation."
                )
                .font(.system(size: 13.5))
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, RafuMetrics.space2)
                .padding(.bottom, RafuMetrics.space4)
                if model.isStarting(on: board) {
                    ChatStartingLine(startAgain: model.startAgain)
                } else {
                    ChatStartFormView(
                        model: model, board: board, session: session, showsSuggestions: true)
                    Text(Self.controlNote(board.agentControlMode))
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, RafuMetrics.space3)
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    static func controlNote(_ mode: CanvasAgentControlMode) -> String {
        let rule =
            switch mode {
            case .off: "Agents cannot change the board or start agents."
            case .ask: "Rafu asks you before an agent changes the board or starts an agent."
            case .allow:
                "Agents change the board and start agents without a question. You can undo each change."
            }
        return "Agent control is \(mode.title). \(rule)"
    }
}

private struct ChatStartingLine: View {
    let startAgain: () -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: RafuMetrics.space2) {
            ProgressView().controlSize(.small)
            Text(
                "The agent starts in its terminal on the board. Questions about sign-in show there."
            )
            .font(.system(size: 13))
            .foregroundStyle(theme.palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            Button("Show the form again", systemImage: "arrow.uturn.backward", action: startAgain)
                .labelStyle(.iconOnly)
                .buttonStyle(RafuIconButtonStyle(size: 26, iconSize: 12))
                .help("Show the form again")
        }
    }
}
