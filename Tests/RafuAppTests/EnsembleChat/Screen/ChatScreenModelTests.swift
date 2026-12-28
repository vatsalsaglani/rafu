import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Chat screen model")
@MainActor
struct ChatScreenModelTests {
    private let model = ChatScreenModel()
    private let sender = ChatFixtureSender()
    private let conversations = ChatFixtureConversations([:])
    private let board = CanvasBoardState(document: CanvasDocument(title: "Orb redesign"))
    private let session = WorkspaceSession()
    private let agents = ChatFixtures.agents

    init() {
        model.updateConversations(agents: agents, board: board.id, provider: conversations)
    }

    private func send() {
        model.send(agents: agents, board: board, session: session, sender: sender)
    }

    @Test("A sent message goes to the open agent, waits there, and empties the composer")
    func sent() {
        model.open(ChatFixtures.codex.id)
        model.draft = "  Run the tests \n"
        send()
        #expect(sender.sent.map(\.text) == ["Run the tests"])
        #expect(sender.sent.map(\.card) == [ChatFixtures.codex.id])
        let pending = conversations.fixture(ChatFixtures.codex.id).pending
        #expect(pending.map(\.state) == [.waiting])
        #expect(model.draft.isEmpty)
        #expect(model.sentElsewhere == nil)
    }

    @Test("A message with a name waits in the chat of that agent, and the screen says so")
    func sentElsewhere() {
        model.draft = "@codex run the tests"
        send()
        #expect(conversations.fixture(ChatFixtures.codex.id).pending.count == 1)
        #expect(conversations.fixture(ChatFixtures.claude.id).pending.isEmpty)
        #expect(model.openAgent(in: agents) == ChatFixtures.claude)
        #expect(model.sentElsewhere == ChatFixtures.codex.id)
        model.open(ChatFixtures.codex.id)
        #expect(model.sentElsewhere == nil)
    }

    @Test("The line about a start goes when Rafu sees that the agent runs")
    func startIsOpen() {
        func entry(_ state: ChatAgentRunState, seen: Bool, starting: Bool = false)
            -> ChatAgentEntry
        {
            ChatAgentEntry(
                cardID: CanvasCardID(), controllerID: nil, name: "Codex", mention: "@codex",
                cli: .codex, program: .codex, status: nil, startedBy: .user, runState: state,
                startedProgram: .codex, isAgentSeen: seen, isStarting: starting)
        }
        #expect(ChatAgentActions.isStartOpen(entry(.stopped, seen: false)))
        #expect(ChatAgentActions.isStartOpen(entry(.running, seen: true, starting: true)))
        #expect(ChatAgentActions.isStartOpen(entry(.running, seen: false)))
        #expect(!ChatAgentActions.isStartOpen(entry(.running, seen: true)))
    }

    @Test("A held message shows in the chat, and a start is told until the next draft")
    func held() {
        sender.hold = .stopped
        model.open(ChatFixtures.codex.id)
        model.draft = "Go"
        send()
        #expect(
            conversations.fixture(ChatFixtures.codex.id).pending.map(\.state)
                == [.held(.stopped)])
        #expect(model.draft.isEmpty)
        #expect(model.startedCardID == ChatFixtures.codex.id)
        #expect(model.sentElsewhere == nil)
        model.draft = "M"
        #expect(model.startedCardID == nil)
        sender.hold = .approval
        send()
        #expect(model.startedCardID == nil)
    }

    @Test("A refused message stays in the composer with the reason until the text changes")
    func refused() {
        sender.refusal = "The terminal is not running."
        model.draft = "Go"
        send()
        #expect(model.draft == "Go")
        #expect(model.refusal == "The terminal is not running.")
        #expect(conversations.fixture(ChatFixtures.claude.id).pending.isEmpty)
        model.draft = "Go on"
        #expect(model.refusal == nil)
    }

    @Test("With no sender the text stays")
    func noSender() {
        model.draft = "Go"
        model.send(agents: agents, board: board, session: session, sender: nil)
        #expect(model.draft == "Go")
        #expect(model.refusal != nil)
    }

    @Test("White space sends nothing")
    func empty() {
        model.draft = " \n "
        send()
        #expect(model.isDraftEmpty)
        #expect(sender.sent.isEmpty)
    }

    @Test("An ambiguous name sends nothing until the user chooses, for one message")
    func ambiguous() {
        let twin = ChatFixtures.agent("Codex", cli: .codex, program: .codex)
        let agents = agents + [twin]
        func send() {
            model.send(agents: agents, board: board, session: session, sender: sender)
        }
        model.draft = "@codex go"
        send()
        #expect(sender.sent.isEmpty)
        #expect(model.draft == "@codex go")
        model.choose(twin.id)
        send()
        #expect(sender.sent.map(\.card) == [twin.id])
        model.draft = "@codex go"
        #expect(model.route(in: agents) == .ambiguous([ChatFixtures.codex, twin]))
    }

    @Test("Escape closes the name list until the name changes")
    func suggestions() {
        model.draft = "@co"
        #expect(model.suggestions(in: agents) == [ChatFixtures.codex])
        model.dismissSuggestions()
        #expect(model.suggestions(in: agents).isEmpty)
        model.draft = "@c"
        #expect(model.suggestions(in: agents) == [ChatFixtures.claude, ChatFixtures.codex])
        model.accept(ChatFixtures.codex)
        #expect(model.draft == "@codex ")
        #expect(model.suggestions(in: agents).isEmpty)
        #expect(model.route(in: agents) == .direct(ChatFixtures.codex))
    }

    @Test("When the open agent goes away, the first agent opens")
    func openAgentRemoved() {
        model.open(ChatFixtures.grok.id)
        #expect(model.openAgent(in: agents) == ChatFixtures.grok)
        #expect(model.openAgent(in: [ChatFixtures.neon]) == ChatFixtures.neon)
        #expect(model.openAgent(in: []) == nil)
    }
}

