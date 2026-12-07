import Foundation
import RafuCore
import Testing

@testable import RafuApp

private let start = Date(timeIntervalSince1970: 60_000)
private let shellPID: Int32 = 7_200
/// The `grok` process (the nearest `grok` ancestor of the helper).
private let agentPID: Int32 = 8_100
private let writePath =
    "/private/tmp/claude-501/s/354736071762/scratchpad/grokadv/proj/note.txt"
private let commandTitle = "Set capture-dir permissions to 700"

private func pretool(
    _ tool: String, _ input: [String: Any], session: String = "g1", at seconds: TimeInterval = 1,
    chain: [Int32] = [9_000, agentPID, shellPID, 1], agent: Int32? = agentPID
) -> AgentHookEvent {
    AgentHookEvent(
        provider: .grok, sessionID: session, hookEventName: "PreToolUse", cwd: "/proj",
        toolName: tool, ancestorProcessIDs: chain, agentProcessID: agent,
        time: start.addingTimeInterval(seconds),
        requestSummary: AgentPermissionRequestSummary.classifyGrok(
            toolName: tool, toolInput: input, truncated: false))
}

private func commandEvent(at seconds: TimeInterval = 1, session: String = "g1")
    -> AgentHookEvent
{
    pretool(
        "run_terminal_command",
        ["command": "chmod 700 capture-dir", "description": commandTitle], session: session,
        at: seconds)
}

private func writeEvent() -> AgentHookEvent {
    pretool("write", ["file_path": writePath, "content": "hi\n"])
}

private func questionEvent() -> AgentHookEvent {
    pretool(
        "ask_user_question",
        [
            "title": "Pick a colour",
            "questions": [
                [
                    "id": "q1", "prompt": "Pick a colour",
                    "options": [["id": "r", "label": "Red"], ["id": "b", "label": "Blue"]],
                ]
            ],
        ])
}

private func permission(_ message: String) -> AntigravityTerminalStatus {
    AntigravityTerminalStatus(state: .blocked, kind: .permission, message: message, app: .grok)
}

private func asking(_ message: String) -> AntigravityTerminalStatus {
    AntigravityTerminalStatus(state: .blocked, kind: .question, message: message, app: .grok)
}

private let working = AntigravityTerminalStatus(
    state: .working, message: nil, app: .grok)

@MainActor
private final class DigitLog {
    var digits: [Int] = []
}

@MainActor
private final class Harness {
    let root: URL
    let channel: AgentAnswerChannel
    let requests = AgentRequestStore()
    let terminalID = UUID()
    var runsGrok = true
    var processID: Int32? = shellPID
    var status: AntigravityStatusSnapshot?
    var lines: [String]? = nil
    var lastInput: Date?
    var clock = start.addingTimeInterval(10)
    var digits: [Int] = []
    var refusesDigit = false
    var alive: Set<Int32> = [agentPID]
    var scheduled: [(Duration, @MainActor () -> Void)] = []
    var extra: [GrokRequestCoordinator.Terminal] = []
    var coordinator: GrokRequestCoordinator!

    init() {
        root = FileManager.default.temporaryDirectory
            .appending(path: "rafu-grok-answers-\(UUID().uuidString)", directoryHint: .isDirectory)
        channel = AgentAnswerChannel(
            directory: AgentTrackingPaths.grokAnswersDirectory(
                forSpool: root.appending(path: "AgentTracking/spool", directoryHint: .isDirectory)))
        coordinator = GrokRequestCoordinator(
            channel: channel, requests: requests,
            terminals: { [unowned self] in
                [
                    GrokRequestCoordinator.Terminal(
                        candidate: AgentTerminalCandidate(
                            id: terminalID, processID: processID, cwd: "/proj", provider: .grok),
                        runsGrok: runsGrok, status: status, lastInput: lastInput,
                        readScreen: { [unowned self] in lines },
                        sendDigit: { [unowned self] digit in
                            guard !refusesDigit else { return false }
                            digits.append(digit)
                            return true
                        })
                ] + extra
            },
            isProcessAlive: { [unowned self] in alive.contains($0) },
            now: { [unowned self] in clock },
            schedule: { [unowned self] delay, work in scheduled.append((delay, work)) })
    }

    func tearDown() {
        coordinator.stop()
        try? FileManager.default.removeItem(at: root)
    }

    func report(_ value: AntigravityTerminalStatus, at seconds: TimeInterval = 2) {
        status = AntigravityStatusSnapshot(
            status: value, sequence: (status?.sequence ?? 0) + 1,
            receivedAt: start.addingTimeInterval(seconds))
        coordinator.statusChanged(controllerID: terminalID)
    }

