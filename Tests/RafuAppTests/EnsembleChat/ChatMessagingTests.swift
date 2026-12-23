import Foundation
import RafuCore
import Testing

@testable import RafuApp

@MainActor
private final class TypedLines {
    var lines: [String] = []
    var succeeds = true
}

/// A board with one live shell terminal, one stopped agent node and a note.
@MainActor
private struct ChatMessagingFixture {
    let session: WorkspaceSession
    let board: CanvasBoardState
    let live: CanvasCardID
    let stopped: CanvasCardID
    let typed = TypedLines()

    init() throws {
        session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.chat-messaging-tests"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker())
        board = CanvasBoardState(document: CanvasDocument(title: "Chat"))
        let group = try session.terminal.createLiveGroup(
            instantiation: .ordinaryShell(
                startingDirectory: "/tmp",
                shell: TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true),
                profile: TerminalPaneLaunchProfile(
                    shell: .preferredShell, startingFolder: .root)))
        let liveCard = CanvasCard(title: "Lead", content: .terminal(groupID: group.id))
        // Its terminal does not exist, as after a board from a file was opened.
        let stoppedCard = CanvasCard(
            title: "Code Reviewer", content: .terminal(groupID: TerminalGroupID()),
            startedBy: .agent("Lead", .codex))
        try board.edit {
            $0.cards = [
                liveCard, stoppedCard, CanvasCard(title: "Plan", content: .note(snapshot: "")),
            ]
        }
        live = liveCard.id
        stopped = stoppedCard.id
    }

    func send(
        _ text: String, attachments: [ChatAttachmentRef] = [], to card: CanvasCardID? = nil,
        readiness: ChatMessageSender.Readiness = .ready
    ) -> ChatSendResult {
        let typed = typed
        let sender = ChatMessageSender(
            now: { Date(timeIntervalSince1970: 5) }, readiness: { _ in readiness },
            type: { _, line in
                guard typed.succeeds else { return false }
                typed.lines.append(line)
                return true
            })
        return sender.send(
            text, attachments: attachments, to: card ?? live, on: board, session: session)
    }
}

@Suite("Chat send, directory and origin record")
@MainActor
struct ChatMessagingTests {
    @Test("A sent line is typed as it is and gives a pending message")
    func sends() throws {
        let fixture = try ChatMessagingFixture()
        guard case .sent(let pending) = fixture.send("Fix it 👩‍💻") else {
            Issue.record("The message was refused")
            return
        }
        #expect(pending.text == "Fix it 👩‍💻")
        #expect(pending.sentAt == Date(timeIntervalSince1970: 5))
        #expect(pending.state == .waiting)
        #expect(fixture.typed.lines == ["Fix it 👩‍💻"])
    }

    @Test(
        "Empty text, control characters and long text are refused",
        arguments: [
            ("", ChatMessageSender.emptyReason), (" \n ", ChatMessageSender.emptyReason),
            ("a\tb", ChatMessageSender.lineReason), ("@lead", ChatMessageSender.emptyReason),
            ("a\u{1B}[201~", ChatMessageSender.lineReason),
            ("a\u{0}b", ChatMessageSender.lineReason),
            (String(repeating: "é", count: 2_049), ChatMessageSender.sizeReason),
        ])
    func refusesText(text: String, reason: String) throws {
        let fixture = try ChatMessagingFixture()
        #expect(fixture.send(text) == .refused(reason))
        #expect(fixture.typed.lines.isEmpty)
    }

    @Test(
        "Lines are joined, and mentions of agents lose their @",
        arguments: [
            ("a\n\n  b\r\nc\u{2028}d\n", "a b c d"),
            ("@lead fix it", "fix it"), ("@Lead: fix it", "fix it"), ("@lead\nfix it", "fix it"),
            ("@code-reviewer look", "code-reviewer look"),
            ("ask @code-reviewer, then @lead.", "ask code-reviewer, then lead."),
            ("(@code-reviewer)", "(code-reviewer)"),
            ("read @Sources/a.swift and @plan", "read @Sources/a.swift and @plan"),
            ("@lead/a @lead.swift me@lead.com @leader", "@lead/a @lead.swift me@lead.com @leader"),
            ("mail me@lead", "mail me@lead"), ("a @ b @", "a @ b @"),
        ])
    func typedLine(text: String, typed: String) throws {
        let fixture = try ChatMessagingFixture()
        guard case .sent(let pending) = fixture.send(text) else {
            Issue.record("The message was refused")
            return
        }
        #expect(fixture.typed.lines == [typed])
        // The session file records the typed line, so the chat must match it.
        #expect(pending.text == typed)
    }

