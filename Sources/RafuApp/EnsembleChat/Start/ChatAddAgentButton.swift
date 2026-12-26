import RafuCore
import SwiftUI

/// Adds an agent to the Ensemble. `+` starts the first ready program at once;
/// the small button beside it opens the start form. For the agent rail and the
/// chat bar.
struct ChatAddAgentButton: View {
    let board: CanvasBoardState
    let session: WorkspaceSession

    @State private var model = ChatStartModel()
    @State private var isFormShown = false
    @State private var quickStart: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 0) {
            Button("Add an agent", systemImage: "plus", action: startNow)
                .buttonStyle(RafuIconButtonStyle(size: 26, iconSize: 13))
                .disabled(quickStart != nil)
                .help("Add an agent")
            Button("Add an agent with options", systemImage: "chevron.down") {
                isFormShown = true
            }
            .buttonStyle(RafuIconButtonStyle(size: 18, iconSize: 8))
            .help("Add an agent with options")
            .popover(isPresented: $isFormShown, arrowEdge: .trailing) {
                ChatStartFormView(model: model, board: board, session: session) {
                    model.startAgain()
                    model.form.instruction = ""
                    isFormShown = false
                }
                .padding(RafuMetrics.space4)
                .rafuFrame(width: 540)
            }
        }
        .labelStyle(.iconOnly)
        // A start can fail after the form closed.
        .onChange(of: model.problem) { _, problem in
            if problem != nil { isFormShown = true }
        }
        .onDisappear {
            quickStart?.cancel()
            quickStart = nil
        }
    }

    /// Opens the form when nothing can start, so that the user sees the reason.
    private func startNow() {
        guard quickStart == nil else { return }
        quickStart = Task {
            let didStart = await model.startDefault(on: board, session: session)
            guard !Task.isCancelled else { return }
            quickStart = nil
            if didStart { model.startAgain() } else { isFormShown = true }
        }
    }
}
