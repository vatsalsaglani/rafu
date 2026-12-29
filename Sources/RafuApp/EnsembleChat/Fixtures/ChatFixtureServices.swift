#if DEBUG
    import Foundation
    import Observation
    import RafuCore

    /// Invented parts for the chat screen: no file, no terminal, no agent.
    @Observable
    @MainActor
    final class ChatFixtureDirectory: ChatAgentDirectory {
        var entries: [ChatAgentEntry]

        init(_ entries: [ChatAgentEntry] = ChatFixtures.agents) { self.entries = entries }

        func agents(on board: CanvasBoardState, session: WorkspaceSession) -> [ChatAgentEntry] {
            entries
        }
    }

    @Observable
    @MainActor
    final class ChatFixtureConversation: ChatConversationViewing {
        var events: [ChatEvent]
        var pending: [ChatPendingMessage]
        var problem: ChatSourceProblem?
        var droppedCount: Int
        var capabilities: ChatCapabilities?
        var unreadCount: Int
        var settings: ChatAgentSettings?
        var sessionUsage: ChatUsage?
        var activities: [ChatSubagentKey: ChatSubagentActivity] = [:]

        var runningWork: AgentBackgroundWork {
            let subagents = events.count {
                if case .subagent(let subagent) = $0.kind {
                    subagent.state == .working
                } else {
                    false
                }
            }
            return AgentBackgroundWork(subagents: subagents)
        }

        var workEvents: [ChatEvent] { ChatRunningWork.events(in: events) }

        func subagentActivity(_ key: ChatSubagentKey) -> ChatSubagentActivity? { activities[key] }
        func followSubagents(open: Set<ChatSubagentKey>?, viewer: UUID) {}

        init(
            events: [ChatEvent] = [], pending: [ChatPendingMessage] = [],
            problem: ChatSourceProblem? = nil, droppedCount: Int = 0,
            capabilities: ChatCapabilities? = nil, unreadCount: Int = 0,
            settings: ChatAgentSettings? = nil
        ) {
            self.events = events
            self.pending = pending
            self.problem = problem
            self.droppedCount = droppedCount
            self.capabilities = capabilities
            self.unreadCount = unreadCount
            self.settings = settings
        }

        func markRead() { unreadCount = 0 }
        func addPending(_ message: ChatPendingMessage) { pending.append(message) }
        func updatePending(id: ChatPendingMessage.ID, state: ChatPendingMessage.State) {
            guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
            pending[index].setState(state, at: ChatFixtures.time(99))
        }
        func removePending(id: ChatPendingMessage.ID) { pending.removeAll { $0.id == id } }
    }

    @MainActor
    final class ChatFixtureConversations: ChatConversationProviding {
        private var conversations: [CanvasCardID: ChatFixtureConversation]

        init(
            _ conversations: [CanvasCardID: ChatFixtureConversation] = ChatFixtures.conversations()
        ) {
            self.conversations = conversations
        }

        func conversation(board: CanvasID, card: CanvasCardID) -> any ChatConversationViewing {
            fixture(card)
        }

        func loadHistory(board: CanvasID, card: CanvasCardID) {}

        func fixture(_ card: CanvasCardID) -> ChatFixtureConversation {
            if let conversation = conversations[card] { return conversation }
            let conversation = ChatFixtureConversation()
            conversations[card] = conversation
            return conversation
        }
    }

    @MainActor
    final class ChatFixtureSender: ChatMessageSending {
        /// Set it to refuse each message.
        var refusal: String?
        /// Set it to hold each message.
        var hold: ChatPendingMessage.HoldReason?
        private(set) var sent: [(text: String, card: CanvasCardID)] = []
        private(set) var frames: [CanvasCardID?] = []

        func send(
            _ text: String, attachments: [ChatAttachmentRef], frame: CanvasCardID?,
            to card: CanvasCardID, on board: CanvasBoardState, session: WorkspaceSession
        ) -> ChatSendResult {
            if let refusal { return .refused(refusal) }
            sent.append((text, card))
            frames.append(frame)
            if let hold {
                return .held(
                    ChatPendingMessage(
                        text: text, attachments: attachments, sentAt: ChatFixtures.time(99),
                        state: .held(hold)))
            }
            return .sent(
                ChatPendingMessage(
                    text: text, attachments: attachments, sentAt: ChatFixtures.time(99)))
        }
    }

    @MainActor
    final class ChatFixturePeerLog: ChatPeerLogProviding {
        let revision: UInt64 = 1

        func entries(controllerID: UUID) -> [ChatPeerLogEntry] {
            guard controllerID == ChatFixtures.claude.controllerID else { return [] }
            return [
                ChatPeerLogEntry(
                    id: UUID(), date: ChatFixtures.time(8), peerCardID: ChatFixtures.codex.cardID,
                    message: ChatPeerMessage(
                        direction: .sent, peerName: "Codex", text: "Send me the failures.",
                        state: .delivered, form: .bridgeLog))
            ]
        }
    }

    extension EnsembleChatServices {
        /// Services with invented data, separate from `shared`.
        static func fixture(
            directory: ChatFixtureDirectory? = nil,
            conversations: ChatFixtureConversations? = nil, sender: ChatFixtureSender? = nil
        ) -> EnsembleChatServices {
            let services = EnsembleChatServices(installs: [])
            services.directory = directory ?? ChatFixtureDirectory()
            services.conversations = conversations ?? ChatFixtureConversations()
            services.sender = sender ?? ChatFixtureSender()
            services.peerLog = ChatFixturePeerLog()
            return services
        }
    }
#endif
