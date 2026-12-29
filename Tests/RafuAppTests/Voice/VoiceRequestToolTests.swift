import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// A voice host that records each Confirm card and answers it with a script.
/// It has no board and no window.
@MainActor
private final class RequestVoiceHost: VoiceToolHost {
    let callerID = UUID()
    let personaName = "Rafu"
    let voicePreferences: VoicePreferences
    let undoLedger = VoiceUndoLedger()
    var generatedViewHost: (any GeneratedViewHost)?
    var answer: VoiceConfirmAnswer = .allowOnce
    /// Runs while the card "waits", before the answer returns.
    var whileCardOpen: (() -> Void)?
    private(set) var cards: [VoiceConfirmRequest] = []
    private(set) var grants: Set<String> = []

    init(suite: String = "voice-request-\(UUID().uuidString)") {
        voicePreferences = VoicePreferences(suiteName: suite)
    }

    func voiceTarget() -> VoiceTarget? { nil }
    func voiceWorkspaces() -> [WorkspaceSession] { [] }
    func voiceStatus() -> VoiceJSON { .object([:]) }
    func latchFromTool() {}
    func confirm(_ request: VoiceConfirmRequest) async -> VoiceConfirmAnswer {
        cards.append(request)
        whileCardOpen?()
        return answer
    }
    func resolveConfirm(_ answer: VoiceConfirmAnswer) -> VoiceConfirmResolution { .nothingPending }
    func hasSessionGrant(_ key: String) -> Bool { grants.contains(key) }
    func grantForSession(_ key: String) { grants.insert(key) }
    func noteBoardEffect(_ title: String, detail: String) {}
    func viewStreamHandle(for callID: String) -> (any GeneratedViewStreamHandle)? { nil }
    func takeViewStreamHandle(for callID: String) {}
}

/// A private request store, a list of terminals, and a log of each `choose`.
@MainActor
private final class RequestHarness {
    struct Terminal {
        let id: UUID
        let title: String
        let cli: ConductorCLIID
    }

    static let markers = ["MARKER-CMD", "MARKER-CWD", "MARKER-PERM"]

    let store = AgentRequestStore()
    private(set) var terminals: [Terminal] = []
    private(set) var chooseLog: [CanvasAgentRequestDecision] = []
    /// When set, `choose` answers this instead of asking the store.
    var forcedResult: AgentRequestStore.ChooseResult?
    let host = RequestVoiceHost()

    var source: VoiceRequestSource {
        VoiceRequestSource(
            entries: { [self] in
                terminals.compactMap { terminal in
                    store.current(for: terminal.id).map {
                        ApprovalPeekEntry(
                            controllerID: terminal.id, title: terminal.title, cli: terminal.cli,
                            request: $0)
                    }
                }
            },
            current: { [store] in store.current(for: $0) },
            decision: { [store] in store.decision(for: $0, key: $1) },
            choose: { [self] id, key, decision in
                chooseLog.append(decision)
                return forcedResult ?? store.choose(controllerID: id, key: key, decision: decision)
            })
    }

    /// A terminal with one waiting request.
    @discardableResult
    func add(
        _ title: String, cli: ConductorCLIID = .codex,
        request: CanvasAgentRequest = RequestHarness.command()
    ) -> (id: UUID, request: CanvasAgentRequest) {
        let terminal = Terminal(id: UUID(), title: title, cli: cli)
        terminals.append(terminal)
        _ = store.open(request, controllerID: terminal.id)
        return (terminal.id, request)
    }

    static func command(
        _ text: String = "echo MARKER-CMD", cwd: String? = "/MARKER-CWD",
        permissions: [String] = ["MARKER-PERM"], terminalOnly: Bool = false
    ) -> CanvasAgentRequest {
        CanvasAgentRequest(
            kind: .command, command: text, cwd: cwd, permissions: permissions,
            terminalOnly: terminalOnly)
    }

