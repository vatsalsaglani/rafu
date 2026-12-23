import SwiftUI

/// The approval request of one agent. A stub until the approvals land. It takes
/// no space when there is no request.
struct ChatApprovalBlock: View {
    let controllerID: UUID
    let board: CanvasBoardState
    let session: WorkspaceSession
    let panel: ChatPanelSelection

    var body: some View {
        EmptyView()
    }
}
