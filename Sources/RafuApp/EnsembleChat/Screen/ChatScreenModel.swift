import Foundation
import Observation
import RafuCore

/// The state of one chat screen: the open agent, the composer, and which rows
/// are open. The text of the conversation stays with its provider.
@Observable
@MainActor
final class ChatScreenModel {
    /// The agent the user opened. Read `openAgent(in:)`, because that agent
    /// can be gone.
    private(set) var openCardID: CanvasCardID?

    var draft = "" {
        didSet {
            guard draft != oldValue else { return }
            names = ChatRouting.names(in: draft)
            partialName = ChatRouting.partialName(in: draft)
            if partialName != dismissedName { dismissedName = nil }
            clearRefusal()
            sentElsewhere = nil
            startedCardID = nil
        }
    }
    /// Always empty until attachments land.
    var attachments: [ChatAttachmentRef] = []
    /// Why the last message was not sent. The text stays in the composer.
    private(set) var refusal: String?
    /// The agent that did not get it.
    private(set) var refusedCardID: CanvasCardID?
    /// The agent that got the last message, when it is not the open one.
    private(set) var sentElsewhere: CanvasCardID?
    /// The agent that did not run, and that Rafu started for the last message.
    private(set) var startedCardID: CanvasCardID?

    /// The rows with a hidden part that the user opened.
    private(set) var openRows: Set<ChatRow.ID> = []
    /// The groups of steps that the user opened (true) or closed (false).
    private(set) var groupChoices: [ChatRow.ID: Bool] = [:]

    private(set) var conversations: [CanvasCardID: any ChatConversationViewing] = [:]

    /// The names in `draft`. Kept, so that no view reads the text for them.
    private var names: [String] = []
    private var partialName: String?
    private var dismissedName: String?
    private var chosenCardID: CanvasCardID?

    // MARK: Agents

    func openAgent(in agents: [ChatAgentEntry]) -> ChatAgentEntry? {
        agents.first { $0.id == openCardID } ?? agents.first
    }

    func open(_ card: CanvasCardID) {
        openCardID = card
        sentElsewhere = nil
        startedCardID = nil
        clearRefusal()
    }

    /// Gets the conversation of each agent. Call it when the agents or their
    /// terminals change.
    func updateConversations(
        agents: [ChatAgentEntry], board: CanvasID, provider: (any ChatConversationProviding)?
    ) {
        var updated: [CanvasCardID: any ChatConversationViewing] = [:]
        if let provider {
            for agent in agents {
                updated[agent.id] = provider.conversation(board: board, card: agent.id)
            }
        }
        conversations = updated
    }

    // MARK: Rows

    func toggleRow(_ id: ChatRow.ID) {
        openRows.formSymmetricDifference([id])
    }

    func setGroup(_ id: ChatRow.ID, isOpen: Bool) {
        groupChoices[id] = isOpen
    }

    // MARK: Composer

    var isDraftEmpty: Bool { draft.allSatisfy(\.isWhitespace) }

    func route(in agents: [ChatAgentEntry]) -> ChatRoute {
        ChatRouting.route(
            names: names, agents: agents, open: openAgent(in: agents), chosen: chosenCardID)
    }

    /// The answer to an ambiguous name. It is for this message only.
    func choose(_ card: CanvasCardID) {
        chosenCardID = card
    }

    func suggestions(in agents: [ChatAgentEntry]) -> [ChatAgentEntry] {
        guard dismissedName == nil else { return [] }
        return ChatRouting.suggestions(for: partialName, agents: agents)
    }

    func accept(_ suggestion: ChatAgentEntry) {
        draft = ChatRouting.completing(draft, with: suggestion)
        chosenCardID = suggestion.id
    }

    /// Call it also when the reason is no longer true.
    func clearRefusal() {
        refusal = nil
        refusedCardID = nil
    }

    func dismissSuggestions() {
        dismissedName = partialName
    }

    /// Does nothing when the text is empty or the name is ambiguous.
    func send(
        agents: [ChatAgentEntry], board: CanvasBoardState, session: WorkspaceSession,
        sender: (any ChatMessageSending)?
    ) {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let target = route(in: agents).target else { return }
        guard let sender else {
            refusal = "Rafu cannot send messages at this time."
            return
        }
        switch sender.send(
            text, attachments: attachments, to: target.cardID, on: board, session: session)
        {
        case .sent(let message), .held(let message):
            conversations[target.id]?.addPending(message)
            draft = ""
            attachments = []
            chosenCardID = nil
            sentElsewhere = target.id == openAgent(in: agents)?.id ? nil : target.id
            startedCardID = message.state == .held(.stopped) ? target.id : nil
        case .refused(let reason):
            refusal = reason
            refusedCardID = target.id
        }
    }
}
