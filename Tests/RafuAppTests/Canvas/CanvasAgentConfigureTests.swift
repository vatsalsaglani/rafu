import Foundation
import Observation
import RafuCore
import Testing

@testable import RafuApp

/// A terminal node that runs a fake agent. Typed lines are recorded; each
/// line can print an answer. `state` is observable, so the queue sees it change.
@MainActor
@Observable
private final class FakeAgentTerminal {
    var state: AgentSessionState? = .finished
    var front: CanvasAgentConfigureAgent? = .claude
    var lines: [String] = ["╭ Claude Code", "> "]
    var secondsSinceOutput: TimeInterval? = 10
    var sessionID: String? = "s-1"
    @ObservationIgnored var typed: [String] = []
    @ObservationIgnored var codexFile: URL?
    /// What the agent prints for a typed line.
    @ObservationIgnored var answer: (FakeAgentTerminal, String) -> Void = { _, _ in }

    var terminal: CanvasAgentConfigureTerminal {
        CanvasAgentConfigureTerminal(
            isLive: { true },
            hookState: { [self] in state },
            sessionID: { [self] _ in sessionID },
            secondsSinceOutput: { [self] in secondsSinceOutput },
            agentInFront: { [self] in front },
            viewport: { [self] in Array(lines.suffix(12)) },
            type: { [self] line in
                typed.append(line)
                lines.append("> \(line)")
                answer(self, line)
                return true
            },
            isTypingDone: { true },
            codexSessionFile: { [self] _ in codexFile },
            sleep: { _ in await Task.yield() })
    }

    /// Codex quits and comes back. Then it writes `tier` in its session file.
    func actsAsCodex(writing tier: String? = nil) {
        front = .codex
        answer = { fake, line in
            if line == "/quit" {
                fake.front = nil
            } else if line.hasPrefix("codex resume") {
                fake.front = .codex
                if let tier, let file = fake.codexFile { fake.write(tier, to: file) }
            }
        }
    }

    func write(_ tier: String, to file: URL) {
        let line =
            #"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model":"m-fast","service_tier":"\#(tier)"}}}"#
        let old = (try? Data(contentsOf: file)) ?? Data()
        try? (old + Data((line + "\n").utf8)).write(to: file)
        codexFile = file
    }

    /// Claude Code's answers to `/model` and `/effort`.
    static let claudeAnswers: (FakeAgentTerminal, String) -> Void = { fake, line in
        if line.hasPrefix("/model ") {
            fake.lines.append("⎿ Set model to \(line.dropFirst(7))")
        } else if line.hasPrefix("/effort ") {
            fake.lines.append("⎿ Set effort level to \(line.dropFirst(8))")
        }
    }
}

private final class ConfigureScratchFolder: Sendable {
    let url = FileManager.default.temporaryDirectory.appending(
        path: "rafu-agent-configure-\(UUID().uuidString)")
    init() { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
}

/// An open, shown Ensemble with one terminal node, "Build", and an MCP
/// caller that created it.
@MainActor
private struct ConfigureFixture {
    let session: WorkspaceSession
    let board: CanvasBoardState
    let card: CanvasCard
    let fake = FakeAgentTerminal()
    let creatorID = UUID()
    private let scratch = ConfigureScratchFolder()

    init(title: String = "Build", agent: String = "claude") async throws {
        let scratch = scratch
        let session = WorkspaceSession(
            restorationStore: WorkspaceRestorationStore(
                defaultsSuiteName: TestDefaultsSuite.name("dev.rafu.agent-configure-tests"),
                bookmarkMaker: { _ in throw CancellationError() }),
            closeSaveTracker: WorkspaceCloseSaveTracker(),
            canvasStore: WorkspaceCanvasStore(
                persistence: CanvasPersistenceStore(directory: scratch.url.appending(path: "state"))
            ))
        #expect(await session.canvas.configure(root: scratch.url))
        let board = try #require(await session.canvas.create(title: "Configure test"))
        try board.add(title: title, content: .terminal(groupID: TerminalGroupID()))
        session.installCanvasResources(for: board)
        session.canvasResources[board.id]?.present(owner: UUID())
        self.session = session
        self.board = board
        card = try #require(board.cards.first)
        CanvasAgentCenter.shared.noteCreatedTerminal(card.id, caller: creatorID, agent: agent)
    }

    func caller(_ id: UUID? = nil) -> CanvasAgentCaller {
        CanvasAgentCaller(
            session: session, board: board,
            card: CanvasCard(title: "Lead", content: .note(snapshot: "")),
            controllerID: id ?? creatorID, provider: "claude", sendMessage: { _, _ in .init() })
    }

    func call(_ arguments: [String: Any]) throws -> CanvasAgentToolCall {
        var full = arguments
        full["node_id"] = card.id.rawValue.uuidString
        return try CanvasAgentToolCall.parse(tool: "agent_configure", arguments: full)
    }