    /// Runs every scheduled look whose delay is below `limit`.
    func runScheduled(below limit: Duration = .seconds(1)) {
        let due = scheduled.filter { $0.0 < limit }
        scheduled.removeAll { $0.0 < limit }
        for (_, work) in due { work() }
    }

    func runWatchdog() {
        let due = scheduled.filter { $0.0 == GrokRequestCoordinator.watchdogDelay }
        scheduled.removeAll { $0.0 == GrokRequestCoordinator.watchdogDelay }
        for (_, work) in due { work() }
    }

    var current: CanvasAgentRequest? { requests.current(for: terminalID) }

    func open(
        _ event: AgentHookEvent = commandEvent(),
        status value: AntigravityTerminalStatus = permission(commandTitle),
        screen: [String] = GrokAnswerScreens.dPerm1
    ) {
        coordinator.setWatching(true)
        coordinator.handle([event])
        lines = screen
        report(value)
        runScheduled()
    }

    func choose(_ decision: CanvasAgentRequestDecision) {
        guard let key = current?.key else { return }
        _ = requests.choose(controllerID: terminalID, key: key, decision: decision)
        coordinator.reconcile()
    }
}

@MainActor
@Suite("Grok Build request coordinator")
struct GrokRequestCoordinatorTests {
    // MARK: Opening

    @Test("A command: Run and Deny and stop only; Run types the digit read from the screen")
    func commandRun() throws {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.open()
        let request = try #require(harness.current)
        #expect(request.kind == .command)
        #expect(request.command == "chmod 700 capture-dir")
        #expect(request.reason == commandTitle)
        #expect(request.options.map(\.label) == ["Run", "Deny and stop"])
        #expect(request.persistChoices.isEmpty)
        #expect(!request.permits(.decline))
        harness.choose(.accept)
        // "Yes, proceed" is 3 in this dialog; 1 is "Always allow".
        #expect(harness.digits == [3])
        #expect(harness.current == nil)
    }

