import Foundation
import RafuCore

@testable import RafuApp

/// A reply store with invented agents: no file, no process, no real clock, and
/// nothing that speaks.
@MainActor
final class ReplyStoreWorld {
    let clock = LiveActivityTestClock()
    let board = CanvasBoardState(document: CanvasDocument(title: "Orb redesign"))
    let session = WorkspaceSession(
        restorationStore: WorkspaceRestorationStore(
            defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.reply-store-tests"),
            bookmarkMaker: { _ in throw CancellationError() }),
        closeSaveTracker: WorkspaceCloseSaveTracker(),
        canvasStore: WorkspaceCanvasStore(usesDisk: false))
    let claude = ChatFixtures.agent("Claude", cli: .claudeCode, program: .claudeCode)
    let codex = ChatFixtures.agent("Codex", cli: .codex, program: .codex)
    let grok = ChatFixtures.agent("Grok Build", cli: .grokBuild, program: .grokBuild)
    let antigravity = ChatFixtures.agent(
        "Antigravity", cli: .antigravity, program: .antigravity)
    let directory: ChatFixtureDirectory
    let peerLog = ChatPeerMessageLog()
    let conversations = ChatFixtureConversations([:])
    let requests = AgentRequestStore()
    let store: CanvasReplyStore
    let log: Log
    private var line: UInt64 = 0

    final class Log {
        var said: [String] = []
        var marked: [CanvasCardID] = []
        var addressed: [CanvasCardID] = []
    }

    init() {
        let log = Log()
        self.log = log
        directory = ChatFixtureDirectory([claude, codex])
        var parts = CanvasReplyStore.Parts()
        parts.services = .fixture(directory: directory, conversations: conversations)
        parts.services.peerLog = peerLog
        parts.requests = requests
        parts.clock = clock
        parts.appStart = clock.now
        parts.actions = .init(
            markReplyRead: { card, _, _ in log.marked.append(card) },
            announce: { text, _ in log.said.append(text) },
            address: { card, _ in log.addressed.append(card) },
            showCard: { _, _ in }, openChat: { _, _ in })
        store = CanvasReplyStore(board: board, session: session, parts: parts)
    }

    var screen: ChatScreenModel { EnsembleChatViewStates.shared.state(for: board).screen }
    var cards: [CanvasCardID] { store.replies.groups.map(\.card) }
    var kinds: [CanvasReplyGroup.Kind] { store.replies.groups.map(\.kind) }

    /// The reading runs on the next turns of the main actor.
    func start() async {
        store.start()
        await settle()
    }

    /// Nothing tells when a reading that changes nothing is done, so this
    /// gives each waiting task its turn.
    func settle() async { for _ in 0..<200 { await Task.yield() } }

    func add(_ kind: ChatEvent.Kind, to agent: ChatAgentEntry) {
        line += 1
        let conversation = conversations.fixture(agent.cardID)
        conversation.events.append(
            ChatEvent(
                id: .init(sessionID: agent.name, line: line), order: line,
                timestamp: clock.now, kind: kind))
        if case .agentReply = kind { conversation.unreadCount += 1 }
    }

    /// A message through the bridge: one entry at each end, with one id.
    func send(
        from: ChatAgentEntry, to: ChatAgentEntry, _ text: String, id: UUID = UUID(),
        state: ChatPeerMessage.State = .delivered
    ) {
        guard let sender = from.controllerID, let receiver = to.controllerID else { return }
        peerLog.record(
            id: id, date: clock.now, text: text, state: state,
            from: .init(controllerID: sender, cardID: from.cardID, name: from.mention),
            to: .init(controllerID: receiver, cardID: to.cardID, name: to.mention))
    }

    /// A card on the board, with its middle at 300, 200.
    func addCard() throws -> CanvasCardID {
        try board.add(
            title: "Claude Code", content: .note(snapshot: ""), center: CGPoint(x: 300, y: 200))
    }

    /// Claude Code in the terminal of that card.
    func agent(on card: CanvasCardID) -> ChatAgentEntry {
        ChatAgentEntry(
            cardID: card, controllerID: UUID(), name: "Claude Code", mention: "@claude-code",
            cli: .claudeCode, program: .claudeCode, status: .done, startedBy: .user,
            runState: .running, startedProgram: .claudeCode, isAgentSeen: true)
    }

    func ask(_ agent: ChatAgentEntry) {
        add(.userMessage(text: "Do it.", attachments: []), to: agent)
    }

    func say(_ agent: ChatAgentEntry, _ text: String = "Done.") async {
        add(.agentReply(text: text), to: agent)
        await settle()
    }
}