    /// Runs the MCP path with the fake terminal in place of the live one.
    func handle(_ arguments: [String: Any], caller id: UUID? = nil) async throws
        -> CanvasBridgeResponse
    {
        let call = try call(arguments)
        let fake = fake
        let override: @MainActor @Sendable (CanvasCard) -> CanvasAgentConfigureTerminal? = { _ in
            fake.terminal
        }
        return await CanvasAgentConfigureRunner.$terminalOverride.withValue(override) {
            await CanvasAgentActions.handle(call, caller: caller(id))
        }
    }
}

/// Bounded by a wall-clock deadline: waits until `condition` holds.
@MainActor
private func eventually(_ condition: @MainActor () -> Bool) async -> Bool {
    await waitUntil { condition() }
}

/// For a NEGATIVE assertion ("this never happens"): there is nothing to poll
/// for, so it yields a bounded number of times to give pending work every
/// reasonable chance to run, then reports `condition`.
@MainActor
private func holdsAfterDrain(_ condition: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<10_000 {
        if condition() { return true }
        await Task.yield()
    }
    return condition()
}

@Suite("agent_configure in the app")
@MainActor
struct CanvasAgentConfigureAppTests {
    @Test("Allow: Claude changes model and effort in place and the readback confirms it")
    func inPlaceConfirmed() async throws {
        let fixture = try await ConfigureFixture()
        fixture.board.setAgentControlMode(.allow)
        fixture.fake.answer = FakeAgentTerminal.claudeAnswers
        let response = try await fixture.handle(["model": "sonnet", "effort": "low"])
        #expect(response.error == nil)
        #expect(fixture.fake.typed == ["/model sonnet", "/effort low"])
        let result = try #require(response.toolResult)
        #expect(result.strategy == "in_place")
        #expect(result.confirmed == true)
        let readback = try #require(result.readback)
        #expect(readback.contains("Set model to sonnet"))
        #expect(!readback.contains("/model"))
        #expect(readback.count <= 200)
    }

    @Test("No answer in the terminal: not confirmed, said so, and nothing typed again")
    func inPlaceNotConfirmed() async throws {
        let fixture = try await ConfigureFixture()
        fixture.board.setAgentControlMode(.allow)
        let response = try await fixture.handle(["model": "opus"])
        let result = try #require(response.toolResult)
        #expect(result.confirmed == false)
        #expect(result.message?.contains("did not show it") == true)
        #expect(fixture.fake.typed == ["/model opus"])
    }

    @Test("A caller that did not create the terminal: the user decides, also in Allow")
    func nonCreatorAsks() async throws {
        let fixture = try await ConfigureFixture()
        fixture.board.setAgentControlMode(.allow)
        fixture.fake.answer = FakeAgentTerminal.claudeAnswers
        let boardID = fixture.board.id
        for choice in [CanvasAgentApprovalChoice.deny, .once] {
            let task = Task { try await fixture.handle(["model": "sonnet"], caller: UUID()) }
            #expect(await eventually { !CanvasAgentCenter.shared.approvals(for: boardID).isEmpty })
            let approval = try #require(CanvasAgentCenter.shared.approvals(for: boardID).first)
            #expect(!approval.allowsAlways)
            #expect(approval.summary.contains { $0.contains("Build") })
            #expect(fixture.fake.typed.isEmpty)
            CanvasAgentCenter.shared.decide(approval.id, choice)
            let response = try await task.value
            #expect((response.error == nil) == (choice == .once))
        }
        #expect(fixture.fake.typed == ["/model sonnet"])
        fixture.board.setAgentControlMode(.off)
        #expect(
            try await fixture.handle(["model": "opus"], caller: UUID()).error
                == CanvasAgentPolicy.offMessage)
    }

    @Test("Agent control Off denies the change")
    func offDenies() async throws {
        let fixture = try await ConfigureFixture()
        fixture.board.setAgentControlMode(.off)
        let response = try await fixture.handle(["model": "sonnet"])
        #expect(response.error == CanvasAgentPolicy.offMessage)
        #expect(fixture.fake.typed.isEmpty)
    }

    @Test("A mid-turn agent gives agent_busy and nothing is typed")
    func busyIsRefused() async throws {
        let fixture = try await ConfigureFixture()
        fixture.board.setAgentControlMode(.allow)
        fixture.fake.state = .working
        let response = try await fixture.handle(["model": "sonnet"])
        #expect(response.error?.hasPrefix("agent_busy") == true)
        #expect(response.error?.contains("queue") == true)
        fixture.fake.state = .waitingForPermission
        let waiting = try await fixture.handle(["model": "sonnet"])
        #expect(waiting.error?.hasPrefix("agent_busy") == true)
        #expect(fixture.fake.typed.isEmpty)
    }

    @Test("Without hooks, recent output counts as busy and queue is refused")
    func busyWithoutHooks() async throws {
        let fixture = try await ConfigureFixture()
        fixture.board.setAgentControlMode(.allow)
        fixture.fake.state = nil
        fixture.fake.secondsSinceOutput = 0.5
        let response = try await fixture.handle(["model": "sonnet", "queue": true])
        #expect(response.error?.hasPrefix("agent_busy") == true)
        #expect(response.error?.contains("hooks") == true)
        #expect(fixture.fake.typed.isEmpty)
    }

