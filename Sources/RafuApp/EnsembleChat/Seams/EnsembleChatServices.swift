import Observation

/// The parts that Ensemble Chat views use. Each part is nil until its install
/// sets it, so a view must also work without it.
@Observable
@MainActor
final class EnsembleChatServices {
    static let shared = EnsembleChatServices()

    var directory: (any ChatAgentDirectory)?
    var conversations: (any ChatConversationProviding)?
    var sender: (any ChatMessageSending)?
    var peerLog: (any ChatPeerLogProviding)?
    /// The voice at the message fields. Nil: a field shows no orb.
    var voice: VoiceSession?

    @ObservationIgnored private var hasInstalled = false
    @ObservationIgnored private let installs: [@MainActor () -> Void]

    /// Tests give their own `installs`, because the real ones set `shared`.
    init(
        installs: [@MainActor () -> Void] = [
            ChatLiveFeedInstall.install, ChatMessagingInstall.install,
            { EnsembleChatServices.shared.voice = .shared },
        ]
    ) {
        self.installs = installs
    }

    /// Sets the parts, one time for the life of the app. Call it when a Chat
    /// view first shows and not before: a user who never opens Chat pays nothing.
    ///
    /// The live feed installs before the messaging part, so an install must not
    /// read another part. Read it when it is needed.
    func installOnce() {
        guard !hasInstalled else { return }
        hasInstalled = true
        for install in installs { install() }
    }
}
