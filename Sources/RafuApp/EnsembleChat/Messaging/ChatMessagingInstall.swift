/// Sets the `directory`, `sender` and `peerLog` of `EnsembleChatServices`.
@MainActor
enum ChatMessagingInstall {
    static func install() { install(into: .shared) }

    static func install(into services: EnsembleChatServices) {
        services.directory = ChatBoardAgentDirectory()
        services.sender = ChatMessageSender()
        services.peerLog = CanvasLiveBridge.shared.peerLog
    }
}