    func run(
        _ name: String = VoiceRequestTools.answerName, _ arguments: [String: Any] = [:]
    ) async -> VoiceToolOutcome {
        await VoiceRequestSource.$override.withValue(source) {
            await VoiceToolExecutor.runRequestTool(name, arguments: arguments, host: host)
        }
    }

    func answer(_ answer: String, terminal: String? = nil) async -> VoiceToolOutcome {
        var arguments: [String: Any] = ["answer": answer]
        if let terminal { arguments["terminal"] = terminal }
        return await run(VoiceRequestTools.answerName, arguments)
    }

    /// Every decision that reached the store is a plain Allow or Deny.
    var onlyPlainAnswers: Bool {
        chooseLog.allSatisfy { $0 == .accept || $0 == .decline }
    }
}

@MainActor
@Suite("Voice agent request tools")
struct VoiceRequestToolTests {
    private static func noRequestText(_ outcome: VoiceToolOutcome) -> Bool {
        let text = [outcome.output, outcome.summary, outcome.message ?? ""].joined(separator: "\n")
        return RequestHarness.markers.allSatisfy { !text.contains($0) }
    }

    // MARK: Answer

    @Test("Allow on a Codex command: one card with the whole request, then accept")
    func allow() async throws {
        let harness = RequestHarness()
        let added = harness.add("Build")
        let outcome = await harness.answer("allow")
        #expect(!outcome.isError)
        #expect(outcome.output.contains("allow"))
        #expect(harness.host.cards.count == 1)
        let card = try #require(harness.host.cards.first)
        #expect(card.title == "Allow this Codex request?")
        #expect(
            card.summary == ["Terminal: Build", "echo MARKER-CMD", "In /MARKER-CWD", "MARKER-PERM"]
        )
        #expect(!card.offersSessionGrant)
        #expect(!card.isDestructive)
        #expect(card.toolName == VoiceRequestTools.answerName)
        #expect(harness.store.decision(for: added.id, key: added.request.key) == .accept)
        #expect(harness.chooseLog == [.accept])
        #expect(Self.noRequestText(outcome))
    }

    @Test("Deny on a Claude Code command: decline")
    func deny() async {
        let harness = RequestHarness()
        let added = harness.add("Work", cli: .claudeCode)
        let outcome = await harness.answer(" Deny ")
        #expect(!outcome.isError)
        #expect(harness.host.cards.first?.title == "Deny this Claude Code request?")
        #expect(harness.store.decision(for: added.id, key: added.request.key) == .decline)
        #expect(Self.noRequestText(outcome))
    }

    @Test("An answer card names its action, needs a full read, and Return does not approve")
    func answerCardNeedsFullRead() async throws {
        let allow = RequestHarness()
        allow.add("Build")
        _ = await allow.answer("allow")
        let allowCard = try #require(allow.host.cards.first)
        #expect(allowCard.actionTitle == "Allow")
        #expect(allowCard.requiresFullCard)
        #expect(allowCard.defaultActionID == nil)
        #expect(!allowCard.allowsQuickApproval)
        let deny = RequestHarness()
        deny.add("Build")
        _ = await deny.answer("deny")
        let denyCard = try #require(deny.host.cards.first)
        #expect(denyCard.actionTitle == "Deny")
        #expect(denyCard.defaultActionID == nil)
        #expect(!denyCard.allowsQuickApproval)
        #expect(VoiceConfirmCard.actions(for: denyCard, answer: { _ in }).map(\.title) == ["Deny"])
    }

    @Test("A tool call and a permissions request can be answered after their card")
    func otherAnswerableKinds() async {
        let harness = RequestHarness()
        harness.add(
            "Tools", cli: .claudeCode,
            request: CanvasAgentRequest(
                kind: .toolCall, command: "{}", reason: "Files: Read\nmcp__files__read"))
        let outcome = await harness.answer("allow")
        #expect(!outcome.isError)
        #expect(
            harness.host.cards.first?.summary == [
                "Terminal: Tools", "Files: Read", "mcp__files__read", "{}",
            ])
        let permissions = RequestHarness()
        permissions.add(
            "Net", request: CanvasAgentRequest(kind: .permissions, permissions: ["Network: on"]))
        #expect(await !permissions.answer("deny").isError)
    }

    @Test("A card that is cancelled, times out, is busy or has no window answers nothing")
    func refusedCard() async {
        let cases: [(VoiceConfirmAnswer, String)] = [
            (.cancel, "cancelled"), (.timedOut, "confirm_timeout"), (.busy, "confirm_busy"),
            (.noWindow, "no_window"),
            // A session grant is never offered; if one arrives it is a cancel.
            (.allowForSession, "cancelled"),
        ]
        for (answer, code) in cases {
            let harness = RequestHarness()
            let added = harness.add("Build")
            harness.host.answer = answer
            let outcome = await harness.answer("allow")
            #expect(outcome.isError, Comment(rawValue: "\(answer)"))
            #expect(outcome.summary == code, Comment(rawValue: "\(answer)"))
            #expect(harness.store.decision(for: added.id, key: added.request.key) == nil)
            #expect(harness.chooseLog.isEmpty)
            #expect(harness.host.grants.isEmpty)
            #expect(Self.noRequestText(outcome))
        }
    }

    @Test("A request replaced while the card waits is not answered")
    func replacedWhileCardOpen() async {
        let harness = RequestHarness()
        let added = harness.add("Build")
        let other = RequestHarness.command("echo MARKER-CMD other")
        harness.host.whileCardOpen = { [store = harness.store] in
            store.close(controllerID: added.id, key: added.request.key)
            _ = store.open(other, controllerID: added.id)
        }
        let outcome = await harness.answer("allow")
        #expect(outcome.summary == "request_changed")
        #expect(harness.chooseLog.isEmpty)
        #expect(harness.store.decision(for: added.id, key: other.key) == nil)
        #expect(Self.noRequestText(outcome))
    }

    @Test("A request that is gone when the card closes is not answered")
    func closedWhileCardOpen() async {
        let harness = RequestHarness()
        let added = harness.add("Build")
        harness.host.whileCardOpen = { [store = harness.store] in
            store.close(controllerID: added.id, key: added.request.key)
        }
        let outcome = await harness.answer("allow")
        #expect(outcome.summary == "request_changed")
        #expect(harness.chooseLog.isEmpty)
    }

    @Test("The store's own results map to request_changed, already_answered, look_at_terminal")
    func chooseResults() async {
        let cases: [(AgentRequestStore.ChooseResult, String)] = [
            (.stale, "request_changed"), (.alreadyChosen, "already_answered"),
            (.invalid, "look_at_terminal"),
        ]
        for (result, code) in cases {
            let harness = RequestHarness()
            harness.add("Build")
            harness.forcedResult = result
            let outcome = await harness.answer("deny")
            #expect(outcome.summary == code)
            #expect(Self.noRequestText(outcome))
        }
    }

    // MARK: Selection

    @Test("Two terminals wait and none is named: ask which one, no card")
    func whichTerminal() async {
        let harness = RequestHarness()
        harness.add("Build")
        harness.add("Docs", cli: .claudeCode)
        let outcome = await harness.answer("allow")
        #expect(outcome.summary == "which_terminal")
        #expect(outcome.message?.contains("Build") == true)
        #expect(outcome.message?.contains("Docs") == true)
        #expect(harness.host.cards.isEmpty)
        #expect(harness.chooseLog.isEmpty)
        #expect(Self.noRequestText(outcome))
    }

    @Test("A named terminal picks one request: exact title first, then a part of a title")
    func namedTerminal() async {
        let harness = RequestHarness()
        let build = harness.add("Build")
        harness.add("Build docs", cli: .claudeCode)
        // "build" is the exact title of one and a part of the other title.
        let exact = await harness.answer("allow", terminal: "build")
        #expect(!exact.isError)
        #expect(harness.store.decision(for: build.id, key: build.request.key) == .accept)

        let more = RequestHarness()
        more.add("Build api")
        more.add("Build docs")
        let ambiguous = await more.answer("allow", terminal: "build")
        #expect(ambiguous.summary == "which_terminal")
        let unknown = await more.answer("allow", terminal: "tests")
        #expect(unknown.summary == "which_terminal")
        #expect(more.host.cards.isEmpty)
        let part = await more.answer("deny", terminal: "DOCS")
        #expect(!part.isError)
        #expect(more.chooseLog == [.decline])
    }

    @Test("No waiting request: no_request, no card")
    func noRequest() async {
        let harness = RequestHarness()
        let outcome = await harness.answer("allow")
        #expect(outcome.summary == "no_request")
        #expect(harness.host.cards.isEmpty)
    }

    @Test("An answer that is not allow or deny is refused, also an always or session grant")
    func badAnswer() async {
        let harness = RequestHarness()
        harness.add("Build")
        for word in ["always", "allow_always", "allow for session", "cancel", ""] {
            let outcome = await harness.answer(word)
            #expect(outcome.summary == "invalid_arguments", Comment(rawValue: word))
        }
        let missing = await harness.run(VoiceRequestTools.answerName, [:])
        #expect(missing.summary == "invalid_arguments")
        #expect(harness.host.cards.isEmpty)
        #expect(harness.chooseLog.isEmpty)
    }

    // MARK: Requests voice does not answer

    @Test("A request only the terminal can answer shows no card")
    func lookAtTerminal() async {
        let requests: [(String, ConductorCLIID, CanvasAgentRequest)] = [
            ("terminal only", .codex, RequestHarness.command(terminalOnly: true)),
            (
                "question", .claudeCode,
                CanvasAgentRequest(
                    kind: .userInput,
                    questions: [
                        .init(
                            id: "q", header: "H", text: "Which?",
                            choices: [.init(label: "A", detail: ""), .init(label: "B", detail: "")])
                    ])
            ),
            ("plan", .claudeCode, CanvasAgentRequest(kind: .plan, text: "plan")),
            ("notice", .codex, CanvasAgentRequest(kind: .notice, reason: "r", text: "t")),
            // The row needs "Show all" for it: too many lines.
            (
                "long", .codex,
                RequestHarness.command(
                    (1...11).map { "line \($0) MARKER-CMD" }.joined(separator: "\n"))
            ),
            // Three wide lines wrap past the card.
            (
                "wide", .codex,
                RequestHarness.command(
                    Array(repeating: String(repeating: "m", count: 200), count: 3)
                        .joined(separator: "\n"))
            ),
            // Antigravity is not answered by voice yet.
            ("antigravity", .antigravity, RequestHarness.command()),
            ("grok", .grokBuild, RequestHarness.command()),
        ]
        for (label, cli, request) in requests {
            let harness = RequestHarness()
            harness.add("Term", cli: cli, request: request)
            for answer in ["allow", "deny"] {
                let outcome = await harness.answer(answer)
                #expect(outcome.summary == "look_at_terminal", Comment(rawValue: label))
                #expect(Self.noRequestText(outcome), Comment(rawValue: label))
            }
            #expect(harness.host.cards.isEmpty, Comment(rawValue: label))
            #expect(harness.chooseLog.isEmpty, Comment(rawValue: label))
        }
    }

    @Test("A request that already has a chosen answer is not answered again")
    func alreadyChosen() async {
        let harness = RequestHarness()
        let added = harness.add("Build")
        _ = harness.store.choose(controllerID: added.id, key: added.request.key, decision: .decline)
        let outcome = await harness.answer("allow")
        #expect(outcome.summary == "look_at_terminal")
        #expect(harness.host.cards.isEmpty)
        #expect(harness.store.decision(for: added.id, key: added.request.key) == .decline)
    }

    // MARK: The list

    @Test("agent_requests names the agent, the terminal, the kind and whether voice can answer")
    func listTool() async throws {
        let harness = RequestHarness()
        harness.add("Build")
        harness.add("Agy", cli: .antigravity)
        harness.add("Only terminal", request: RequestHarness.command(terminalOnly: true))
        let outcome = await harness.run(VoiceRequestTools.listName)
        #expect(!outcome.isError)
        #expect(Self.noRequestText(outcome))
        let json = try #require(
            try JSONSerialization.jsonObject(with: Data(outcome.output.utf8)) as? [String: Any])
        let items = try #require(json["requests"] as? [[String: Any]])
        #expect(items.count == 3)
        #expect(Set(items[0].keys) == ["agent", "terminal", "kind", "voice_can_answer"])
        #expect(items[0]["agent"] as? String == "Codex")
        #expect(items[0]["terminal"] as? String == "Build")
        #expect(items[0]["kind"] as? String == "command")
        #expect(items.map { $0["voice_can_answer"] as? Bool } == [true, false, false])
        #expect(harness.host.cards.isEmpty)
        #expect(harness.chooseLog.isEmpty)
    }

    @Test("agent_requests lists at most eight, with a one-line title of at most 80 characters")
    func listBounds() async throws {
        let harness = RequestHarness()
        for index in 0..<10 {
            harness.add("T\(index)" + String(repeating: "x", count: 120) + "\nnext")
        }
        let outcome = await harness.run(VoiceRequestTools.listName)
        let json = try #require(
            try JSONSerialization.jsonObject(with: Data(outcome.output.utf8)) as? [String: Any])
        let items = try #require(json["requests"] as? [[String: Any]])
        #expect(items.count == 8)
        for item in items {
            let title = try #require(item["terminal"] as? String)
            #expect(!title.contains("\n"))
            #expect(title.count <= VoiceRequestTools.titleLimit + 1)
        }
    }

    @Test("An empty list is an empty array")
    func listEmpty() async {
        let harness = RequestHarness()
        let outcome = await harness.run(VoiceRequestTools.listName)
        #expect(outcome.output == #"{"requests":[]}"#)
    }

    // MARK: Safety rules across the suite

    @Test("The decision that reaches the store is only accept or decline")
    func onlyPlainDecisions() async {
        let harness = RequestHarness()
        harness.add("Build")
        harness.add("Docs", cli: .claudeCode)
        _ = await harness.answer("allow", terminal: "build")
        _ = await harness.answer("deny", terminal: "docs")
        #expect(harness.chooseLog == [.accept, .decline])
        #expect(harness.onlyPlainAnswers)
        #expect(VoiceRequestAnswer.allow.decision == .accept)
        #expect(VoiceRequestAnswer.deny.decision == .decline)
        #expect(VoiceRequestAnswer(rawValue: "always") == nil)
    }

    @Test("A spoken session grant on the real gate counts as a plain Allow Once, with no grant")
    func realGateNeverGrantsASession() async throws {
        let gate = VoiceConfirmGate()
        let card = VoiceConfirmRequest(
            appTool: VoiceRequestTools.answerName, title: "Allow this Codex request?",
            summary: ["Terminal: Build", "echo hi"], offersSessionGrant: false)
        #expect(!card.offersSessionGrant)
        // The presenter answers at once, as a spoken "always" would.
        let answer = await gate.ask(
            card, timeout: .seconds(30),
            present: { _, answer in
                answer(.allowForSession)
                return {}
            })
        #expect(answer == .allowOnce)
        #expect(!gate.isPending)
    }

    @Test("The runner is wired as the requests area runner")
    func wiring() {
        #expect(
            VoiceToolExecutor.appRoutes.map(\.area.id) == ["meetings", "requests", "app", "chat"])
        let route = VoiceToolExecutor.appRoutes[1]
        #expect(route.area.declares("agent_request_answer"))
    }
}
