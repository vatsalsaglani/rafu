import Foundation
import RafuCore
import Testing

@testable import RafuApp

@MainActor
private final class TypedLines {
    var lines: [String] = []
    var succeeds = true
    var canStart = true
    var started: [CanvasCardID] = []
    var closed: [CanvasCardID] = []
}

/// A board with one live shell terminal, one stopped agent node and a note.
@MainActor
private struct ChatMessagingFixture {
    let session: WorkspaceSession
    let board: CanvasBoardState
    let live: CanvasCardID
    let stopped: CanvasCardID
    let typed = TypedLines()
    let records = ChatStartRecords()
    let queue = ChatSendQueue()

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
        _ text: String, attachments: [ChatAttachmentRef] = [], quotes: [ChatQuote] = [],
        frame: CanvasCardID? = nil, to card: CanvasCardID? = nil,
        readiness: ChatTerminalReadiness.State = .ready,
        owesReturn: Bool = false, isChangingSettings: Bool = false, isNewStart: Bool = false
    ) -> ChatSendResult {
        let typed = typed
        let sender = ChatMessageSender(
            now: { Date(timeIntervalSince1970: 5) }, readiness: { _ in readiness },
            isNewStart: { _ in isNewStart }, owesReturn: { _ in owesReturn },
            isChangingSettings: { _ in isChangingSettings },
            type: { _, line in
                guard typed.succeeds else { return false }
                typed.lines.append(line)
                return true
            },
            start: { agent, _, _ in
                typed.started.append(agent.id)
                return typed.canStart
            }, records: records, queue: queue,
            closeViews: { card, _ in typed.closed.append(card) })
        return sender.send(
            text, attachments: attachments, quotes: quotes, frame: frame, to: card ?? live,
            on: board, session: session)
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

    @Test("A sent or a held message closes the views of its agent, and a refused one does not")
    func closesViews() throws {
        let fixture = try ChatMessagingFixture()
        _ = fixture.send(" ")
        fixture.typed.succeeds = false
        _ = fixture.send("Fix it")
        #expect(fixture.typed.closed.isEmpty)
        fixture.typed.succeeds = true
        _ = fixture.send("Fix it")
        #expect(fixture.typed.closed == [fixture.live])
        _ = fixture.send("Fix it", owesReturn: true)
        #expect(fixture.typed.closed == [fixture.live, fixture.live])
        _ = fixture.send("Fix it", to: fixture.stopped)
        #expect(fixture.typed.closed.last == fixture.stopped)
    }

    @Test("A message waits while another line of Rafu is not complete", arguments: 0..<3)
    func waitsForOtherLine(reason: Int) throws {
        let fixture = try ChatMessagingFixture()
        if reason == 2 { _ = fixture.board.queueTerminalLine("/effort high", for: fixture.live) }
        guard
            case .held(let message) = fixture.send(
                "Fix it", owesReturn: reason == 0, isChangingSettings: reason == 1)
        else {
            Issue.record("The message is not held")
            return
        }
        #expect(message.state == .held(.otherLine))
        #expect(fixture.typed.lines.isEmpty)
        #expect(fixture.queue.count(for: fixture.live) == 1)
    }

    @Test("A message goes through the queue while the start is new")
    func waitsForNewStart() throws {
        let fixture = try ChatMessagingFixture()
        guard case .held(let message) = fixture.send("Fix it", isNewStart: true) else {
            Issue.record("The message is not held")
            return
        }
        #expect(message.state == .held(.starting) && fixture.typed.lines.isEmpty)
    }

    @Test("A message that waits says why, with the name of the program")
    func waitingWords() {
        func words(_ reason: ChatPendingMessage.HoldReason) -> String {
            ChatDelivery.held(reason).words(program: "Claude Code")
        }
        #expect(words(.starting) == "Starting Claude Code…")
        #expect(words(.stopped) == "Starting Claude Code again…")
        #expect(words(.question) == "Claude Code asks something in its terminal.")
        #expect(words(.approval) == "Answer Claude Code first, then Rafu sends this.")
        #expect(words(.otherLine) == "Rafu types another line first, then sends this.")
        #expect(words(.notResumed).hasPrefix("Rafu could not resume the last conversation."))
        #expect(ChatDelivery.waiting.words(program: "Codex") == "Sent to the terminal")
        let reasons: [ChatPendingMessage.HoldReason] = [
            .starting, .stopped, .question, .approval, .otherLine, .notResumed,
        ]
        for delivery in reasons.map(ChatDelivery.held) {
            // The tooltip and VoiceOver say the same.
            #expect(delivery.help(program: "Codex") == delivery.words(program: "Codex"))
            #expect(!delivery.words(program: "Codex").contains("Held"))
        }
        // The mark moves only while the user has nothing to do.
        #expect(
            reasons.filter { ChatDelivery.held($0).isMoving } == [.starting, .stopped, .otherLine])
        #expect(reasons.filter { ChatDelivery.held($0).offersTerminal } == [.question])
    }

    @Test("The seconds show after 8 seconds")
    func waitingTime() {
        #expect(ChatWaitingLine.time(7.9) == nil)
        #expect(ChatWaitingLine.time(8) == "8 s")
        #expect(ChatWaitingLine.time(12.6) == "12 s")
        #expect(ChatWaitingLine.time(65) == "1 min 5 s")
    }

    @Test("Only a message that is not confirmed or not sent has Put back")
    func putBack() {
        #expect(ChatDelivery.notConfirmed.offersPutBack)
        #expect(ChatDelivery.notSent("No.").offersPutBack)
        #expect(!ChatDelivery.waiting.offersPutBack)
        #expect(!ChatDelivery.held(.starting).offersPutBack)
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
        // The chat shows what the user wrote.
        #expect(
            pending.displayText == text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @Test("4,096 bytes is allowed")
    func limitIsInclusive() {
        #expect(ChatMessageSender.refusal(for: String(repeating: "x", count: 4_096)) == nil)
    }

    @Test("Files go in the same line, and stay with the message that is held")
    func files() throws {
        let fixture = try ChatMessagingFixture()
        let files = try [("/tmp/a b.png", ChatAttachmentRef.Kind.image), ("/x/@lead/c.pdf", .file)]
            .map { try #require(ChatAttachmentRef(path: $0.0, kind: $0.1)) }
        guard case .sent(let sent) = fixture.send("@lead what\nis this?", attachments: files) else {
            Issue.record("The message was refused")
            return
        }
        let line = #"what is this? Read these files first: "/tmp/a b.png", "/x/@lead/c.pdf""#
        #expect(fixture.typed.lines == [line])
        #expect(sent.text == line && sent.displayText == "@lead what\nis this?")
        #expect(sent.attachments == files)
        #expect(ChatAttachmentLine.parse(sent.text)?.attachments == files)
        // A message can have only files.
        guard case .held(let held) = fixture.send("", attachments: files, to: fixture.stopped)
        else {
            Issue.record("The message was not held")
            return
        }
        #expect(held.state == .held(.stopped) && held.displayText.isEmpty)
        #expect(held.text == #"Read these files first: "/tmp/a b.png", "/x/@lead/c.pdf""#)
        #expect(held.attachments == files)
        #expect(fixture.typed.started == [fixture.stopped])
        #expect(fixture.queue.attachmentPaths == Set(files.map(\.path)))
    }

    @Test("Each program gets the tags with their paths; one change gives a program the old line")
    func lineForm() throws {
        let files = try [("/a.png", 1), ("/b.png", 2)].map {
            try #require(ChatAttachmentRef(path: $0.0, kind: .image, number: $0.1))
        }
        func line(_ cli: ConductorCLIID?, _ withoutTags: Set<ConductorCLIID>? = nil) -> String {
            let text = "Make [Image 2] like [Image 1]."
            guard let withoutTags else {
                return ChatMessageSender.line(text, attachments: files, cli: cli)
            }
            return ChatMessageSender.line(
                text, attachments: files, cli: cli, withoutTags: withoutTags)
        }
        for cli in [ConductorCLIID.claudeCode, .codex, .antigravity, .grokBuild, nil] {
            #expect(
                line(cli)
                    == #"Make [Image 2] like [Image 1]. Read these files first: [Image 1] "/a.png", [Image 2] "/b.png""#
            )
        }
        #expect(
            line(.codex, [.codex])
                == #"Make the second file like the first file. Read these files first: "/a.png", "/b.png""#
        )
        #expect(line(.claudeCode, [.codex]) == line(.claudeCode))
        let fixture = try ChatMessagingFixture()
        guard case .sent(let sent) = fixture.send("@lead see\n[Image 1]", attachments: [files[0]])
        else {
            Issue.record("The message was refused")
            return
        }
        #expect(
            fixture.typed.lines == [#"see [Image 1] Read these files first: [Image 1] "/a.png""#])
        #expect(sent.displayText == "@lead see\n[Image 1]")
        #expect(ChatAttachmentLine.parse(sent.text)?.attachments == [files[0]])
    }

    @Test("A line that is too long with its files, and an eleventh file, type nothing")
    func tooLongWithFiles() throws {
        let fixture = try ChatMessagingFixture()
        let files = try (0..<11).map {
            try #require(ChatAttachmentRef(path: "/tmp/\($0)", kind: .file))
        }
        #expect(
            fixture.send("x", attachments: files) == .refused("One message can have 10 files."))
        let empty = ChatAttachmentLine.make(text: "", attachments: Array(files.prefix(2)))
        let room = 4_096 - empty.utf8.count - 1
        #expect(
            ChatMessageSender.refusal(
                for: String(repeating: "x", count: room), attachments: Array(files.prefix(2)))
                == nil)
        #expect(
            fixture.send(
                String(repeating: "x", count: room + 1_115), attachments: Array(files.prefix(2)))
                == .refused(
                    "The message and its 2 file paths are 5,211 of 4,096 bytes. Remove a file or make the text shorter."
                ))
        #expect(fixture.typed.lines.isEmpty)
    }

    @Test("A shell prompt and a program that cannot start are refused")
    func refusesState() throws {
        let fixture = try ChatMessagingFixture()
        #expect(
            fixture.send("x", readiness: .noAgent) == .refused(ChatMessageSender.noAgentReason))
        // The live card was not added for an agent, so there is nothing to start.
        #expect(
            fixture.send("x", readiness: .stopped) == .refused(ChatMessageSender.stoppedReason))
        fixture.typed.canStart = false
        #expect(
            fixture.send("x", to: fixture.stopped) == .refused(ChatAgentActions.startFailed))
        #expect(fixture.typed.lines.isEmpty)
        #expect(fixture.queue.count(for: fixture.stopped) == 0)
        fixture.typed.succeeds = false
        #expect(fixture.send("x") == .refused(ChatMessageSender.stoppedReason))
    }

    @Test("A message to a stopped agent starts it one time and is held, up to the limit")
    func holdsForStart() {
        guard let fixture = try? ChatMessagingFixture(),
            case .held(let first) = fixture.send("a\nb", to: fixture.stopped)
        else {
            Issue.record("The message was not held")
            return
        }
        #expect(first.state == .held(.stopped))
        #expect(first.text == "a b" && first.displayText == "a\nb")
        #expect(fixture.typed.started == [fixture.stopped])
        fixture.records.setStarting(fixture.stopped, true)
        for _ in 1..<ChatSendQueue.limit {
            guard case .held(let next) = fixture.send("c", to: fixture.stopped) else {
                Issue.record("The message was not held")
                return
            }
            #expect(next.state == .held(.starting))
        }
        #expect(
            fixture.send("d", to: fixture.stopped) == .refused(ChatMessageSender.fullReason))
        #expect(fixture.typed.started.count == 1)
        #expect(fixture.typed.lines.isEmpty)
    }

    @Test("A message about a frame has its node ID in the line, before the files")
    func frameLine() throws {
        let fixture = try ChatMessagingFixture()
        let frame = CanvasCardID()
        let suffix = " (Rafu frame_id: \(frame.rawValue.uuidString))"
        let text = "In the frame “Flow”:\ndraw it"
        guard case .sent(let sent) = fixture.send(text, frame: frame) else {
            Issue.record("The message was refused")
            return
        }
        #expect(fixture.typed.lines == ["In the frame “Flow”: draw it" + suffix])
        #expect(sent.text == fixture.typed.lines[0] && sent.displayText == text)

        let file = try #require(ChatAttachmentRef(path: "/a/b.png", kind: .image))
        guard
            case .held(let held) = fixture.send(
                "@code-reviewer In the frame “Flow”: draw it", attachments: [file], frame: frame,
                to: fixture.stopped)
        else {
            Issue.record("The message was not held")
            return
        }
        #expect(
            held.text
                == "In the frame “Flow”: draw it\(suffix) Read these files first: \"/a/b.png\"")
        // The node ID counts for the size of the line.
        let long = "In the frame “F”: " + String(repeating: "x", count: 4_050)
        #expect(fixture.send(long) != .refused(ChatMessageSender.sizeReason))
        #expect(fixture.send(long, frame: frame) == .refused(ChatMessageSender.sizeReason))
    }

    @Test("Quotes go in the line before the files, and stay with the message that is held")
    func quotes() throws {
        let fixture = try ChatMessagingFixture()
        let quotes = [
            try #require(ChatQuote(number: 1, text: "A warning.")),
            try #require(ChatQuote(number: 2, text: "Two\nlines", filePath: "/tmp/quote-1.md")),
        ]
        let text = "[Quote 1] Stop here.\n[Quote 2] Why?"
        guard case .sent = fixture.send(text, quotes: quotes),
            case .held(let held) = fixture.send(text, quotes: quotes, owesReturn: true)
        else {
            Issue.record("The message was refused")
            return
        }
        #expect(
            fixture.typed.lines == [
                "[Quote 1: \"A warning.\"] Stop here. [Quote 2: file \"/tmp/quote-1.md\"] Why?"
            ])
        #expect(held.quotes == quotes && held.displayText == text)
        // The store must not remove the file of a held message.
        #expect(fixture.queue.attachmentPaths == ["/tmp/quote-1.md"])

        let long = (1...8).compactMap {
            ChatQuote(number: $0, text: String(repeating: "a", count: 590))
        }
        let tags = long.map { "[Quote \($0.number)]" }.joined(separator: " ")
        guard case .refused(let reason) = fixture.send(tags, quotes: long) else {
            Issue.record("The long line was typed")
            return
        }
        #expect(reason.hasPrefix("The message and its 8 quotes are 4,8"))
        #expect(reason.hasSuffix("Remove a quote or make the text shorter."))
        #expect(!reason.contains("aaa") && fixture.typed.lines.count == 1)
    }

    @Test("A question and a start hold the message, and a later one stays behind it")
    func holdsForState() throws {
        let fixture = try ChatMessagingFixture()
        func reason(_ state: ChatTerminalReadiness.State) -> ChatPendingMessage.State? {
            guard case .held(let message) = fixture.send("x", readiness: state) else { return nil }
            return message.state
        }
        #expect(reason(.approval) == .held(.approval))
        #expect(reason(.starting) == .held(.starting))
        #expect(reason(.question) == .held(.question))
        #expect(reason(.ready) == .held(.otherLine))
        // A shell prompt with a start on its way.
        fixture.records.begin(
            fixture.live, on: fixture.board.id, cli: .codex, instruction: nil,
            now: Date(timeIntervalSince1970: 0))
        #expect(reason(.noAgent) == .held(.starting))
        #expect(fixture.typed.lines.isEmpty)
    }

    @Test("Readiness: when Rafu is not sure, the terminal is not ready")
    func readiness() {
        func state(_ change: (inout ChatTerminalReadiness.Facts) -> Void)
            -> ChatTerminalReadiness.State
        {
            var facts = ChatTerminalReadiness.Facts(hasStartSign: true)
            change(&facts)
            return ChatTerminalReadiness.state(for: facts)
        }
        #expect(state { _ in } == .ready)
        #expect(state { $0.isLive = false } == .stopped)
        #expect(state { $0.runsAgent = false } == .noAgent)
        // An old session of an agent that ended must not hide the shell.
        #expect(state { $0.isShellInFront = true } == .noAgent)
        #expect(state { $0.asks = true } == .approval)
        #expect(state { $0.isWatched = true } == .starting)
        // The folder question can be on the screen for any time.
        #expect(
            state {
                $0.hasStartSign = false
                $0.secondsSeen = 9_999
            } == .starting)
        func plain(_ seconds: TimeInterval) -> ChatTerminalReadiness.State {
            state {
                $0.hasStartSign = false
                $0.canGiveStartSign = false
                $0.secondsSeen = seconds
            }
        }
        #expect(plain(29) == .starting)
        #expect(plain(30) == .ready)
    }

    @Test("Antigravity: a report at its start is no proof, a turn is")
    func antigravityStatus() {
        func hadTurn(_ state: AntigravityTerminalStatus.State, _ sequence: Int) -> Bool {
            ChatTerminalReadiness.hadTurn(
                AntigravityStatusSnapshot(
                    status: AntigravityTerminalStatus(state: state), sequence: sequence,
                    receivedAt: Date()))
        }
        #expect(!hadTurn(.idle, 2))
        #expect(hadTurn(.idle, 5))
        #expect(hadTurn(.working, 1))
        #expect(!hadTurn(.blocked, 5))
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
                    startedBy: .agent(name: "Lead"), runState: .noTerminal,
                    startedProgram: .codex, isAgentSeen: false)
            ])
        fixture.board.refreshResources { $0.cards[0].startedBy = .user(.cline) }
        let lead = try #require(
            directory.agents(on: fixture.board, session: fixture.session).first)
        #expect(lead.controllerID != nil)
        #expect(lead.cli == .cline)
        #expect(lead.program == nil)
        #expect(lead.startedBy == .user)
        #expect(lead.runState == .running)
        // The shell is live, but no agent is in it.
        #expect(!lead.isAgentSeen)
        #expect(ChatBoardAgentDirectory.origin(nil, cards: [], agents: []) == .unknown)
        // The starter has the name that the chat shows for it now.
        #expect(
            directory.agents(on: fixture.board, session: fixture.session).last?.startedBy
                == .agent(name: "Lead"))
    }

    @Test("The starter is found by its card, then by a title that one node has")
    func starterName() {
        func card(_ title: String) -> CanvasCard {
            CanvasCard(title: title, content: .terminal(groupID: TerminalGroupID()))
        }
        let cards = [card("Terminal"), card("Terminal"), card("Lead")]
        let agents = cards.map { card in
            ChatAgentEntry(
                cardID: card.id, controllerID: nil,
                name: ChatAgentText.displayName(title: card.title, cli: .claudeCode),
                mention: "@terminal", cli: .claudeCode, program: .claudeCode, status: nil,
                startedBy: .user, runState: .running, startedProgram: nil, isAgentSeen: true)
        }
        func name(_ origin: CanvasTerminalOrigin) -> ChatAgentOrigin {
            ChatBoardAgentDirectory.origin(origin, cards: cards, agents: agents)
        }
        #expect(name(.agent("Terminal", card: cards[1].id, .codex)) == .agent(name: "Claude Code"))
        // An older board: two nodes have the title, so nobody knows which one.
        #expect(name(.agent("Terminal", .codex)) == .agent(name: "another agent"))
        #expect(name(.agent("Lead", .codex)) == .agent(name: "Lead"))
        #expect(name(.agent("Gone", .codex)) == .agent(name: "Gone"))

        func message(_ peer: String, _ card: UUID?) -> ChatPeerMessage {
            ChatPeerMessage(
                direction: .sent, peerName: peer, text: "Hi", state: .delivered, form: .bridgeLog,
                peerCardID: card)
        }
        #expect(
            ChatRouting.peer(of: message("@terminal", cards[1].id.rawValue), in: agents)?.id
                == cards[1].id)
        #expect(ChatRouting.peer(of: message("@terminal", nil), in: agents) == nil)
        #expect(ChatAgentText.peerName("@terminal", peer: nil) == "another agent")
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