    @Test("Deny and stop types the deny digit")
    func commandDeny() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.open()
        harness.choose(.cancel)
        #expect(harness.digits == [4])
    }

    @Test("The long command of e-perm-long: Run is 2")
    func longCommand() {
        let harness = Harness()
        defer { harness.tearDown() }
        let command =
            "chmod 755 capture-dir && echo a-long-marker-to-make-this-command-wrap-over-more-than-one-row-of-the-dialog-box-at-eighty-columns"
        harness.open(
            pretool(
                "run_terminal_command",
                ["command": command, "description": "chmod capture-dir and echo marker"]),
            status: permission("chmod capture-dir and echo marker"),
            screen: GrokAnswerScreens.ePermLong)
        #expect(harness.current?.command == command)
        harness.choose(.accept)
        #expect(harness.digits == [2])
    }

    @Test("A whole-file write: Allow and Deny and stop; Allow types 3, never the session row")
    func fileWrite() throws {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.open(
            writeEvent(), status: permission("Allow Edit to \(writePath)?"),
            screen: GrokAnswerScreens.dPerm2)
        let request = try #require(harness.current)
        #expect(request.kind == .fileChange)
        #expect(request.fileChanges.first?.body == "hi\n")
        #expect(request.options.map(\.label) == ["Allow", "Deny and stop"])
        harness.choose(.accept)
        #expect(harness.digits == [3])
    }

    @Test("A single-choice question: the label's digit")
    func question() throws {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.open(
            questionEvent(), status: asking("Pick a colour"),
            screen: GrokAnswerScreens.cQuestion)
        let request = try #require(harness.current)
        #expect(request.kind == .userInput)
        #expect(request.questions.first?.choices.map(\.label) == ["Red", "Blue"])
        #expect(request.questions.first?.allowsFreeText == false)
        #expect(!request.permits(.answers(["q1": QuestionAnswer(text: "Green")])))
        harness.choose(.answers(labels: ["q1": "Blue"]))
        #expect(harness.digits == [2])
    }

    @Test("A tool server tool: a notice with the status message, no key")
    func toolServerNotice() throws {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.open(
            pretool("probe__receive_messages", ["tool_input": [:]]),
            status: permission("Allow (Probe) Receive Messages?"),
            screen: GrokAnswerScreens.ePermMcp)
        let notice = try #require(harness.current)
        #expect(notice.kind == .notice)
        #expect(notice.text == "Allow (Probe) Receive Messages?")
        #expect(notice.options.isEmpty)
        #expect(harness.digits.isEmpty)
    }

    @Test("No message: the fixed notice text")
    func fallbackNotice() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.open(
            status: AntigravityTerminalStatus(state: .blocked, kind: .permission, app: .grok))
        #expect(harness.current?.text == "Grok Build asks for permission.")
    }

    @Test("Eight looks, then the notice stays; a late hook upgrades it within the looks")
    func looks() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.coordinator.setWatching(true)
        harness.lines = GrokAnswerScreens.dPerm1
        harness.report(permission(commandTitle))
        harness.runScheduled()
        #expect(harness.current?.kind == .notice)
        harness.coordinator.handle([commandEvent()])
        #expect(harness.current?.kind == .command)

        let late = Harness()
        defer { late.tearDown() }
        late.coordinator.setWatching(true)
        late.lines = GrokAnswerScreens.dPerm1
        late.report(permission(commandTitle))
        for _ in 0..<12 { late.runScheduled() }
        #expect(late.scheduled.isEmpty)
        #expect(late.coordinator.book.entry(for: late.terminalID)?.phase == .notice(attempts: 8))
    }

    @Test("Not watching, or not grok in front: nothing opens")
    func notWatching() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.coordinator.handle([commandEvent()])
        harness.lines = GrokAnswerScreens.dPerm1
        harness.report(permission(commandTitle))
        harness.runScheduled()
        #expect(harness.current == nil)

        let other = Harness()
        defer { other.tearDown() }
        other.runsGrok = false
        other.open()
        #expect(other.current == nil)
    }

    @Test("A status that ends the question closes the row")
    func questionEnds() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.open()
        #expect(harness.current != nil)
        harness.report(working, at: 3)
        #expect(harness.current == nil)
    }

    @Test("An event from before the last question ended is not used")
    func oldEvent() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.coordinator.setWatching(true)
        harness.report(permission("Earlier"), at: 0.5)
        harness.report(working, at: 1.5)
        // The event at 1 s belongs to the earlier question.
        harness.coordinator.handle([commandEvent(at: 1)])
        harness.lines = GrokAnswerScreens.dPerm1
        harness.report(permission(commandTitle), at: 2)
        harness.runScheduled()
        #expect(harness.current?.kind == .notice)
    }

    @Test("Working reports after the hook event do not hide it")
    func workingAfterEvent() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.coordinator.setWatching(true)
        harness.report(working, at: 0.5)
        harness.coordinator.handle([commandEvent(at: 1)])
        harness.report(working, at: 1.5)
        harness.lines = GrokAnswerScreens.dPerm1
        harness.report(permission(commandTitle), at: 2)
        harness.runScheduled()
        #expect(harness.current?.kind == .command)
    }

    // MARK: The key

    @Test("The status changed before the answer: no key")
    func statusChanged() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.open()
        let key = harness.current?.key
        harness.report(permission(commandTitle), at: 3)
        if let key {
            _ = harness.requests.choose(
                controllerID: harness.terminalID, key: key, decision: .accept)
        }
        harness.coordinator.reconcile()
        #expect(harness.digits.isEmpty)
    }

    @Test("Each check that fails at the answer types nothing and says so")
    func failedChecks() {
        let breakers: [(String, @MainActor (Harness) -> Void)] = [
            ("screen gone", { $0.lines = nil }),
            ("another screen", { $0.lines = GrokAnswerScreens.cFinal }),
            ("another dialog", { $0.lines = GrokAnswerScreens.dPerm2 }),
            ("grok not in front", { $0.runsGrok = false }),
            ("agent process gone", { $0.alive = [] }),
            ("terminal refuses", { $0.refusesDigit = true }),
            ("newer event", { $0.coordinator.handle([commandEvent(at: 1.5)]) }),
        ]
        for (name, breaker) in breakers {
            let harness = Harness()
            defer { harness.tearDown() }
            harness.open()
            #expect(harness.current?.kind == .command, "\(name)")
            breaker(harness)
            harness.choose(.accept)
            #expect(harness.digits.isEmpty, "\(name)")
            #expect(harness.current?.text == "Could not answer. Open the terminal.", "\(name)")
        }
    }

    @Test("The watch lock released: the row closes and no key")
    func released() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.open()
        harness.coordinator.setWatching(false)
        #expect(harness.current == nil)
        harness.choose(.accept)
        #expect(harness.digits.isEmpty)
    }

    @Test("A digit moved on a fresh read: the fresh digit of the same row is typed")
    func digitFromFreshRead() throws {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.open()
        // The same dialog with the "Always allow" row gone: Yes, proceed is 2.
        let hint = try #require(GrokAnswerScreens.dPerm1.first { $0.hasPrefix("  1/5:select") })
        harness.lines = GrokAnswerScreens.dPerm1
            .filter { !$0.contains("Always allow:") }
            .map {
                $0 == hint ? hint.replacingOccurrences(of: "1/5", with: "2/4") : $0
            }
            .map {
                switch $0 {
                case "  ┃  3 (●) Yes, proceed": "  ┃  2 (●) Yes, proceed"
                case "  ┃  4 (○) No, reject (type to add feedback)":
                    "  ┃  3 (○) No, reject (type to add feedback)"
                case "  ┃  5 (○) Never allow: chmod 700": "  ┃  4 (○) Never allow: chmod 700"
                default: $0
                }
            }
        harness.choose(.accept)
        #expect(harness.digits == [2])
    }

    @Test("A key less than 1.1 s ago: the answer waits, then types once")
    func quietWait() throws {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.open()
        harness.lastInput = harness.clock.addingTimeInterval(-0.5)
        harness.choose(.accept)
        #expect(harness.digits.isEmpty)
        // The row stays while the key waits.
        #expect(harness.current?.kind == .command)
        let wait = try #require(harness.scheduled.last?.0)
        #expect(wait > .milliseconds(590) && wait < .milliseconds(610))
        harness.clock = harness.clock.addingTimeInterval(0.7)
        harness.runScheduled()
        #expect(harness.digits == [3])
        #expect(harness.current == nil)
    }

    @Test("A key during the wait: no second wait, no key, and the row says so")
    func keyDuringWait() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.open()
        harness.lastInput = harness.clock
        harness.choose(.accept)
        harness.clock = harness.clock.addingTimeInterval(1.2)
        harness.lastInput = harness.clock.addingTimeInterval(-0.2)
        harness.runScheduled(below: .seconds(2))
        #expect(harness.digits.isEmpty)
        #expect(harness.current?.text == "Could not answer. Open the terminal.")
    }

    @Test("The question ends during the wait: no key")
    func endsDuringWait() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.open()
        harness.lastInput = harness.clock
        harness.choose(.accept)
        harness.report(working, at: 3)
        harness.clock = harness.clock.addingTimeInterval(1.2)
        harness.runScheduled(below: .seconds(2))
        #expect(harness.digits.isEmpty)
        #expect(harness.current == nil)
    }

    @Test("Watchdog: the same status 2 s later says so once; a new status says nothing")
    func watchdog() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.open()
        harness.choose(.accept)
        harness.runWatchdog()
        #expect(harness.current?.text == "Could not answer. Open the terminal.")
        #expect(harness.digits == [3])

        let moved = Harness()
        defer { moved.tearDown() }
        moved.open()
        moved.choose(.accept)
        moved.report(working, at: 3)
        moved.runWatchdog()
        #expect(moved.current == nil)
        #expect(moved.digits == [3])
    }

    @Test("Two terminals: each gets its own row and its own key")
    func twoTerminals() throws {
        let harness = Harness()
        defer { harness.tearDown() }
        let otherID = UUID()
        let otherDigits = DigitLog()
        let otherStatus = AntigravityStatusSnapshot(
            status: asking("Pick a colour"), sequence: 1, receivedAt: start.addingTimeInterval(2))
        harness.extra = [
            GrokRequestCoordinator.Terminal(
                candidate: AgentTerminalCandidate(
                    id: otherID, processID: 7_300, cwd: "/other", provider: .grok),
                runsGrok: true, status: otherStatus, lastInput: nil,
                readScreen: { GrokAnswerScreens.cQuestion },
                sendDigit: { digit in
                    otherDigits.digits.append(digit)
                    return true
                })
        ]
        harness.coordinator.handle([
            pretool(
                "ask_user_question",
                [
                    "questions": [
                        [
                            "id": "q1", "prompt": "Pick a colour",
                            "options": [
                                ["id": "r", "label": "Red"], ["id": "b", "label": "Blue"],
                            ],
                        ]
                    ]
                ], session: "g2", chain: [9_100, 8_200, 7_300, 1], agent: agentPID)
        ])
        harness.open()
        harness.coordinator.statusChanged(controllerID: otherID)
        harness.runScheduled()
        let other = try #require(harness.requests.current(for: otherID))
        #expect(other.kind == .userInput)
        #expect(harness.current?.kind == .command)
        _ = harness.requests.choose(
            controllerID: otherID, key: other.key, decision: .answers(labels: ["q1": "Red"]))
        harness.coordinator.reconcile()
        #expect(otherDigits.digits == [1])
        #expect(harness.digits.isEmpty)
        harness.choose(.cancel)
        #expect(harness.digits == [4])
    }
}