    @Test("A queued change runs when the agent's turn ends")
    func queuedRunsOnFinish() async throws {
        let fixture = try await ConfigureFixture()
        fixture.board.setAgentControlMode(.allow)
        fixture.fake.state = .working
        fixture.fake.answer = FakeAgentTerminal.claudeAnswers
        let response = try await fixture.handle(["model": "sonnet", "queue": true])
        #expect(response.error == nil)
        #expect(response.toolResult?.strategy == "queued")
        #expect(fixture.fake.typed.isEmpty)
        #expect(CanvasAgentConfigureQueue.shared.isPending(fixture.card.id))
        // A permission prompt is not the end of the turn.
        fixture.fake.state = .waitingForPermission
        #expect(await holdsAfterDrain { !fixture.fake.typed.isEmpty } == false)
        fixture.fake.state = .finished
        #expect(await eventually { fixture.fake.typed == ["/model sonnet"] })
        #expect(!CanvasAgentConfigureQueue.shared.isPending(fixture.card.id))
        #expect(
            await eventually {
                CanvasAgentCenter.shared.log(for: fixture.board.id).last?.outcome.contains(
                    "confirmed") == true
            })
    }

    @Test("A queued change is dropped when the agent stops")
    func queuedDroppedOnEnd() async throws {
        let fixture = try await ConfigureFixture()
        fixture.board.setAgentControlMode(.allow)
        fixture.fake.state = .working
        _ = try await fixture.handle(["model": "sonnet", "queue": true])
        fixture.fake.state = .ended
        #expect(await eventually { !CanvasAgentConfigureQueue.shared.isPending(fixture.card.id) })
        #expect(fixture.fake.typed.isEmpty)
    }

    @Test("A Claude mode change in place is unsupported and names the resume rung")
    func claudeModeInPlace() async throws {
        let fixture = try await ConfigureFixture()
        fixture.board.setAgentControlMode(.allow)
        let response = try await fixture.handle(["mode": "plan", "strategy": "in_place"])
        #expect(response.error?.hasPrefix("unsupported_in_place") == true)
        #expect(response.error?.contains("resume") == true)
    }

    @Test("A shell in front without hooks is not an agent")
    func shellInFrontRefused() async throws {
        let fixture = try await ConfigureFixture()
        fixture.board.setAgentControlMode(.allow)
        fixture.fake.state = nil
        fixture.fake.front = nil
        let response = try await fixture.handle(["model": "sonnet"])
        #expect(response.error?.hasPrefix("agent_not_running") == true)
        #expect(fixture.fake.typed.isEmpty)
    }
}

// MARK: The speed of Codex

@Suite("agent_configure and the Codex speed")
@MainActor
struct CodexSpeedConfigureTests {
    private static let resume = "codex resume s-1"
    private let speeds = CodexSpeedStore(catalog: ModelPickerSpeedTests.catalog)

    /// A Codex node in Allow whose session file says `tier`. A resume always
    /// asks, so the test runs the approved call.
    private func perform(
        _ arguments: [String: Any], from tier: String, to new: String? = nil
    ) async throws -> (CanvasBridgeResponse, [String]) {
        let fixture = try await ConfigureFixture(title: "Tests", agent: "codex")
        let file = FileManager.default.temporaryDirectory.appending(
            path: "rafu-speed-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        let fake = fixture.fake
        fake.write(tier, to: file)
        fake.actsAsCodex(writing: new)
        let call = try fixture.call(arguments)
        let override: @MainActor @Sendable (CanvasCard) -> CanvasAgentConfigureTerminal? = { _ in
            fake.terminal
        }
        let response = await CodexSpeedStore.$override.withValue(speeds) {
            await CanvasAgentConfigureRunner.$terminalOverride.withValue(override) {
                await CanvasAgentActions.perform(call, caller: fixture.caller())
            }
        }
        return (response, fake.typed)
    }

    @Test("A new line of the session file confirms the speed, and an old one does not")
    func confirmed() async throws {
        let (done, typed) = try await perform(
            ["speed": "fast"], from: "default", to: "priority")
        #expect(typed == ["/quit", Self.resume + #" -c 'service_tier="fast"'"#])
        #expect(done.toolResult?.confirmed == true)
        #expect(done.toolResult?.message?.contains("session file shows") == true)
        let (old, _) = try await perform(["speed": "fast"], from: "priority")
        #expect(old.toolResult?.confirmed == false)
        // Codex went back to normal speed by itself.
        let (other, _) = try await perform(["speed": "fast"], from: "default", to: "default")
        #expect(other.toolResult?.confirmed == false)
    }

    @Test("Another change keeps a Fast conversation fast, when the model has Fast")
    func keepsSpeed() async throws {
        let effort = #" -c 'model_reasoning_effort="low"'"#
        let (_, fast) = try await perform(["effort": "low"], from: "priority")
        #expect(fast.contains(Self.resume + effort + #" -c 'service_tier="fast"'"#))
        let (_, normal) = try await perform(["effort": "low"], from: "default")
        #expect(normal.contains(Self.resume + effort))
        let (_, slow) = try await perform(["model": "m-slow"], from: "priority")
        #expect(slow.contains(Self.resume + #" -c 'model="m-slow"'"#))
    }

    @Test("A refused speed asks nothing and types nothing")
    func refused() async throws {
        let codex = try await ConfigureFixture(title: "Tests", agent: "codex")
        codex.board.setAgentControlMode(.allow)
        codex.fake.actsAsCodex()
        let claude = try await ConfigureFixture()
        claude.board.setAgentControlMode(.allow)
        try await CodexSpeedStore.$override.withValue(speeds) {
            let ultra = try await codex.handle(["model": "m-fast", "speed": "ultrafast"])
            #expect(ultra.error?.contains("silently use normal speed") == true)
            let slow = try await codex.handle(["model": "m-slow", "speed": "fast"])
            #expect(slow.error?.contains("no Fast speed") == true)
            let other = try await claude.handle(["speed": "fast"])
            #expect(other.error?.contains("Only Codex has a speed setting") == true)
            var create = try CanvasAgentToolCall.parse(
                tool: "terminal_create", arguments: ["agent": "codex", "speed": "ultrafast"])
            create.model = "m-fast"
            let count = codex.board.cards.count
            let made = await CanvasAgentActions.handle(create, caller: codex.caller())
            #expect(made.error?.contains("silently use normal speed") == true)
            #expect(codex.board.cards.count == count)
        }
        #expect(codex.fake.typed.isEmpty && claude.fake.typed.isEmpty)
    }

    @Test("Spoken words for a speed")
    func spoken() {
        for (word, token) in [
            ("Turbo", "fast"), ("fast mode", "fast"), ("Ultra fast", "ultrafast"),
            ("ultra_fast", "ultrafast"), ("normal", "default"), ("fast", "fast"),
        ] {
            let cleaned = VoiceToolExecutor.cleanedArguments(["speed": word], workspaceRoot: nil)
            #expect(cleaned["speed"] as? String == token)
        }
    }
}

// MARK: The user, in the chat

@Suite("Model and effort from the chat")
@MainActor
struct ChatAgentSettingsActionsTests {
    private let store = ChatAgentSettingsStore()

