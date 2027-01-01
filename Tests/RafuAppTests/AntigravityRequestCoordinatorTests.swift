import Foundation
import RafuCore
import Testing

@testable import RafuApp

private let start = Date(timeIntervalSince1970: 50_000)
private let shellPID: Int32 = 7_100
/// The `agy` process (the nearest `agy` ancestor of the helper).
private let agentPID: Int32 = 8_000

/// The captured `agy` 1.5.20 command dialog (see
/// `AntigravityPermissionDialogTests`) for `command`.
private func screen(_ command: String, prefix: String? = nil) -> [String] {
    let prefix = prefix ?? String(command.split(separator: " ").first ?? "")
    return [
        "Command",
        "────────────────────────",
        "Requesting permission for:",
        "  \(command)",
        "Run this command?",
        "> 1. Yes, run command",
        "  2. Yes, and always allow in this conversation for commands that start with '\(prefix)'",
        "  3. Yes, and always allow for commands that start with '\(prefix)' (Persist to settings.json)",
        "  4. No, cancel",
        "",
        "  ↑/↓ Navigate · tab Amend · ctrl+g edit/expand command",
        "  esc to cancel",
        "",
    ]
}

/// An answer-mode `PreToolUse` as the helper writes it, with the process
/// chain through the terminal's shell.
private func preToolUse(
    _ command: String, session: String = "c1", at seconds: TimeInterval = 1,
    chain: [Int32] = [9_000, agentPID, shellPID, 1], agent: Int32? = agentPID
) -> AgentHookEvent {
    AgentHookEvent(
        provider: .agy, sessionID: session, hookEventName: "PreToolUse", cwd: "/repo",
        toolName: "run_command", ancestorProcessIDs: chain, agentProcessID: agent,
        time: start.addingTimeInterval(seconds),
        requestSummary: AgentPermissionRequestSummary.classifyAntigravity(
            toolName: "run_command", arguments: ["CommandLine": command]))
}

private func approve(_ command: String) -> AntigravityTerminalStatus {
    AntigravityTerminalStatus(
        state: .blocked, kind: .permission, message: "Approve Bash: \(command)")
}

extension AntigravityRequestCoordinator {
    /// The form with the answer hook.
    fileprivate func setWatching(_ watching: Bool) {
        setAnswers(enabled: watching, hookConnected: watching, hookWatching: watching)
    }

    /// The form with no answer hook.
    fileprivate func setSwitchOnly(_ enabled: Bool) {
        setAnswers(enabled: enabled, hookConnected: false, hookWatching: false)
    }
}

@MainActor
private final class Harness {
    let root: URL
    let channel: AgentAnswerChannel
    let requests = AgentRequestStore()
    let terminalID = UUID()
    var runsAntigravity = true
    var isInFront = true
    var processID: Int32? = shellPID
    var status: AntigravityStatusSnapshot?
    var lines: [String]? = nil
    var digits: [Int] = []
    var refusesDigit = false
    var alive: Set<Int32> = [agentPID]
    var scheduled: [(Duration, @MainActor () -> Void)] = []
    var coordinator: AntigravityRequestCoordinator!

    init(allowsTwoSignals: Bool = true) {
        root = FileManager.default.temporaryDirectory
            .appending(path: "rafu-agy-answers-\(UUID().uuidString)", directoryHint: .isDirectory)
        channel = AgentAnswerChannel(
            directory: AgentTrackingPaths.antigravityAnswersDirectory(
                forSpool: root.appending(path: "AgentTracking/spool", directoryHint: .isDirectory)))
        coordinator = AntigravityRequestCoordinator(
            channel: channel, requests: requests,
            terminals: { [unowned self] in
                [
                    AntigravityRequestCoordinator.Terminal(
                        candidate: AgentTerminalCandidate(
                            id: terminalID, processID: processID, cwd: "/repo", provider: .agy),
                        runsAntigravity: runsAntigravity,
                        isAntigravityInFront: { [unowned self] in isInFront }, status: status,
                        readScreen: { [unowned self] in lines },
                        sendDigit: { [unowned self] digit in
                            guard !refusesDigit else { return false }
                            digits.append(digit)
                            return true
                        })
                ]
            },
            isProcessAlive: { [unowned self] in alive.contains($0) },
            allowsTwoSignals: allowsTwoSignals,
            schedule: { [unowned self] delay, work in scheduled.append((delay, work)) })
    }