@MainActor
@Suite("Grok Build answer setting")
struct GrokAnswerSettingTests {
    @Test("The Grok Build answer hook and switch are separate from the other agents'")
    func setupModelRecords() throws {
        let suite = TestDefaultsSuite.name("dev.rafu.tests.grok-answers-setup")
        defer { TestDefaultsSuite.remove(suite) }
        let root = FileManager.default.temporaryDirectory
            .appending(path: "rafu-grok-answer-setup-\(UUID().uuidString)/AgentTracking")
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let paths = AgentTrackingPaths(root: root)
        let store = AgentActivityStore(
            paths: paths, defaults: UserDefaults(suiteName: suite) ?? .standard,
            agentRequests: AgentRequestStore(), terminals: { [] }, antigravityTerminals: { [] },
            grokTerminals: { [] })
        defer { store.stopAnswering() }
        let model = AgentHookSetupModel(
            store: store, home: root, environment: [:], bundledHelper: nil)
        // Never the real ~/.grok: the file sits below the temporary root.
        let destination = root.appending(path: "rafu.json")
        #expect(!model.canConnectAnswers(for: .grok))
        let activity = try AgentHookConfiguration.plan(
            provider: .grok, destination: destination, existing: nil, helper: paths.helper,
            spool: paths.spool, removing: false)
        model.record(activity)
        #expect(model.canConnectAnswers(for: .grok))
        let answers = try AgentHookConfiguration.plan(
            provider: .grok, destination: destination, existing: activity.after,
            helper: paths.helper, spool: paths.spool, removing: false, scope: .answers)
        model.record(answers)
        #expect(model.answerStatus(for: .grok) == .connected)
        #expect(store.grokAnswersConnected)
        #expect(!store.antigravityAnswersConnected)
        #expect(!store.claudeAnswersConnected)
        model.setAnswersEnabled(true, for: .grok)
        #expect(store.grokAnswersEnabled)
        #expect(model.answersEnabled(for: .grok))
        #expect(!store.antigravityAnswersEnabled)
        #expect(!store.claudeAnswersEnabled)
        // The activity Disconnect also removes the answer hook.
        let disconnect = try AgentHookConfiguration.plan(
            provider: .grok, destination: destination, existing: answers.after,
            helper: paths.helper, spool: paths.spool, removing: true)
        model.record(disconnect)
        #expect(model.answerStatus(for: .grok) == .notConnected)
        #expect(!store.grokAnswersConnected)
    }