    @Test("4,096 bytes is allowed")
    func limitIsInclusive() {
        #expect(ChatMessageSender.refusal(for: String(repeating: "x", count: 4_096)) == nil)
    }

    @Test("Attachments, a stopped terminal, a shell prompt and an approval are refused")
    func refusesState() throws {
        let fixture = try ChatMessagingFixture()
        let file = try #require(ChatAttachmentRef(path: "/tmp/a.png", kind: .image))
        #expect(
            fixture.send("x", attachments: [file])
                == .refused("Attachments are not available yet"))
        #expect(
            fixture.send("x", to: fixture.stopped) == .refused(ChatMessageSender.stoppedReason))
        #expect(
            fixture.send("x", readiness: .noAgent) == .refused(ChatMessageSender.noAgentReason))
        #expect(
            fixture.send("x", readiness: .approval) == .refused(ChatMessageSender.approvalReason))
        #expect(fixture.typed.lines.isEmpty)
        fixture.typed.succeeds = false
        #expect(fixture.send("x") == .refused(ChatMessageSender.stoppedReason))
    }

    @Test("Only a live terminal with an agent and no approval question is ready")
    func readiness() {
        typealias Sender = ChatMessageSender
        #expect(
            Sender.readiness(isLive: true, runsAgent: true, waitsForApproval: false) == .ready)
        #expect(
            Sender.readiness(isLive: false, runsAgent: true, waitsForApproval: false) == .stopped)
        #expect(
            Sender.readiness(isLive: true, runsAgent: false, waitsForApproval: false) == .noAgent)
        #expect(
            Sender.readiness(isLive: true, runsAgent: true, waitsForApproval: true) == .approval)
    }

    @Test("The directory lists agent nodes only, with mention, program and origin")
    func directory() throws {
        let fixture = try ChatMessagingFixture()
        let directory = ChatBoardAgentDirectory()
        // The live shell runs no agent and was not added for one.
        #expect(
            directory.agents(on: fixture.board, session: fixture.session) == [
                ChatAgentEntry(
                    cardID: fixture.stopped, controllerID: nil, name: "Code Reviewer",
                    mention: "@code-reviewer", cli: .codex, program: .codex, status: nil,
                    startedBy: .agent(name: "Lead"))
            ])
        fixture.board.refreshResources { $0.cards[0].startedBy = .user(.cline) }
        let lead = try #require(
            directory.agents(on: fixture.board, session: fixture.session).first)
        #expect(lead.controllerID != nil)
        #expect(lead.cli == .cline)
        #expect(lead.program == nil)
        #expect(lead.startedBy == .user)
        #expect(ChatBoardAgentDirectory.origin(nil) == .unknown)
    }

    @Test("The origin record round-trips, and an older or newer file still opens")
    func documentRoundTrip() throws {
        var document = CanvasDocument(title: "Board")
        document.cards = [
            CanvasCard(title: "Old", content: .terminal(groupID: TerminalGroupID())),
            CanvasCard(
                title: "By user", content: .terminal(groupID: TerminalGroupID()),
                startedBy: .user(.antigravity)),
            CanvasCard(
                title: "By agent", content: .terminal(groupID: TerminalGroupID()),
                startedBy: .agent("Lead", nil)),
            CanvasCard(
                title: "Newer", content: .terminal(groupID: TerminalGroupID()),
                startedBy: CanvasTerminalOrigin(program: "futureAgent")),
        ]
        let data = try JSONEncoder().encode(document)
        let decoded = try JSONDecoder().decode(CanvasDocument.self, from: data)
        #expect(decoded == document)
        #expect(decoded.cards[1].startedBy?.cli == .antigravity)
        #expect(decoded.cards[3].startedBy?.cli == nil)
        let old = try JSONEncoder().encode(document.cards[0])
        #expect(!String(decoding: old, as: UTF8.self).contains("startedBy"))

        document.cards[2].startedBy = .agent("a\nb", nil)
        #expect(throws: CanvasError.invalidDocument) { try document.validate() }
    }

    @Test("The install sets the three parts")
    func install() {
        let services = EnsembleChatServices(installs: [])
        ChatMessagingInstall.install(into: services)
        #expect(services.directory != nil)
        #expect(services.sender != nil)
        #expect(services.peerLog != nil)
        #expect(services.conversations == nil)
    }
}
