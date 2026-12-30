import SwiftUI

/// The files of one reply in the side panel.
struct ChatSharedViewer: View {
    let selection: ChatPanelSelection
    let session: WorkspaceSession

    var body: some View {
        ChatPanelNotice(
            symbol: "photo", title: selection.shared?.file?.name ?? "No shared files")
    }
}
