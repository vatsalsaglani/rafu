import Foundation
import RafuCore

/// Sets `EnsembleChatServices.conversations`. It opens no file: the first
/// conversation does.
@MainActor
enum ChatLiveFeedInstall {
    static func install() {
        let database = RafuAppIdentity.current.applicationSupportRoot()
            .appending(path: "EnsembleChat/index.sqlite", directoryHint: .notDirectory)
        EnsembleChatServices.shared.conversations = ChatLiveConversations(
            parts: ChatFeedParts(
                finder: ChatSessionFinder(locations: .resolve()),
                store: ChatSQLiteIndexStore(databaseURL: database)))

        // Without this read the hooks of Claude Code stay "not checked", and the
        // chat cannot tell the user that they are not connected.
        let status = AgentIntegrationStatusStore.shared
        guard status.pieceState(.activity, for: .claudeCode) == .checking else { return }
        Task { _ = await status.refresh(.claudeCode, includeTools: false) }
    }
}