    func tearDown() {
        coordinator.stop()
        try? FileManager.default.removeItem(at: root)
    }

    /// One status report, as the terminal accepts it.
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
        let due = scheduled.filter { $0.0 == AntigravityRequestCoordinator.watchdogDelay }
        scheduled.removeAll { $0.0 == AntigravityRequestCoordinator.watchdogDelay }
        for (_, work) in due { work() }
    }

    var current: CanvasAgentRequest? { requests.current(for: terminalID) }

    /// Opens an answerable request for `command` the usual way: hook event,
    /// then the status, then the drawn dialog.
    func openAnswerable(_ command: String = "mkdir capture-dir") {
        coordinator.setWatching(true)
        coordinator.handle([preToolUse(command)])
        lines = screen(command)
        report(approve(command))
        runScheduled()
    }

    /// The same with no hook: only the status and the drawn dialog.
    func openWithoutHook(_ command: String = "mkdir capture-dir", lines: [String]? = nil) {
        coordinator.setSwitchOnly(true)
        self.lines = lines ?? screen(command)
        report(approve(command))
        runScheduled()
    }

    func choose(_ decision: CanvasAgentRequestDecision) {
        guard let key = current?.key else { return }
        _ = requests.choose(controllerID: terminalID, key: key, decision: decision)
        coordinator.reconcile()
    }
}

@MainActor
@Suite("Antigravity request coordinator")
struct AntigravityRequestCoordinatorTests {
    @Test("All three agree: Allow and Deny only, and accept types exactly one 1")
    func acceptTypesOne() throws {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.openAnswerable()
        let request = try #require(harness.current)
        #expect(request.kind == .command)
        #expect(request.command == "mkdir capture-dir")
        #expect(!request.terminalOnly)
        #expect(request.options.map(\.label) == ["Run", "Deny"])
        // The conversation row is modelled, but the policy hides it; the
        // persist row is never a choice.
        #expect(request.persistChoices.map(\.kind) == [.session])
        #expect(!request.options.contains { $0.decision == .acceptAndRemember(.session) })
        #expect(!request.permits(.cancel))
        harness.choose(.accept)
        #expect(harness.digits == [1])
        #expect(harness.current == nil)
    }