    @Test("The Setup group of Grok Build shows the answers row with its own help")
    func settingsRow() {
        #expect(AgentSetupPresentation.answersProvider(for: .grokBuild) == .grok)
        #expect(AgentSetupPresentation.answersProvider(for: .antigravity) == .agy)
        #expect(AgentSetupPresentation.answersProvider(for: .claudeCode) == .claude)
        #expect(AgentSetupPresentation.answersProvider(for: .codex) == nil)
        #expect(
            AgentSetupPresentation.answersHelp(for: .grok)
                == AgentSetupPresentation.grokAnswersHelp)
        #expect(
            AgentSetupPresentation.helpText(AgentSetupTarget.target(for: .grokBuild))
                .contains(AgentSetupPresentation.grokAnswersHelp))
        #expect(!AgentSetupPresentation.grokAnswersHelp.contains("Conductor"))
        #expect(!AgentSetupPresentation.grokAnswersHelp.contains("Canvas"))
    }

    @Test("The terminal refuses a digit for another agent, and writes nothing then")
    func terminalRefusesOtherAgent() {
        let controller = WorkspaceTerminalController(
            index: 1, startingDirectory: "/tmp",
            shell: TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true))
        controller.markRunningForTesting()
        controller.noteForeground(.agent(.antigravity))
        #expect(!controller.sendAnswerDigit(3, expecting: .grokBuild))
        controller.noteForeground(.agent(.grokBuild))
        #expect(!controller.sendAnswerDigit(3))
        #expect(!controller.sendAnswerDigit(0, expecting: .grokBuild))
        #expect(!controller.sendAnswerDigit(10, expecting: .grokBuild))
        #expect(controller.lastProgramInputDate == nil)
    }

    @Test("The review of the answer entry says what it does")
    func reviewDetail() throws {
        let root = URL(fileURLWithPath: "/tmp/rafu-review/AgentTracking")
        let paths = AgentTrackingPaths(root: root)
        let change = try AgentHookConfiguration.plan(
            provider: .grok, destination: root.appending(path: "rafu.json"), existing: nil,
            helper: paths.helper, spool: paths.spool, removing: false, scope: .answers)
        #expect(
            AgentHookReviewSheet.detail(change).contains(AgentHookReviewSheet.grokAnswersDetail))
    }
}