    private func actions(
        _ fixture: ConfigureFixture, cli: ConductorCLIID = .claudeCode,
        settings: ChatAgentSettings? = nil, isRunning: Bool = true
    ) -> ChatAgentSettingsActions {
        ChatAgentSettingsActions(
            agent: ChatAgentEntry(
                cardID: fixture.card.id, controllerID: nil, name: "Build", mention: "@build",
                cli: cli, program: AgentHookProvider(cli: cli).map(ChatProgram.init), status: nil,
                startedBy: .agent(name: "Lead"), runState: isRunning ? .running : .stopped,
                startedProgram: cli, isAgentSeen: true),
            settings: settings, board: fixture.board, session: fixture.session, store: store)
    }

    /// A child task keeps the fake terminal too.
    private func withFake<Result>(
        _ fixture: ConfigureFixture, _ body: @MainActor () async throws -> Result
    ) async rethrows -> Result {
        let fake = fixture.fake
        let override: @MainActor @Sendable (CanvasCard) -> CanvasAgentConfigureTerminal? = { _ in
            fake.terminal
        }
        return try await CanvasAgentConfigureRunner.$terminalOverride.withValue(override) {
            try await body()
        }
    }

    @Test("The user changes an agent that another agent started, also with Agent control Off")
    func inPlace() async throws {
        let fixture = try await ConfigureFixture()
        fixture.board.setAgentControlMode(.off)
        fixture.fake.answer = FakeAgentTerminal.claudeAnswers
        let opus = ChatAgentSettings(program: .claudeCode, model: "claude-opus-5-6")
        await withFake(fixture) {
            let actions = actions(fixture, settings: opus)
            #expect(actions.availability() == .ready)
            #expect(actions.choose(model: "sonnet") == .done)
            #expect(await eventually { store.change(for: fixture.card.id) == nil })
        }
        #expect(fixture.fake.typed == ["/model sonnet"])
        let notice = store.notice(for: fixture.card.id, settings: opus)
        #expect(notice?.isProblem == false)
        #expect(notice?.text.contains("Build changed to Sonnet") == true)
        // The next answer has the new model, so the notice is old.
        let sonnet = ChatAgentSettings(program: .claudeCode, model: "claude-sonnet-5-6")
        #expect(store.notice(for: fixture.card.id, settings: sonnet) == nil)
    }

    @Test("Two choices while the agent works are one change, and Off does not drop it")
    func queued() async throws {
        let fixture = try await ConfigureFixture()
        fixture.fake.state = .working
        fixture.fake.answer = FakeAgentTerminal.claudeAnswers
        await withFake(fixture) {
            let actions = actions(fixture)
            #expect(actions.availability() == .atTurnEnd)
            #expect(actions.choose(model: "sonnet") == .done)
            #expect(await eventually { store.change(for: fixture.card.id)?.isWaiting == true })
            #expect(actions.choose(effort: "low") == .done)
            #expect(
                await eventually {
                    let change = store.change(for: fixture.card.id)
                    return change?.isWaiting == true && change?.title == "Sonnet · Low"
                })
            #expect(store.notice(for: fixture.card.id, settings: nil) == nil)
            fixture.board.setAgentControlMode(.off)
            fixture.fake.state = .finished
            #expect(await eventually { store.change(for: fixture.card.id) == nil })
        }
        #expect(fixture.fake.typed == ["/model sonnet", "/effort low"])
    }

    @Test("Cancel takes back a change that waits")
    func cancel() async throws {
        let fixture = try await ConfigureFixture()
        fixture.fake.state = .working
        await withFake(fixture) {
            let actions = actions(fixture)
            #expect(actions.choose(model: "opus") == .done)
            #expect(await eventually { store.change(for: fixture.card.id)?.isWaiting == true })
            actions.cancel()
        }
        #expect(store.change(for: fixture.card.id) == nil)
        #expect(!CanvasAgentConfigureQueue.shared.isPending(fixture.card.id))
        #expect(store.notice(for: fixture.card.id, settings: nil) == nil)
    }

    @Test("A change that waits is dropped with a reason when the agent stops")
    func dropped() async throws {
        let fixture = try await ConfigureFixture()
        fixture.fake.state = .working
        await withFake(fixture) {
            _ = actions(fixture).choose(model: "opus")
            #expect(await eventually { store.change(for: fixture.card.id)?.isWaiting == true })
            fixture.fake.state = .ended
            #expect(await eventually { store.change(for: fixture.card.id) == nil })
        }
        #expect(store.notice(for: fixture.card.id, settings: nil)?.isProblem == true)
        #expect(fixture.fake.typed.isEmpty)
    }