    @Test("The brief message: hook and screen agree, so accept types one 1")
    func briefMessageAccept() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.coordinator.setWatching(true)
        harness.coordinator.handle([preToolUse("mkdir capture-dir")])
        harness.lines = screen("mkdir capture-dir")
        harness.report(
            AntigravityTerminalStatus(state: .blocked, kind: .permission, message: "Approve Bash"))
        harness.runScheduled()
        #expect(harness.current?.kind == .command)
        #expect(harness.current?.command == "mkdir capture-dir")
        harness.choose(.accept)
        #expect(harness.digits == [1])
    }

    @Test("The brief message with another command on screen: a notice, no key")
    func briefMessageScreenDisagrees() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.coordinator.setWatching(true)
        harness.coordinator.handle([preToolUse("mkdir a")])
        harness.lines = screen("mkdir b")
        harness.report(
            AntigravityTerminalStatus(state: .blocked, kind: .permission, message: "Approve Bash"))
        harness.runScheduled()
        #expect(harness.current?.kind == .notice)
        #expect(harness.digits.isEmpty)
    }

    @Test("Deny types the No digit")
    func declineTypesFour() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.openAnswerable()
        harness.choose(.decline)
        #expect(harness.digits == [4])
    }

    @Test("The status changed before the answer: no key")
    func statusChanged() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.openAnswerable()
        let key = harness.current?.key
        // A new report of the same question (a new sequence) closes the row.
        harness.report(approve("mkdir capture-dir"), at: 3)
        #expect(harness.current?.key != key)
        if let key {
            _ = harness.requests.choose(
                controllerID: harness.terminalID, key: key, decision: .accept)
        }
        harness.coordinator.reconcile()
        #expect(harness.digits.isEmpty)
    }

    @Test("The screen changed before the answer: no key, and the row says so")
    func screenChanged() throws {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.openAnswerable()
        harness.lines = ["> ", "", "accept-edits · Gemini 4 Neon · high"]
        harness.choose(.accept)
        #expect(harness.digits.isEmpty)
        let notice = try #require(harness.current)
        #expect(notice.kind == .notice)
        #expect(notice.text == "Could not answer. Open the terminal.")
        #expect(notice.options.isEmpty)
    }

    @Test("Parallel calls: the event of the command that the status names is used")
    func parallelEvents() {
        for asked in ["mkdir one", "mkdir two"] {
            let harness = Harness()
            defer { harness.tearDown() }
            harness.coordinator.setWatching(true)
            harness.coordinator.handle([
                preToolUse("mkdir one", at: 1), preToolUse("mkdir two", at: 1.1),
            ])
            harness.lines = screen(asked)
            harness.report(approve(asked))
            harness.runScheduled()
            #expect(harness.current?.command == asked)
            // One more call starts while the question waits.
            harness.coordinator.handle([preToolUse("mkdir three", at: 2.5)])
            harness.choose(.accept)
            #expect(harness.digits == [1])
        }
    }

    @Test("Parallel calls: each question in turn gets its own answer")
    func parallelQuestions() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.coordinator.setWatching(true)
        harness.coordinator.handle([
            preToolUse("mkdir one", at: 1), preToolUse("mkdir two", at: 1.1),
        ])
        // `agy` reports that it works after the hooks and before it asks.
        harness.report(.init(state: .working), at: 1.5)
        harness.lines = screen("mkdir one")
        harness.report(approve("mkdir one"), at: 2)
        harness.runScheduled()
        #expect(harness.current?.command == "mkdir one")
        harness.choose(.accept)
        harness.report(.init(state: .working), at: 3)
        harness.lines = screen("mkdir two")
        harness.report(approve("mkdir two"), at: 4)
        harness.runScheduled()
        #expect(harness.current?.command == "mkdir two")
        harness.choose(.decline)
        #expect(harness.digits == [1, 4])
        harness.report(.init(state: .working), at: 5)
        // The first command once more, with no new event.
        harness.lines = screen("mkdir one")
        harness.report(approve("mkdir one"), at: 6)
        harness.runScheduled()
        #expect(harness.current?.kind == .notice)
        #expect(harness.digits == [1, 4])
    }

    @Test("The brief message ends the events of all earlier commands")
    func briefQuestionEnds() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.coordinator.setWatching(true)
        harness.coordinator.handle([
            preToolUse("mkdir one", at: 1), preToolUse("mkdir two", at: 1.1),
        ])
        harness.report(.init(state: .blocked, kind: .permission, message: "Approve Bash"), at: 2)
        harness.report(.init(state: .working), at: 3)
        harness.lines = screen("mkdir two")
        harness.report(approve("mkdir two"), at: 4)
        harness.runScheduled()
        #expect(harness.current?.kind == .notice)
    }

    @Test("The event is not in the book any more at the click: no key")
    func eventGone() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.openAnswerable()
        harness.coordinator.handle([
            AgentHookEvent(
                provider: .agy, sessionID: "c1", hookEventName: "UserPromptSubmit",
                time: start.addingTimeInterval(3)),
            preToolUse("mkdir capture-dir", at: 4),
        ])
        harness.choose(.accept)
        #expect(harness.digits.isEmpty)
        #expect(harness.current?.text == "Could not answer. Open the terminal.")
    }

    @Test("The book keeps the last 8 commands of a session, in the order of time")
    func bookLimit() {
        var book = AntigravityRequestBook()
        let candidate = AgentTerminalCandidate(
            id: UUID(), processID: shellPID, cwd: "/repo", provider: .agy)
        for second in [2, 1] + Array(3...10) {
            book.record(preToolUse("echo \(second)", at: Double(second)))
        }
        #expect(
            book.events(for: candidate).map { $0.requestSummary?.command }
                == (3...10).reversed().map { "echo \($0)" })
        // An older boundary that arrives late removes only what is older.
        book.record(
            AgentHookEvent(
                provider: .agy, sessionID: "c1", hookEventName: "Stop",
                time: start.addingTimeInterval(5)))
        book.record(preToolUse("echo late", at: 4))
        #expect(book.events(for: candidate).count == 5)
    }

    @Test("Settings says that the hook is optional, only for Antigravity")
    func hookLine() {
        func line(
            _ provider: AgentHookProvider, _ enabled: Bool, _ status: AgentHookSetupModel.Status
        ) -> String? {
            AgentSetupPresentation.hookIsOptionalLine(
                provider: provider, enabled: enabled, status: status)
        }
        #expect(
            (line(.agy, true, .notConnected) != nil) == AntigravityAnswerPolicy.allowsTwoSignals)
        #expect(line(.agy, false, .notConnected) == nil)
        #expect(line(.agy, true, .connected) == nil)
        #expect(line(.grok, true, .notConnected) == nil)
        #expect(line(.claude, true, .notConnected) == nil)
    }

    @Test("The agy process that asked is gone: no key at the shell prompt")
    func agentProcessGone() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.openAnswerable()
        harness.alive = []
        harness.choose(.accept)
        #expect(harness.digits.isEmpty)
        #expect(harness.current?.text == "Could not answer. Open the terminal.")
    }

    @Test("An event with no agent process id is never answered by a key")
    func noAgentProcessID() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.coordinator.setWatching(true)
        harness.coordinator.handle([preToolUse("echo hi", agent: nil)])
        harness.lines = screen("echo hi")
        harness.report(approve("echo hi"))
        harness.runScheduled()
        harness.choose(.accept)
        #expect(harness.digits.isEmpty)
    }

    @Test("Agy is no longer the terminal's agent: no key")
    func agentGone() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.openAnswerable()
        harness.runsAntigravity = false
        harness.choose(.accept)
        #expect(harness.digits.isEmpty)
    }

    @Test("The message and the hook disagree: a notice only")
    func messageDisagrees() throws {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.coordinator.setWatching(true)
        harness.coordinator.handle([preToolUse("mkdir a")])
        harness.lines = screen("mkdir b")
        harness.report(approve("mkdir b"))
        harness.runScheduled()
        let notice = try #require(harness.current)
        #expect(notice.kind == .notice)
        #expect(notice.reason == "Permission request")
        #expect(
            notice.text
                == "Rafu cannot check this request, so you answer it in the terminal.\n"
                + "Approve Bash: mkdir b")
        #expect(notice.options.isEmpty)
    }

    @Test("The dialog is drawn after the status: the notice becomes answerable")
    func lateDialog() throws {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.coordinator.setWatching(true)
        harness.coordinator.handle([preToolUse("echo hi")])
        harness.report(approve("echo hi"))
        harness.runScheduled()
        #expect(harness.current?.kind == .notice)
        harness.lines = screen("echo hi")
        harness.runScheduled()
        let request = try #require(harness.current)
        #expect(request.kind == .command)
        #expect(harness.requests.requests(for: harness.terminalID).count == 1)
    }

    @Test("The hook event drains after the status: the notice becomes answerable")
    func lateEvent() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.coordinator.setWatching(true)
        harness.lines = screen("echo hi")
        harness.report(approve("echo hi"))
        harness.runScheduled()
        #expect(harness.current?.kind == .notice)
        harness.coordinator.handle([preToolUse("echo hi")])
        #expect(harness.current?.kind == .command)
    }

    @Test("The event of a question that ended never matches the same command again")
    func staleEvent() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.coordinator.setWatching(true)
        harness.coordinator.handle([preToolUse("ls", at: 1)])
        harness.report(approve("ls"), at: 2)
        harness.report(.init(state: .working), at: 5)
        harness.lines = screen("ls")
        harness.report(approve("ls"), at: 6)
        harness.runScheduled()
        #expect(harness.current?.kind == .notice)
    }

    @Test("The watchdog: the same question 2 s after the key opens one notice")
    func watchdog() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.openAnswerable()
        harness.choose(.accept)
        #expect(harness.digits == [1])
        #expect(harness.current == nil)
        harness.runWatchdog()
        #expect(harness.current?.text == "Could not answer. Open the terminal.")
        // There is no second key.
        #expect(harness.digits == [1])
    }

    @Test("The watchdog stays quiet when agy took the answer")
    func watchdogQuiet() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.openAnswerable()
        harness.choose(.accept)
        harness.report(.init(state: .working), at: 3)
        harness.runWatchdog()
        #expect(harness.current == nil)
    }

    @Test("The terminal refuses the digit: the row says so")
    func refusedDigit() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.openAnswerable()
        harness.refusesDigit = true
        harness.choose(.accept)
        #expect(harness.current?.text == "Could not answer. Open the terminal.")
    }

    @Test("The switch off: no request, and turning it off closes the open one")
    func switchOff() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.coordinator.handle([preToolUse("echo hi")])
        harness.lines = screen("echo hi")
        harness.report(approve("echo hi"))
        harness.runScheduled()
        #expect(harness.current == nil)
        harness.coordinator.setWatching(true)
        #expect(harness.current?.kind == .command)
        harness.coordinator.setWatching(false)
        #expect(harness.current == nil)
        #expect(!harness.channel.isWatched)
    }

    @Test("The watch lock is held only while watching")
    func watchLock() {
        let harness = Harness()
        defer { harness.tearDown() }
        #expect(!harness.channel.isWatched)
        harness.coordinator.setWatching(true)
        #expect(harness.channel.isWatched)
        harness.coordinator.setWatching(false)
        #expect(!harness.channel.isWatched)
    }

    @Test("A session matched by folder only (no process chain) gives no request")
    func folderOnly() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.coordinator.setWatching(true)
        harness.coordinator.handle([preToolUse("echo hi", chain: [])])
        harness.lines = screen("echo hi")
        harness.report(approve("echo hi"))
        harness.runScheduled()
        #expect(harness.current?.kind == .notice)
    }

    @Test("The question ends: the row closes")
    func questionEnds() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.openAnswerable()
        harness.report(.init(state: .working), at: 3)
        #expect(harness.current == nil)
    }

    @Test("A turn boundary of the session drops its pending tool event")
    func boundary() {
        var book = AntigravityRequestBook()
        book.record(preToolUse("echo hi", at: 1))
        let candidate = AgentTerminalCandidate(
            id: UUID(), processID: shellPID, cwd: "/repo", provider: .agy)
        #expect(book.events(for: candidate).count == 1)
        book.record(
            AgentHookEvent(
                provider: .agy, sessionID: "c1", hookEventName: "Stop",
                time: start.addingTimeInterval(2)))
        #expect(book.events(for: candidate).isEmpty)
    }

    @Test("Setup: the Antigravity answer hook and switch are separate from Claude Code's")
    func setupModelRecords() throws {
        let suite = TestDefaultsSuite.name("dev.rafu.tests.agy-answers-setup")
        defer { TestDefaultsSuite.remove(suite) }
        let root = FileManager.default.temporaryDirectory
            .appending(path: "rafu-agy-answer-setup-\(UUID().uuidString)/AgentTracking")
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let paths = AgentTrackingPaths(root: root)
        let store = AgentActivityStore(
            paths: paths, defaults: UserDefaults(suiteName: suite) ?? .standard,
            agentRequests: AgentRequestStore(), terminals: { [] }, antigravityTerminals: { [] })
        defer { store.stopAnswering() }
        let model = AgentHookSetupModel(
            store: store, home: root, environment: [:], bundledHelper: nil)
        // Never the real ~/.gemini: the file sits below the temporary root.
        let destination = root.appending(path: "hooks.json")
        #expect(!model.canConnectAnswers(for: .agy))
        let activity = try AgentHookConfiguration.plan(
            provider: .agy, destination: destination, existing: nil, helper: paths.helper,
            spool: paths.spool, removing: false, identity: .lightning)
        model.record(activity)
        #expect(model.canConnectAnswers(for: .agy))
        #expect(!model.canConnectAnswers(for: .claude))
        let answers = try AgentHookConfiguration.plan(
            provider: .agy, destination: destination, existing: activity.after,
            helper: paths.helper, spool: paths.spool, removing: false, scope: .answers,
            identity: .lightning)
        #expect(answers.preview.contains(AgentHookConfiguration.answerFlag))
        model.record(answers)
        #expect(model.answerStatus(for: .agy) == .connected)
        #expect(store.antigravityAnswersConnected)
        #expect(!store.claudeAnswersConnected)
        model.setAnswersEnabled(true, for: .agy)
        #expect(store.antigravityAnswersEnabled)
        #expect(!store.claudeAnswersEnabled)
        // The activity Disconnect also removes the answer hook.
        let disconnect = try AgentHookConfiguration.plan(
            provider: .agy, destination: destination, existing: answers.after,
            helper: paths.helper, spool: paths.spool, removing: true, identity: .lightning)
        model.record(disconnect)
        #expect(model.answerStatus(for: .agy) == .notConnected)
        #expect(!store.antigravityAnswersConnected)
    }

    @Test("Only allow and deny map to a row; a lasting rule never does")
    func rowForDecision() throws {
        let read = try #require(AntigravityPermissionDialog.read(screen("echo hi")))
        let match = try #require(
            AntigravityPermissionMatch.match(
                status: approve("echo hi"), event: preToolUse("echo hi"), dialog: read))
        #expect(AntigravityRequestCoordinator.row(for: .accept, in: match)?.number == 1)
        #expect(AntigravityRequestCoordinator.row(for: .decline, in: match)?.number == 4)
        #expect(AntigravityRequestCoordinator.row(for: .cancel, in: match) == nil)
        #expect(
            AntigravityRequestCoordinator.row(for: .acceptAndRemember(.session), in: match)
                == nil)
        #expect(
            AntigravityRequestCoordinator.row(
                for: .acceptAndRemember(.rule), in: match, policy: .all)
                == nil)
        #expect(
            AntigravityRequestCoordinator.row(
                for: .acceptAndRemember(.session), in: match, policy: .all)?.number == 2)
        #expect(AntigravityRequestCoordinator.row(for: .acceptForSession, in: match) == nil)
    }

    // MARK: No answer hook

    @Test("The switch alone: status and screen agree, so Allow types 1 and Deny types 4")
    func twoSignals() throws {
        for (decision, digit) in [(CanvasAgentRequestDecision.accept, 1), (.decline, 4)] {
            let harness = Harness()
            defer { harness.tearDown() }
            harness.openWithoutHook()
            let request = try #require(harness.current)
            #expect(request.command == "mkdir capture-dir")
            #expect(request.cwd == nil)
            #expect(request.options.map(\.label) == ["Run", "Deny"])
            #expect(CompanionRequestPresentation.title(for: request) == "Run command")
            // No helper waits for a lock that nobody reads.
            #expect(!harness.channel.isWatched)
            harness.choose(decision)
            #expect(harness.digits == [digit])
            #expect(harness.current == nil)
        }
    }

    @Test("The policy \"the hook is required\": the switch alone answers nothing")
    func hookRequired() {
        let harness = Harness(allowsTwoSignals: false)
        defer { harness.tearDown() }
        harness.openWithoutHook()
        #expect(!harness.coordinator.isEnabled)
        #expect(harness.current == nil)
        // With the hook it works as before.
        harness.openAnswerable()
        harness.choose(.accept)
        #expect(harness.digits == [1])
    }

    @Test("A connected hook that names no such command: never two signals")
    func hookConnectedNoEvent() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.coordinator.setWatching(true)
        harness.lines = screen("echo hi")
        harness.report(approve("echo hi"))
        harness.runScheduled()
        #expect(harness.current?.kind == .notice)
        harness.coordinator.handle([preToolUse("echo other")])
        #expect(harness.current?.kind == .notice)
        #expect(harness.digits.isEmpty)
    }

    @Test("Connecting the hook ends a request that stands on two signals")
    func hookConnectsLater() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.openWithoutHook()
        #expect(harness.current?.kind == .command)
        harness.coordinator.setWatching(true)
        #expect(harness.current?.kind == .notice)
        #expect(harness.channel.isWatched)
        // No events arrive: off, and no helper writes.
        harness.coordinator.setAnswers(enabled: true, hookConnected: true, hookWatching: false)
        #expect(harness.current == nil)
        #expect(!harness.channel.isWatched)
    }

    @Test("No hook: another process in front, now or at the click, gets no key")
    func notInFront() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.isInFront = false
        harness.openWithoutHook()
        #expect(harness.current?.kind == .notice)
        harness.isInFront = true
        harness.runScheduled()
        #expect(harness.current?.kind == .command)
        harness.isInFront = false
        harness.choose(.accept)
        #expect(harness.digits.isEmpty)
        #expect(harness.current?.text == "Could not answer. Open the terminal.")
    }

    @Test("No hook: another command on the screen at the click gets no key")
    func twoSignalsScreenChanged() {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.openWithoutHook()
        harness.lines = screen("mkdir other")
        harness.choose(.accept)
        #expect(harness.digits.isEmpty)
    }

    @Test("The Reason is on the card with its label, and another Reason at the click is no problem")
    func reasonLabel() throws {
        let harness = Harness()
        defer { harness.tearDown() }
        func lines(_ reason: String) -> [String] {
            var lines = screen("mkdir capture-dir")
            lines.insert("Reason: \(reason)", at: 2)
            return lines
        }
        harness.openWithoutHook(lines: lines("It makes a **folder**."))
        #expect(
            harness.current?.reason
                == "Antigravity says (not checked by Rafu):\nIt makes a **folder**.")
        harness.lines = lines("Other words.")
        harness.choose(.accept)
        #expect(harness.digits == [1])
    }

    /// A long command as `agy` 1.6.7 shows it at 100 columns.
    private static let longRows = [
        "  rafu-capture-check word000 word001 word002 word003 word004 word005 word006 word007 word008",
        "word009 word010 end",
    ]
    private static let cutCommand =
        "rafu-capture-check word000 word001 word002 word003 word004 word005 word006 word…"

    private func longScreen(_ rows: [String]) -> [String] {
        var lines = screen("x", prefix: "rafu-capture-check")
        lines[1] = String(repeating: "─", count: 100)
        lines.replaceSubrange(3...3, with: rows)
        return lines
    }

    @Test("A long command shows the text of the screen and says so; the same rows allow")
    func longCommand() throws {
        let harness = Harness()
        defer { harness.tearDown() }
        harness.openWithoutHook(Self.cutCommand, lines: longScreen(Self.longRows))
        let request = try #require(harness.current)
        #expect(
            request.command
                == "rafu-capture-check word000 word001 word002 word003 word004 word005 word006 "
                + "word007 word008 word009 word010 end")
        #expect(
            CompanionRequestPresentation.title(for: request)
                == "Run command. As shown in the terminal:")
        harness.choose(.accept)
        #expect(harness.digits == [1])
    }

    @Test("A long command: other rows with the same first 79 characters at the click, no key")
    func longCommandChanged() {
        for changed in [
            [Self.longRows[0], "word009 word010 end2"],
            [Self.longRows[0], "word009 word010 end && rm -rf x"],
            [Self.longRows[0]],
        ] {
            let harness = Harness()
            defer { harness.tearDown() }
            harness.openWithoutHook(Self.cutCommand, lines: longScreen(Self.longRows))
            #expect(harness.current?.kind == .command)
            harness.lines = longScreen(changed)
            harness.choose(.accept)
            #expect(harness.digits.isEmpty)
            #expect(harness.current?.text == "Could not answer. Open the terminal.")
        }
    }

    @Test("A question that only the terminal can answer says why")
    func terminalOnlySentence() throws {
        for (message, sentence) in [
            (Self.cutCommand, "This command is too long to check here."),
            ("echo hi", "Rafu cannot check this request"),
        ] {
            let harness = Harness()
            defer { harness.tearDown() }
            harness.openWithoutHook(message, lines: ["> "])
            let request = try #require(harness.current)
            #expect(request.kind == .notice)
            #expect(request.text?.hasPrefix(sentence) == true)
            #expect(request.text?.hasSuffix("Approve Bash: \(message)") == true)
        }
        func reason(_ message: String?, exact: Bool = true) -> AntigravityTerminalOnly {
            AntigravityTerminalOnly(
                status: .init(
                    state: .blocked, kind: .permission, message: message, messageIsExact: exact))
        }
        #expect(reason("Approve Bash") == .cannotCheck)
        #expect(reason("Approve Edit: a.txt") == .otherQuestion)
        #expect(reason("Approve Bash: ls", exact: false) == .tooLong)
        #expect(reason(nil) == .otherQuestion)
    }

    @Test("The process in front: the agent itself, or a group that Rafu described as it")
    func processInFront() {
        func inFront(
            _ group: Int32, launched: ConductorCLIID? = nil,
            sampled: (Int32, TerminalForegroundState)? = nil
        ) -> Bool {
            WorkspaceTerminalController.isAgentInFront(
                .antigravity, group: group, rootPID: 100, launched: launched,
                sampled: sampled.map { (processID: $0.0, state: $0.1) })
        }
        #expect(inFront(200, sampled: (200, .agent(.antigravity))))
        #expect(inFront(100, launched: .antigravity))
        // The shell is in front, or another program, or nobody knows yet.
        #expect(!inFront(100, sampled: (200, .agent(.antigravity))))
        #expect(!inFront(300, sampled: (200, .agent(.antigravity))))
        #expect(!inFront(200, sampled: (200, .agent(.grokBuild))))
        #expect(!inFront(200, sampled: (200, .other)))
        #expect(!inFront(200))
        #expect(!inFront(100, launched: .grokBuild))
        #expect(!inFront(300, launched: .antigravity))
    }

    @Test("The store: the switch is enough, with no hook and no connected agent")
    func storeSwitch() {
        let suite = TestDefaultsSuite.name("dev.rafu.tests.agy-answers-switch")
        defer { TestDefaultsSuite.remove(suite) }
        let root = FileManager.default.temporaryDirectory
            .appending(path: "rafu-agy-switch-\(UUID().uuidString)/AgentTracking")
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        let store = AgentActivityStore(
            paths: AgentTrackingPaths(root: root),
            defaults: UserDefaults(suiteName: suite) ?? .standard,
            agentRequests: AgentRequestStore(), terminals: { [] }, antigravityTerminals: { [] })
        defer { store.stop() }
        store.start()
        #expect(!store.antigravityAnswers.isEnabled)
        store.setAntigravityAnswersEnabled(true)
        #expect(store.antigravityAnswers.isEnabled == AntigravityAnswerPolicy.allowsTwoSignals)
        // A connected hook whose events do not arrive.
        store.setAntigravityAnswersConnected(true)
        #expect(!store.antigravityAnswers.isEnabled)
        store.setAntigravityAnswersConnected(false)
        store.setAntigravityAnswersEnabled(false)
        #expect(!store.antigravityAnswers.isEnabled)
        #expect(
            AgentSetupPresentation.antigravityAnswersHelp.contains("the chat")
                == AntigravityAnswerPolicy.allowsTwoSignals)
    }
}