@Suite("Chat words and panel buttons")
@MainActor
struct ChatPresentationTests {
    @Test("The rail tells the state, the new items and who started the agent")
    func summary() {
        #expect(
            ChatAgentText.summary(ChatFixtures.neon, unreadCount: 2)
                == "Needs approval, 2 new, Antigravity, started by Claude")
        let unknown = ChatFixtures.agent(
            "Old", cli: .codex, program: .codex, status: nil, by: .unknown)
        #expect(ChatAgentText.summary(unknown, unreadCount: 0) == "Codex")
        #expect(ChatAgentText.state(ChatFixtures.stopped) == "Not running")
    }

    @Test("A node with the default title has the name of its program")
    func displayName() {
        #expect(ChatAgentText.displayName(title: "Terminal", cli: .claudeCode) == "Claude Code")
        #expect(ChatAgentText.displayName(title: " ", cli: .codex) == "Codex")
        #expect(ChatAgentText.displayName(title: "Reviewer", cli: .codex) == "Reviewer")
    }

    @Test("A refusal names its agent, and goes when its reason is old")
    func refusalAgent() {
        let model = ChatScreenModel()
        let sender = ChatFixtureSender()
        sender.refusal = "No"
        model.draft = "Hey"
        model.send(
            agents: [ChatFixtures.stopped],
            board: CanvasBoardState(document: CanvasDocument(title: "Chat")),
            session: WorkspaceSession(), sender: sender)
        #expect(model.refusal == "No")
        #expect(model.refusedCardID == ChatFixtures.stopped.id)
        model.clearRefusal()
        #expect(model.refusal == nil && model.refusedCardID == nil)
        #expect(model.draft == "Hey")
    }

    @Test("Only agents of the same program get numbers")
    func numbers() {
        let twin = ChatFixtures.agent("Lint", cli: .codex, program: .codex)
        #expect(
            ChatAgentText.programNumbers([ChatFixtures.codex, ChatFixtures.claude, twin])
                == [ChatFixtures.codex.id: 1, twin.id: 2])
    }

    @Test("Each problem has a notice, and only missing hooks offer Connect")
    func problems() {
        func notice(_ problem: ChatSourceProblem?) -> ChatProblemText? {
            ChatProblemText.notice(problem: problem, program: .claudeCode, name: "Claude")
        }
        #expect(notice(nil) == nil)
        #expect(notice(.claudeCodeHooksNotConnected)?.action == .connectClaudeCode)
        for problem in [.sessionNotFound, .fileUnreadable, .formatNotRecognized]
            as [ChatSourceProblem]
        {
            #expect(notice(problem)?.action == .showTerminal)
        }
        #expect(
            ChatProblemText.notice(problem: nil, program: nil, name: "Kimi")?.action
                == .showTerminal)
    }

    @Test("The Cards button opens the newest card that has content")
    func cards() throws {
        let board = CanvasBoardState(document: CanvasDocument(title: "Orb redesign"))
        #expect(ChatPanelCards.newest(in: board.cards) == nil)
        for text in ["Old", "New"] {
            try board.add(title: text, content: .note(snapshot: text))
        }
        #expect(ChatPanelCards.newest(in: board.cards) == board.cards.last?.id)
        let note = CanvasCardID()
        #expect(ChatPanelCards.isSameKind(.card(note), .card(CanvasCardID())))
        #expect(!ChatPanelCards.isSameKind(.terminal(note), .terminal(CanvasCardID())))
        #expect(!ChatPanelCards.isSameKind(.links, .card(note)))
    }
}