    @Test("A change of Codex asks first, and types nothing before the answer")
    func codexConfirms() async throws {
        let fixture = try await ConfigureFixture(title: "Tests", agent: "codex")
        fixture.fake.front = .codex
        fixture.board.markFullAccess(fixture.card.id)
        await withFake(fixture) {
            let actions = actions(fixture, cli: .codex)
            guard case .needsConfirmation(let question) = actions.choose(effort: "low") else {
                Issue.record("Expected a question")
                return
            }
            #expect(question.title == "Restart Build?")
            #expect(question.message.contains("Low effort"))
            #expect(question.message.contains(CanvasAgentFullAccess.keepsFullAccessLine))
            #expect(store.change(for: fixture.card.id) == nil)
            #expect(fixture.fake.typed.isEmpty)
            actions.apply(question.request)
            #expect(await eventually { store.change(for: fixture.card.id) == nil })
        }
        // This fake does not quit, so the resume line is not typed.
        #expect(fixture.fake.typed == ["/quit"])
        #expect(store.notice(for: fixture.card.id, settings: nil)?.isProblem == true)
    }

    @Test("The speed joins a choice for the next start, and goes with a model without it")
    func speedForNextStart() async throws {
        let fixture = try await ConfigureFixture(title: "Tests", agent: "codex")
        await CodexSpeedStore.$override.withValue(
            CodexSpeedStore(catalog: ModelPickerSpeedTests.catalog)
        ) {
            await withFake(fixture) {
                let actions = actions(fixture, cli: .codex, isRunning: false)
                #expect(actions.choose(model: "m-fast") == .done)
                #expect(actions.choose(speed: .fast) == .done)
                #expect(actions.nextStart == .init(model: "m-fast", speed: .fast))
                #expect(actions.choose(speed: .ultrafast) == .refused)
                #expect(actions.nextStart?.speed == .fast)
                #expect(actions.choose(model: "m-slow") == .done)
                #expect(actions.nextStart == .init(model: "m-slow"))
            }
        }
    }

    @Test("Another program in the terminal gets nothing")
    func otherProgram() async throws {
        let fixture = try await ConfigureFixture()
        fixture.fake.front = .codex
        await withFake(fixture) {
            let actions = actions(fixture)
            #expect(actions.choose(model: "opus") == .refused)
            actions.apply(.init(model: "opus"))
        }
        #expect(fixture.fake.typed.isEmpty)
    }

    @Test("The menu is off with a reason")
    func blocked() async throws {
        let fixture = try await ConfigureFixture()
        func reason(_ actions: ChatAgentSettingsActions) -> (text: String, isBrief: Bool)? {
            if case .blocked(let text, let isBrief) = actions.availability() {
                return (text, isBrief)
            }
            return nil
        }
        await withFake(fixture) {
            #expect(
                reason(actions(fixture, cli: .grokBuild))?.text
                    == ChatAgentSettingsActions.grokReason)
            #expect(
                reason(actions(fixture, cli: .grokBuild, isRunning: false))?.text
                    == ChatAgentSettingsActions.grokReason)
            fixture.fake.state = nil
            fixture.fake.secondsSinceOutput = 1
            let busy = reason(actions(fixture))
            #expect(busy?.isBrief == true && busy?.text.contains("activity hooks") == true)
            fixture.fake.secondsSinceOutput = 10
            fixture.fake.front = .codex
            fixture.fake.sessionID = nil
            #expect(
                reason(actions(fixture, cli: .codex))?.text.contains("conversation") == true)
        }
    }

    @Test("A stopped agent keeps one choice for its next start, and nothing is typed")
    func nextStart() async throws {
        let fixture = try await ConfigureFixture()
        let card = fixture.card.id
        try await withFake(fixture) {
            for cli in [ConductorCLIID.claudeCode, .codex, .antigravity] {
                #expect(actions(fixture, cli: cli, isRunning: false).availability() == .atNextStart)
            }
            let stopped = actions(fixture, isRunning: false)
            #expect(stopped.choose(model: "sonnet") == .done)
            #expect(stopped.choose(effort: "high") == .done)
            let choice = try #require(stopped.nextStart)
            #expect(choice == .init(model: "sonnet", effort: "high"))
            #expect(
                ChatAgentSettingsText.nextStart(
                    choice, choices: ChatAgentSettingsActions.models(for: .claudeCode))
                    == "Sonnet · High at next start")
            // Another program in the card does not get it, and a running agent
            // does not show it.
            #expect(actions(fixture, cli: .codex, isRunning: false).nextStart == nil)
            #expect(actions(fixture).nextStart == nil)
            // A start took an older choice, so this one stays.
            store.endNextStart(.init(model: "opus"), for: card)
            #expect(stopped.nextStart == choice)
            store.clearNextStart(for: card)
            #expect(stopped.nextStart == nil)

            // Antigravity quits when it does not know the model.
            let antigravity = actions(fixture, cli: .antigravity, isRunning: false)
            #expect(antigravity.choose(model: "not-a-listed-model") == .refused)
            #expect(antigravity.nextStart == nil)
            #expect(store.notice(for: card, settings: nil)?.isProblem == true)
        }
        #expect(store.change(for: card) == nil)
        #expect(fixture.fake.typed.isEmpty)
        // A start line cannot have `auto`.
        let efforts = ChatAgentSettingsActions.nextStartEfforts(for: .claudeCode)
        #expect(efforts.contains("high") && !efforts.contains("auto"))
        #expect(ChatAgentSettingsActions.nextStartEfforts(for: .antigravity).isEmpty)
    }

    @Test("A choice of a removed card is forgotten, and other boards keep theirs")
    func pruneNextStart() async throws {
        let fixture = try await ConfigureFixture()
        let (removed, other) = (CanvasCardID(), CanvasCardID())
        let request = CanvasAgentConfigureRequest(model: "opus")
        for (card, board) in [
            (fixture.card.id, fixture.board.id), (removed, fixture.board.id), (other, CanvasID()),
        ] {
            store.setNextStart(request, for: card, on: board, cli: .claudeCode)
        }
        store.prune(fixture.board)
        #expect(store.nextStart(for: fixture.card.id, cli: .claudeCode) == request)
        #expect(store.nextStart(for: removed, cli: .claudeCode) == nil)
        #expect(store.nextStart(for: other, cli: .claudeCode) == request)
    }

    @Test("Names of models, and lists for each program")
    func texts() async throws {
        #expect(ChatAgentSettingsText.modelName("claude-opus-5-6") == "Opus 5.6")
        #expect(ChatAgentSettingsText.modelName("claude-haiku-5-1-20260101") == "Haiku 5.1")
        #expect(ChatAgentSettingsText.modelName("claude-fable-5") == "Fable 5")
        #expect(ChatAgentSettingsText.modelName("gpt-6.2-sol") == "gpt-6.2-sol")
        let agent = actions(try await ConfigureFixture()).agent
        let claude = ChatAgentSettings(
            program: .claudeCode, model: "claude-opus-5-6", effort: "xhigh")
        let shown = ChatAgentSettingsText.shown(claude, agent)
        #expect(shown == "Opus 5.6 · Extra high")
        #expect(
            ChatAgentText.subtitle(agent, settings: shown)
                == "Claude Code · Opus 5.6 · Extra high · started by Lead")
        // The card ran another program before.
        #expect(
            ChatAgentSettingsText.shown(ChatAgentSettings(program: .codex, model: "a"), agent)
                == nil)
        #expect(ChatAgentSettingsActions.efforts(for: .antigravity).isEmpty)
        #expect(ChatAgentSettingsActions.efforts(for: .grokBuild).isEmpty)
        #expect(ChatAgentSettingsActions.hasMenu(.grokBuild))
        #expect(!ChatAgentSettingsActions.restarts(.claudeCode))
        #expect(ChatAgentSettingsActions.restarts(.codex))
        #expect(ChatAgentSettingsActions.restarts(.antigravity))
    }
}

