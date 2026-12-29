import Foundation
import RafuCore

/// Sets `EnsembleChatServices.conversations`. It opens no file: the first
/// conversation does.
@MainActor
enum ChatLiveFeedInstall {
    /// The one connection to the index. `CanvasAgentResumes` uses it too.
    static let store = ChatSQLiteIndexStore(
        databaseURL: RafuAppIdentity.current.applicationSupportRoot()
            .appending(path: "EnsembleChat/index.sqlite", directoryHint: .notDirectory))

    static func install() {
        let locations = AgentHistoryLocations.resolve()
        EnsembleChatServices.shared.conversations = ChatLiveConversations(
            parts: ChatFeedParts(
                finder: ChatSessionFinder(locations: locations),
                store: store,
                grokFacts: { GrokSessionFacts.updates(sessionID: $0, locations: locations) },
                lastGrokFacts: {
                    await GrokSessionFacts.current(sessionID: $0, locations: locations)
                },
                title: { await ChatSessionTitle.current(of: $0, locations: locations) },
                reportWork: {
                    AgentActivityStore.shared.setChatWork($0, controllerID: $1)
                },
                reportTitle: { ChatConversationTitles.shared.set($0, card: $1) },
                closeViews: ChatRichViews.closeLive))

        // Without this read the hooks of Claude Code stay "not checked", and the
        // chat cannot tell the user that they are not connected.
        let status = AgentIntegrationStatusStore.shared
        guard status.pieceState(.activity, for: .claudeCode) == .checking else { return }
        Task { _ = await status.refresh(.claudeCode, includeTools: false) }
    }
}
