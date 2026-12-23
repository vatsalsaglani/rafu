#if DEBUG
    import RafuCore
    import SwiftUI

    /// The chat screen with invented data, for Xcode's canvas.
    struct EnsembleChatScreenPreview: PreviewProvider {
        static var previews: some View {
            screen(.fixture()).rafuTheme(RafuThemeCatalog.indigo).previewDisplayName("Indigo")
            screen(.fixture()).rafuTheme(RafuThemeCatalog.khadi).previewDisplayName("Khadi")
            screen(.fixture(directory: ChatFixtureDirectory([]))).previewDisplayName("Empty")
        }

        private static func screen(_ services: EnsembleChatServices) -> some View {
            EnsembleChatScreen(
                board: CanvasBoardState(document: CanvasDocument(title: "Orb redesign")),
                session: WorkspaceSession(), panel: ChatPanelSelection(), services: services
            )
            .frame(width: 900, height: 700)
        }
    }
#endif