// MARK: Voice

@MainActor
private struct VoiceConfigureFixture {
    let base: ConfigureFixture
    let confirm = ConfirmProbe()
    let voice: VoiceSession
    let suite = TestDefaultsSuite.name("dev.rafu.voice-configure-tests")

    init(title: String = "Build", agent: String = "claude") async throws {
        let base = try await ConfigureFixture(title: title, agent: agent)
        self.base = base
        let transport = ScriptedLiveTransport()
        let audio = FakeVoiceAudio()
        var dependencies = VoiceSession.Dependencies(
            makeTransport: { _ in transport }, openAIKey: { "test-key" },
            requestMicrophone: { true }, makeAudio: { (audio, audio) },
            preferences: VoicePreferences(suiteName: suite), costSuiteName: suite)
        let session = base.session
        let board = base.board
        dependencies.target = { VoiceTarget(session: session, board: board) }
        dependencies.workspaces = { [session] }
        dependencies.runsClock = false
        dependencies.presentConfirm = confirm.presenter
        dependencies.confirmTimeout = .seconds(30)
        voice = VoiceSession(dependencies: dependencies)
    }

    func run(_ arguments: String) async -> VoiceToolOutcome {
        let fake = base.fake
        let override: @MainActor @Sendable (CanvasCard) -> CanvasAgentConfigureTerminal? = { _ in
            fake.terminal
        }
        return await CanvasAgentConfigureRunner.$terminalOverride.withValue(override) {
            await VoiceToolExecutor.run(
                name: "agent_configure", argumentsJSON: arguments, host: voice)
        }
    }
}

@Suite("agent_configure by voice")
@MainActor
struct VoiceAgentConfigureTests {
    @Test("Ask: an in-place change shows a Confirm card; spoken model names are mapped")
    func askConfirmsInPlace() async throws {
        let fixture = try await VoiceConfigureFixture()
        defer { TestDefaultsSuite.remove(fixture.suite) }
        fixture.base.fake.answer = FakeAgentTerminal.claudeAnswers
        fixture.confirm.autoAnswer = .allowOnce
        let outcome = await fixture.run(
            #"{"node_id":"Build","model":"Claude Sonnet","effort":"Low"}"#)
        #expect(!outcome.isError)
        let request = try #require(fixture.confirm.requests.first)
        #expect(request.tool == .agentConfigure)
        #expect(!request.isDestructive)
        #expect(request.offersSessionGrant)
        #expect(request.summary.contains("Model: sonnet"))
        #expect(fixture.base.fake.typed == ["/model sonnet", "/effort low"])
        #expect(outcome.output.contains(#""strategy":"in_place""#))
        #expect(outcome.output.contains(#""confirmed":true"#))
    }

    @Test("Ask: Cancel types nothing")
    func askCancel() async throws {
        let fixture = try await VoiceConfigureFixture()
        defer { TestDefaultsSuite.remove(fixture.suite) }
        fixture.confirm.autoAnswer = .cancel
        let outcome = await fixture.run(#"{"node_id":"Build","model":"opus"}"#)
        #expect(outcome.output.contains("cancelled"))
        #expect(fixture.base.fake.typed.isEmpty)
    }

    @Test("Busy by voice is agent_busy before any Confirm card")
    func busyBeforeConfirm() async throws {
        let fixture = try await VoiceConfigureFixture()
        defer { TestDefaultsSuite.remove(fixture.suite) }
        fixture.base.fake.state = .working
        let outcome = await fixture.run(#"{"node_id":"Build","model":"opus"}"#)
        #expect(outcome.output.contains("agent_busy"))
        #expect(fixture.confirm.requests.isEmpty)
    }

    @Test("Codex resumes with -c flags behind a destructive Confirm, even in Allow")
    func codexResume() async throws {
        let fixture = try await VoiceConfigureFixture(title: "Tests", agent: "codex")
        defer { TestDefaultsSuite.remove(fixture.suite) }
        fixture.base.board.setAgentControlMode(.allow)
        let fake = fixture.base.fake
        fake.front = .codex
        fake.sessionID = "t-1"
        fake.answer = { fake, line in
            if line == "/quit" {
                fake.front = nil
                fake.secondsSinceOutput = 5
                fake.lines.append("$ ")
            } else if line.hasPrefix("codex resume") {
                fake.front = .codex
            } else if line == "/status" {
                fake.lines.append("Model: gpt-5 (reasoning low, summaries auto)")
            }
        }
        fixture.confirm.autoAnswer = .allowOnce
        let outcome = await fixture.run(
            #"{"node_id":"Tests","model":"GPT 5","effort":"low"}"#)
        #expect(!outcome.isError, Comment(rawValue: outcome.output))
        let request = try #require(fixture.confirm.requests.first)
        #expect(request.isDestructive)
        #expect(request.restartsAgent)
        #expect(!request.offersSessionGrant)
        #expect(request.actionTitle == "Restart")
        #expect(request.title == "Restart Codex in “Tests” with the same conversation?")
        #expect(
            fake.typed == [
                "/quit", #"codex resume t-1 -c 'model="gpt-5"' -c 'model_reasoning_effort="low"'"#,
                "/status",
            ])
        #expect(outcome.output.contains(#""strategy":"resume""#))
        #expect(outcome.output.contains(#""confirmed":true"#))
    }

    @Test("A resume stops before the resume line when the agent does not quit")
    func resumeStopsWhenAgentStays() async throws {
        let fixture = try await VoiceConfigureFixture(title: "Tests", agent: "codex")
        defer { TestDefaultsSuite.remove(fixture.suite) }
        let fake = fixture.base.fake
        fake.front = .codex
        fake.sessionID = "t-1"
        fixture.confirm.autoAnswer = .allowOnce
        let outcome = await fixture.run(#"{"node_id":"Tests","model":"gpt-5"}"#)
        #expect(outcome.isError)
        #expect(outcome.output.contains("did not quit"))
        #expect(fake.typed == ["/quit"])
    }
}

@Suite("agent_configure and full access")
@MainActor
struct CanvasAgentConfigureFullAccessTests {
    /// A Codex node with a known conversation, so a resume can be planned.
    private func codexFixture() async throws -> ConfigureFixture {
        let fixture = try await ConfigureFixture(title: "Tests", agent: "codex")
        fixture.fake.front = .codex
        fixture.fake.sessionID = "t-1"
        return fixture
    }

    @Test("A change to a full-access node says in the question that full access stays")
    func questionNamesKeptFullAccess() async throws {
        let fixture = try await codexFixture()
        fixture.board.markFullAccess(fixture.card.id)
        let task = Task { try await fixture.handle(["model": "gpt-5"]) }
        let boardID = fixture.board.id
        _ = await waitUntil { !CanvasAgentCenter.shared.approvals(for: boardID).isEmpty }
        let approval = try #require(CanvasAgentCenter.shared.approvals(for: boardID).first)
        #expect(approval.summary.contains(CanvasAgentFullAccess.keepsFullAccessLine))
        CanvasAgentCenter.shared.decide(approval.id, .deny)
        _ = try await task.value
        #expect(fixture.fake.typed.isEmpty)
    }

    @Test("A queued mode full change is dropped at replay when the switch is Off")
    func queuedFullDroppedWhenSwitchOff() async throws {
        let fixture = try await codexFixture()
        fixture.board.setAgentControlMode(.allow)
        fixture.fake.state = .working
        let toggle = CanvasFullAccessPreference.TestSwitch(true)
        let boardID = fixture.board.id
        try await CanvasFullAccessPreference.$override.withValue(toggle) {
            let task = Task { try await fixture.handle(["mode": "full", "queue": true]) }
            _ = await waitUntil { !CanvasAgentCenter.shared.approvals(for: boardID).isEmpty }
            let approval = try #require(CanvasAgentCenter.shared.approvals(for: boardID).first)
            CanvasAgentCenter.shared.decide(approval.id, .once)
            let response = try await task.value
            #expect(response.toolResult?.strategy == "queued")
            toggle.isOn = false
            fixture.fake.state = .finished
            // The queue removes the entry first, then runs it in a new task.
            #expect(
                await waitUntil {
                    CanvasAgentCenter.shared.log(for: boardID).contains {
                        $0.outcome.contains("Allow Full access agents is off")
                    }
                })
        }
        #expect(!CanvasAgentConfigureQueue.shared.isPending(fixture.card.id))
        #expect(fixture.fake.typed.isEmpty)
        #expect(fixture.board.cards.first?.fullAccess == nil)
        #expect(!CanvasFullAccessTerminals.shared.hasGrant(fixture.card.id))
    }

    @Test("By voice, mode full with the switch Off is refused before any Confirm card")
    func voiceSwitchOff() async throws {
        let fixture = try await VoiceConfigureFixture(title: "Tests", agent: "codex")
        defer { TestDefaultsSuite.remove(fixture.suite) }
        fixture.base.fake.front = .codex
        fixture.base.fake.sessionID = "t-1"
        let outcome = await CanvasFullAccessPreference.$override.withValue(.init(false)) {
            await fixture.run(#"{"node_id":"Tests","mode":"full"}"#)
        }
        #expect(outcome.output.contains("full_access_off"))
        #expect(fixture.confirm.requests.isEmpty)
        #expect(fixture.base.fake.typed.isEmpty)
    }
}

@Suite("agent_configure for Antigravity")
@MainActor
struct CanvasAgentConfigureAntigravityTests {
    /// `agy` quits on `/exit`, prints its resume hint, and starts again on
    /// the typed resume line.
    private func antigravity(hint: String?) -> FakeAgentTerminal {
        let fake = FakeAgentTerminal()
        fake.state = nil
        fake.front = .agy
        fake.sessionID = nil
        fake.lines = ["Antigravity", "> "]
        fake.answer = { fake, line in
            if line == "/exit" {
                fake.front = nil
                if let hint { fake.lines.append(hint) }
                fake.lines.append("$ ")
            } else if line.hasPrefix("agy ") {
                fake.front = .agy
            }
        }
        return fake
    }

    @Test("Without a session id, the runner reads the fresh exit hint and resumes")
    func resumeFromTheExitHint() async throws {
        let fake = antigravity(hint: "Resume with: agy --conversation=abc-123")
        // An old hint with another id is already on screen; only fresh lines count.
        fake.lines.insert("agy --conversation=old-999", at: 0)
        let plan = try CanvasAgentConfigurePlan.make(
            agent: .agy, request: .init(model: "gemini-4-neon-high"), strategy: nil,
            sessionID: nil)
        let outcome = await CanvasAgentConfigureRunner.run(
            plan, request: .init(model: "gemini-4-neon-high"), terminal: fake.terminal,
            title: "Docs")
        #expect(outcome.completed)
        #expect(
            fake.typed == ["/exit", "agy --conversation=abc-123 --model gemini-4-neon-high"])
        #expect(outcome.message.contains("Antigravity in “Docs” quit"))
    }

    @Test("No exit hint: Rafu stops after the quit and says so")
    func noHintStops() async throws {
        let fake = antigravity(hint: nil)
        let plan = try CanvasAgentConfigurePlan.make(
            agent: .agy, request: .init(model: "m"), strategy: nil, sessionID: nil)
        let outcome = await CanvasAgentConfigureRunner.run(
            plan, request: .init(model: "m"), terminal: fake.terminal, title: "Docs")
        #expect(!outcome.completed)
        #expect(outcome.message == CanvasAgentConfigureRunner.exitHintMissing)
        #expect(fake.typed == ["/exit"])
    }

    @Test("Effort in place: Rafu types /effort and reads Effort set to …")
    func effortInPlace() async throws {
        let fake = antigravity(hint: nil)
        fake.answer = { fake, line in
            if line.hasPrefix("/effort ") {
                fake.lines.append("Effort set to \(line.dropFirst(8))")
            }
        }
        let plan = try CanvasAgentConfigurePlan.make(
            agent: .agy, request: .init(effort: "high"), strategy: nil, sessionID: nil)
        let outcome = await CanvasAgentConfigureRunner.run(
            plan, request: .init(effort: "high"), terminal: fake.terminal, title: "Docs")
        #expect(outcome.confirmed)
        #expect(fake.typed == ["/effort high"])
    }

    @Test(
        "A model that agy models did not list is refused before the quit; an empty list does not block"
    )
    func modelCheck() async throws {
        let fixture = try await ConfigureFixture(title: "Docs", agent: "agy")
        let fake = antigravity(hint: nil)
        let suite = TestDefaultsSuite.name("dev.rafu.agent-configure-agy-models")
        defer { TestDefaultsSuite.remove(suite) }
        let cache = ConductorDiscoveredModelCache(
            store: ConductorDiscoveredModelStore(suiteName: suite))
        let call = try fixture.call(["model": "gemini-9-unknown"])

        let empty = CanvasAgentActions.prepareConfigure(
            call, caller: fixture.caller(), terminal: fake.terminal, models: cache)
        guard case .success(let prepared) = empty else {
            Issue.record("An empty model list must not block")
            return
        }
        #expect(prepared.plan.agent == .agy)
        #expect(prepared.plan.strategy == .resume)

        cache.setModels(
            (1...8).map {
                ConductorModelChoice(
                    id: "gemini-\($0)", displayName: "Gemini \($0)", source: .discovered)
            }, for: .antigravity)
        let refused = CanvasAgentActions.prepareConfigure(
            call, caller: fixture.caller(), terminal: fake.terminal, models: cache)
        guard case .failure(let failure) = refused else {
            Issue.record("An unknown model must be refused")
            return
        }
        #expect(failure.code == "invalid_arguments")
        #expect(failure.message.contains("gemini-9-unknown"))
        #expect(failure.message.contains("gemini-6"))
        #expect(!failure.message.contains("gemini-7"))
        #expect(fake.typed.isEmpty)

        let known = CanvasAgentActions.prepareConfigure(
            try fixture.call(["model": "gemini-2"]), caller: fixture.caller(),
            terminal: fake.terminal, models: cache)
        if case .failure = known { Issue.record("A listed model must pass") }
    }
}
