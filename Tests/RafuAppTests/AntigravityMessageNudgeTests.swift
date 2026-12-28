import Foundation
import RafuCore
import Testing

@testable import RafuApp

private let idleScreen = [
    "> Auto mode: edits & safe commands auto-approved (shift+tab to cycle)",
    String(repeating: "─", count: 80),
    "? for shortcuts                                    auto · Gemini 4 Neon · medium", "",
]
private let busyScreen = ["✻ Thinking…", "esc to cancel"]

/// A fake world for the nudge: one terminal, its waiting count, its
/// Ensemble setting, a clock and the scheduled waits. No real terminal,
/// bridge or timer.
@MainActor
private final class NudgeWorld {
    let id = UUID()
    var date = Date(timeIntervalSince1970: 10_000)
    var waiting = 1
    var agent: ConductorCLIID? = .antigravity
    /// The app of the status report.
    var app: AntigravityTerminalStatus.App = .antigravity
    var state: AntigravityTerminalStatus.State? = .idle
    var statusAt = Date(timeIntervalSince1970: 9_000)
    var lastKey: Date?
    var screen: [String]? = idleScreen
    var accepts = true
    var acceptsSpace = true
    /// The Spaces sent to the terminal.
    private(set) var spaces = 0
    /// The protocol route: `nil` models a terminal without it (`agy`, or a
    /// Grok Build terminal before this route).
    var protocolOutcome: GrokProtocolOutcome?
    /// Hold each protocol delivery until the test resumes it.
    var holdsProtocol = false
    private(set) var protocolLines: [String] = []
    private var held: [CheckedContinuation<Void, Never>] = []
    var setting: AntigravityMessageNudge.EnsembleSetting? = .init(
        tellsIdleAgent: true, mode: .ask)
    /// An `agy` message waiter is registered (or woke less than 10 s ago).
    var waiterHolds = false
    /// The newest hook event time while a waiter is recent and the hook
    /// session is not working.
    var waiterIdleSince: Date?
    private(set) var typed: [String] = []
    /// The pending waits, newest last. A test runs one by hand.
    private(set) var scheduled: [(delay: TimeInterval, work: @MainActor () -> Void)] = []
    let requests = AgentRequestStore()
    lazy var nudge = AntigravityMessageNudge(
        requests: requests,
        waiting: { [unowned self] in $0 == self.id ? self.waiting : 0 },
        waiterHolds: { [unowned self] in $0 == self.id && self.waiterHolds },
        lookup: { [unowned self] in $0 == self.id ? self.terminal : nil },
        setting: { [unowned self] in $0 == self.id ? self.setting : nil },
        schedule: { [unowned self] delay, work in
            self.scheduled.append((delay, work))
            return Task {}
        },
        now: { [unowned self] in self.date },
        entryName: "rafu")

    var terminal: AntigravityMessageNudge.Terminal {
        AntigravityMessageNudge.Terminal(
            agent: agent,
            status: state.map {
                AntigravityStatusSnapshot(
                    status: AntigravityTerminalStatus(state: $0, app: app), sequence: 1,
                    receivedAt: statusAt)
            },
            lastUserKey: lastKey,
            readScreen: { [unowned self] in self.screen },
            typeLine: { [unowned self] line in
                guard self.accepts else { return false }
                self.typed.append(line)
                return true
            },
            pressSpace: { [unowned self] in
                guard self.acceptsSpace else { return false }
                self.spaces += 1
                return true
            },
            sendByProtocol: protocolRoute,
            waiterIdleSince: waiterIdleSince)
    }

    private var protocolRoute: (@MainActor (String) async -> GrokProtocolOutcome)? {
        guard let outcome = protocolOutcome else { return nil }
        return { [unowned self] line in
            self.protocolLines.append(line)
            if self.holdsProtocol {
                await withCheckedContinuation { self.held.append($0) }
            }
            return outcome
        }
    }

    /// Lets the held protocol deliveries finish.
    func releaseProtocol() {
        let waiting = held
        held = []
        for continuation in waiting { continuation.resume() }
    }

    /// Waits until the pending protocol delivery applied its outcome.
    func finishProtocol() async {
        await nudge.protocolRunTask(id)?.value
    }

    /// Waits until the protocol delivery is held.
    func untilHeld() async {
        while held.isEmpty { await Task.yield() }
    }

    var notice: CanvasAgentRequest? {
        requests.requests(for: id).first(where: AntigravityMessageNudge.isMessageNotice)
    }

    func runLastWait() {
        let wait = scheduled.removeLast()
        wait.work()
    }

    /// Runs the newest pending wait with `delay`, after moving the clock.
    func run(delay: TimeInterval) {
        guard let index = scheduled.lastIndex(where: { $0.delay == delay }) else {
            Issue.record("no wait of \(delay) s")
            return
        }
        let wait = scheduled.remove(at: index)
        date.addTimeInterval(delay)
        wait.work()
    }

    func hasWait(_ delay: TimeInterval) -> Bool {
        scheduled.contains { $0.delay == delay }
    }
}

@Suite("Antigravity message nudge")
@MainActor
struct AntigravityMessageNudgeTests {
    @Test("All checks pass: one fixed line, no notice")
    func typesOnce() {
        let world = NudgeWorld()
        world.nudge.waitingChanged(world.id)
        #expect(world.typed == [AntigravityMessageNote.typedLine(entryName: "rafu")])
        #expect(world.notice == nil)
        // One line for each batch: a second look types nothing more.
        world.nudge.evaluate(world.id)
        #expect(world.typed.count == 1)
        #expect(world.notice != nil)
    }

    @Test("A new batch after the inbox emptied gets a new line")
    func newBatch() {
        let world = NudgeWorld()
        world.nudge.waitingChanged(world.id)
        world.waiting = 0
        world.nudge.waitingChanged(world.id)
        world.waiting = 2
        world.nudge.waitingChanged(world.id)
        #expect(world.typed.count == 2)
    }

    @Test("Each failed check alone types nothing")
    func eachCheckRefuses() {
        let cases: [(String, (NudgeWorld) -> Void)] = [
            ("switch off", { $0.setting = .init(tellsIdleAgent: false, mode: .allow) }),
            ("Agent control Off", { $0.setting = .init(tellsIdleAgent: true, mode: .off) }),
            ("no board", { $0.setting = nil }),
            ("no message", { $0.waiting = 0 }),
            ("working", { $0.state = .working }),
            ("blocked", { $0.state = .blocked }),
            ("no status", { $0.state = nil }),
            ("agy not running", { $0.agent = nil }),
            ("another agent", { $0.agent = .claudeCode }),
            ("a Grok report", { $0.app = .grok }),
            ("picker open", { $0.screen = busyScreen }),
            ("no view", { $0.screen = nil }),
            ("terminal refuses", { $0.accepts = false }),
        ]
        for (name, change) in cases {
            let world = NudgeWorld()
            change(world)
            world.nudge.waitingChanged(world.id)
            #expect(world.typed.isEmpty, "\(name)")
        }
    }

    @Test("agy: done counts as idle, because agy sends no idle after a turn")
    func agyDoneCountsAsIdle() {
        let world = NudgeWorld()
        world.state = .done
        world.nudge.waitingChanged(world.id)
        #expect(world.typed.count == 1)
        let busy = NudgeWorld()
        busy.state = .done
        busy.screen = busyScreen
        #expect(!busy.nudge.deliver(busy.id))
    }

    @Test("The idle spell and the key spell wait; a state change cancels the wait")
    func waits() {
        let world = NudgeWorld()
        world.statusAt = world.date.addingTimeInterval(-2)
        world.nudge.waitingChanged(world.id)
        #expect(world.typed.isEmpty)
        #expect(world.scheduled.last?.delay == 3)
        #expect(world.notice == nil)
        // A key 1 s ago: wait 4 s more.
        world.date.addTimeInterval(3)
        world.lastKey = world.date.addingTimeInterval(-1)
        world.runLastWait()
        #expect(world.typed.isEmpty)
        #expect(world.scheduled.last?.delay == 4)
        world.date.addTimeInterval(4)
        world.runLastWait()
        #expect(world.typed.count == 1)
    }

    @Test("At most six lines in ten minutes")
    func rateLimit() {
        let world = NudgeWorld()
        for _ in 0..<8 {
            world.nudge.waitingChanged(world.id)
            world.waiting = 0
            world.nudge.waitingChanged(world.id)
            world.waiting = 1
            world.date.addTimeInterval(30)
        }
        #expect(world.typed.count == 6)
        world.date.addTimeInterval(600)
        world.nudge.waitingChanged(world.id)
        #expect(world.typed.count == 7)
    }

    @Test("Switch off: the Up next notice shows after the idle spell, and closes when read")
    func noticeWithSwitchOff() {
        let world = NudgeWorld()
        world.setting = .init(tellsIdleAgent: false, mode: .ask)
        world.waiting = 3
        world.nudge.waitingChanged(world.id)
        let notice = world.notice
        #expect(notice?.reason == AntigravityMessageNudge.noticeReason)
        #expect(notice?.text == "3 messages wait.")
        world.state = .working
        world.nudge.statusChanged(world.id)
        #expect(world.notice == nil)
        world.state = .idle
        world.nudge.statusChanged(world.id)
        #expect(world.notice != nil)
        world.waiting = 0
        world.nudge.waitingChanged(world.id)
        #expect(world.notice == nil)
    }

    @Test("A permission question keeps the row: no notice beside another request")
    func noNoticeBesideAnotherRequest() {
        let world = NudgeWorld()
        world.setting = .init(tellsIdleAgent: false, mode: .ask)
        let other = CanvasAgentRequest(
            kind: .notice, reason: "Permission request", text: "x", offersSessionAllow: false,
            offersCancel: false)
        _ = world.requests.open(other, controllerID: world.id)
        world.nudge.waitingChanged(world.id)
        #expect(world.notice == nil)
    }

    @Test("Deliver works with the switch off; a failed check gives the reason")
    func deliver() {
        let world = NudgeWorld()
        world.setting = .init(tellsIdleAgent: false, mode: .off)
        world.nudge.waitingChanged(world.id)
        #expect(world.notice != nil)
        #expect(world.nudge.deliver(world.id))
        #expect(world.typed.count == 1)
        #expect(world.notice == nil)
        #expect(!world.nudge.deliverFails(world.id))
        world.screen = busyScreen
        #expect(!world.nudge.deliver(world.id))
        #expect(world.nudge.deliverFails(world.id))
        #expect(
            world.nudge.deliverProblemText(for: world.id)?.contains("did not recognise") == true)
        #expect(world.typed.count == 1)
        // The next change of state offers Deliver again.
        world.nudge.statusChanged(world.id)
        #expect(!world.nudge.deliverFails(world.id))
        #expect(world.nudge.deliverProblemText(for: world.id) == nil)
    }

    @Test("Deliver needs a waiting message and an idle agy")
    func deliverChecks() {
        let world = NudgeWorld()
        world.waiting = 0
        #expect(!world.nudge.deliver(world.id))
        world.waiting = 1
        world.state = .working
        #expect(!world.nudge.deliver(world.id))
        #expect(world.typed.isEmpty)
    }

    @Test("The badge words")
    func words() {
        #expect(AntigravityMessageNudge.badgeText(count: 1) == "1 message waits")
        #expect(AntigravityMessageNudge.badgeText(count: 4) == "4 messages wait")
        #expect(
            AntigravityMessageNudge.deliverAccessibilityLabel(agentName: "Grok Build")
                == "Deliver Ensemble messages to Grok Build")
    }

    // MARK: Grok Build

    private func grokWorld() -> NudgeWorld {
        let world = NudgeWorld()
        world.agent = .grokBuild
        world.app = .grok
        world.screen = GrokIdleScreen.rows
        return world
    }

    @Test("Grok Build: all checks pass, one automatic Grok line, no notice")
    func grokAutomaticLine() {
        let world = grokWorld()
        world.nudge.waitingChanged(world.id)
        #expect(world.typed == [GrokMessageNote.typedLine(entryName: "rafu")])
        #expect(world.notice == nil)
        // One line for each batch: a second look types nothing more.
        world.nudge.evaluate(world.id)
        #expect(world.typed.count == 1)
        #expect(world.notice != nil)
    }

    @Test("Grok Build: switch off, the notice shows, Deliver types Grok's line")
    func grokDeliver() {
        let world = grokWorld()
        world.setting = .init(tellsIdleAgent: false, mode: .ask)
        world.nudge.waitingChanged(world.id)
        #expect(world.typed.isEmpty)
        #expect(world.notice != nil)
        #expect(world.nudge.agentName(for: world.id) == "Grok Build")
        #expect(
            world.nudge.deliverAccessibilityLabel(for: world.id)
                == "Deliver Ensemble messages to Grok Build")
        #expect(world.nudge.deliver(world.id))
        #expect(world.typed == [GrokMessageNote.typedLine(entryName: "rafu")])
        #expect(world.notice == nil)
    }

    @Test("Grok Build: each failed check alone stops the automatic line")
    func grokAutomaticChecks() {
        let cases: [(String, (NudgeWorld) -> Void)] = [
            ("switch off", { $0.setting = .init(tellsIdleAgent: false, mode: .allow) }),
            ("Agent control Off", { $0.setting = .init(tellsIdleAgent: true, mode: .off) }),
            ("working", { $0.state = .working }),
            ("blocked", { $0.state = .blocked }),
            ("an Antigravity report", { $0.app = .antigravity }),
            ("typed text", { $0.screen = GrokIdleScreen.typed }),
            ("Antigravity's screen", { $0.screen = idleScreen }),
            ("a key just now", { $0.lastKey = $0.date }),
        ]
        for (name, change) in cases {
            let world = grokWorld()
            change(world)
            world.nudge.waitingChanged(world.id)
            #expect(world.typed.isEmpty, "\(name)")
        }
    }

    @Test("Grok Build: done counts as idle; the eight checks still refuse")
    func grokChecks() {
        let done = grokWorld()
        done.state = .done
        #expect(done.nudge.deliver(done.id))

        let cases: [(String, (NudgeWorld) -> Void)] = [
            ("no message", { $0.waiting = 0 }),
            ("working", { $0.state = .working }),
            ("blocked", { $0.state = .blocked }),
            ("no status", { $0.state = nil }),
            ("grok not running", { $0.agent = nil }),
            ("an Antigravity report", { $0.app = .antigravity }),
            ("Antigravity's screen", { $0.screen = idleScreen }),
            ("typed text", { $0.screen = GrokIdleScreen.typed }),
            ("no view", { $0.screen = nil }),
            ("terminal refuses", { $0.accepts = false }),
        ]
        for (name, change) in cases {
            let world = grokWorld()
            change(world)
            #expect(!world.nudge.deliver(world.id), "\(name)")
            #expect(world.typed.isEmpty, "\(name)")
        }
    }

    @Test("Grok Build: the idle and key spells hold the line back")
    func grokWaits() {
        let world = grokWorld()
        world.statusAt = world.date.addingTimeInterval(-1)
        world.nudge.waitingChanged(world.id)
        #expect(world.notice == nil)
        #expect(world.typed.isEmpty)
        #expect(world.scheduled.last?.delay == 4)
        world.date.addTimeInterval(4)
        world.runLastWait()
        #expect(world.typed == [GrokMessageNote.typedLine(entryName: "rafu")])
        #expect(world.notice == nil)
    }

    // MARK: Scrollback focus (the idle session recap)

    @Test("Grok Build recap: one Space, a read after 0.5 s, then the line on the idle prompt")
    func recapSpaceThenLine() {
        let world = grokWorld()
        world.screen = GrokIdleScreen.recap
        world.nudge.waitingChanged(world.id)
        #expect(world.spaces == 1)
        #expect(world.typed.isEmpty)
        #expect(world.scheduled.last?.delay == AntigravityMessageNudge.spaceRecheck)
        #expect(world.notice == nil)
        world.screen = GrokIdleScreen.rows
        world.run(delay: AntigravityMessageNudge.spaceRecheck)
        #expect(world.typed == [GrokMessageNote.typedLine(entryName: "rafu")])
        #expect(world.spaces == 1)
        #expect(world.notice == nil)
    }

    @Test("Grok Build recap that stays: no line, the notice, never a second Space")
    func recapStays() {
        let world = grokWorld()
        world.screen = GrokIdleScreen.recap
        world.nudge.waitingChanged(world.id)
        world.run(delay: AntigravityMessageNudge.spaceRecheck)
        #expect(world.typed.isEmpty)
        #expect(world.notice != nil)
        #expect(world.spaces == 1)
        for delay in AntigravityMessageNudge.retryDelays {
            world.run(delay: delay)
        }
        #expect(world.spaces == 1)
        #expect(world.typed.isEmpty)
    }

    @Test("Grok Build recap: a refused Space types nothing and shows the notice")
    func recapSpaceRefused() {
        let world = grokWorld()
        world.screen = GrokIdleScreen.recap
        world.acceptsSpace = false
        world.nudge.waitingChanged(world.id)
        #expect(world.spaces == 0)
        #expect(world.typed.isEmpty)
        #expect(world.notice != nil)
    }

    @Test("agy never gets a Space, also on the same rows")
    func agyNoSpace() {
        let world = NudgeWorld()
        world.screen = GrokIdleScreen.recap
        world.nudge.waitingChanged(world.id)
        #expect(world.spaces == 0)
        #expect(world.typed.isEmpty)
        #expect(world.nudge.deliver(world.id) == false)
        #expect(world.spaces == 0)
    }

    @Test("Grok Build recap: a new batch gets a new Space")
    func recapNewBatch() {
        let world = grokWorld()
        world.screen = GrokIdleScreen.recap
        world.nudge.waitingChanged(world.id)
        world.waiting = 0
        world.nudge.waitingChanged(world.id)
        world.waiting = 1
        world.nudge.waitingChanged(world.id)
        #expect(world.spaces == 2)
    }

    @Test("Deliver on the recap: true, then the line or the reason")
    func deliverOnRecap() {
        let world = grokWorld()
        world.setting = .init(tellsIdleAgent: false, mode: .ask)
        world.screen = GrokIdleScreen.recap
        #expect(world.nudge.deliver(world.id))
        #expect(world.spaces == 1)
        #expect(world.typed.isEmpty)
        world.screen = GrokIdleScreen.rows
        world.run(delay: AntigravityMessageNudge.spaceRecheck)
        #expect(world.typed == [GrokMessageNote.typedLine(entryName: "rafu")])
        #expect(!world.nudge.deliverFails(world.id))

        let stays = grokWorld()
        stays.setting = .init(tellsIdleAgent: false, mode: .ask)
        stays.screen = GrokIdleScreen.recap
        #expect(stays.nudge.deliver(stays.id))
        stays.run(delay: AntigravityMessageNudge.spaceRecheck)
        #expect(stays.typed.isEmpty)
        #expect(stays.nudge.deliverFails(stays.id))
        #expect(stays.spaces == 1)
    }

    // MARK: Second look

    @Test("A failed check looks again after 5, 15 and 40 s, then stops")
    func retryDelays() {
        let world = grokWorld()
        world.screen = GrokIdleScreen.typed
        world.nudge.waitingChanged(world.id)
        #expect(world.notice != nil)
        var delays: [TimeInterval] = []
        while let next = world.scheduled.last {
            delays.append(next.delay)
            world.run(delay: next.delay)
        }
        #expect(delays == [5, 15, 40])
        #expect(world.typed.isEmpty)
        #expect(world.notice != nil)
    }

    @Test("The idle prompt at the second look gets the line")
    func retryTypes() {
        let world = grokWorld()
        world.screen = GrokIdleScreen.typed
        world.nudge.waitingChanged(world.id)
        world.run(delay: 5)
        #expect(world.typed.isEmpty)
        world.screen = GrokIdleScreen.rows
        world.run(delay: 15)
        #expect(world.typed == [GrokMessageNote.typedLine(entryName: "rafu")])
        #expect(world.notice == nil)
    }

    @Test("A key between looks starts the 5 s key wait again")
    func retryKeyWait() {
        let world = grokWorld()
        world.screen = GrokIdleScreen.typed
        world.nudge.waitingChanged(world.id)
        world.screen = GrokIdleScreen.rows
        world.lastKey = world.date.addingTimeInterval(5)
        world.run(delay: 5)
        #expect(world.typed.isEmpty)
        #expect(world.scheduled.last?.delay == AntigravityMessageNudge.keyWait)
        world.run(delay: AntigravityMessageNudge.keyWait)
        #expect(world.typed.count == 1)
    }

    @Test("No second look when the automatic line is not allowed")
    func noRetryWhenNotAllowed() {
        let world = grokWorld()
        world.setting = .init(tellsIdleAgent: false, mode: .ask)
        world.screen = GrokIdleScreen.typed
        world.nudge.waitingChanged(world.id)
        #expect(world.notice != nil)
        #expect(world.scheduled.isEmpty)
    }

    // MARK: Confirmation

    @Test("A newer status confirms the line: no second line")
    func confirmed() {
        let world = grokWorld()
        world.nudge.waitingChanged(world.id)
        #expect(world.scheduled.last?.delay == AntigravityMessageNudge.confirmWait)
        world.state = .done
        world.statusAt = world.date.addingTimeInterval(2)
        world.run(delay: AntigravityMessageNudge.confirmWait)
        #expect(world.typed.count == 1)
        #expect(world.scheduled.isEmpty)
    }

    @Test("No status after the line: one second line on the idle prompt, never a third")
    func unconfirmedRetypesOnce() {
        let world = grokWorld()
        world.nudge.waitingChanged(world.id)
        world.run(delay: AntigravityMessageNudge.confirmWait)
        #expect(world.typed.count == 2)
        #expect(world.notice == nil)
        world.run(delay: AntigravityMessageNudge.confirmWait)
        #expect(world.typed.count == 2)
        #expect(world.notice != nil)
        // The batch stays typed: a later look types nothing more.
        world.nudge.evaluate(world.id)
        #expect(world.typed.count == 2)
    }

    @Test("No status after the line and text in the input row: no line, the notice")
    func unconfirmedWithText() {
        let world = grokWorld()
        world.nudge.waitingChanged(world.id)
        world.screen = GrokIdleScreen.typed
        world.run(delay: AntigravityMessageNudge.confirmWait)
        #expect(world.typed.count == 1)
        #expect(world.notice != nil)
    }

    @Test("The rate limit holds for the second line")
    func confirmRespectsRateLimit() {
        let world = grokWorld()
        for _ in 0..<6 {
            world.waiting = 1
            world.nudge.waitingChanged(world.id)
            if world.typed.count < 6 {
                world.waiting = 0
                world.nudge.waitingChanged(world.id)
            }
            world.date.addTimeInterval(1)
        }
        #expect(world.typed.count == 6)
        world.run(delay: AntigravityMessageNudge.confirmWait)
        #expect(world.typed.count == 6)
        #expect(world.notice != nil)
        #expect(!world.hasWait(AntigravityMessageNudge.retryDelays[0]))
    }

    @Test("The terminal refuses the Space for agy, for another agent, and with no view")
    func terminalSpaceRefusals() {
        let controller = WorkspaceTerminalController(
            index: 1, startingDirectory: "/tmp",
            shell: TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true))
        controller.markRunningForTesting()
        controller.noteForeground(.agent(.antigravity))
        #expect(!controller.sendPromptFocusSpace(expecting: .antigravity))
        #expect(!controller.sendPromptFocusSpace(expecting: .grokBuild))
        // Grok Build is the terminal's agent, but no view or process runs.
        controller.noteForeground(.agent(.grokBuild))
        #expect(!controller.sendPromptFocusSpace(expecting: .grokBuild))
        #expect(controller.lastProgramInputDate == nil)
    }
}

// MARK: Protocol route

@Suite("Grok Build protocol route in the message nudge")
@MainActor
struct GrokProtocolNudgeTests {
    private func grokWorld(_ outcome: GrokProtocolOutcome) -> NudgeWorld {
        let world = NudgeWorld()
        world.agent = .grokBuild
        world.app = .grok
        world.screen = GrokIdleScreen.rows
        world.protocolOutcome = outcome
        return world
    }

    private var line: String { GrokMessageNote.typedLine(entryName: "rafu") }

    @Test("sent: the line goes by protocol, nothing is typed, the batch is marked")
    func sent() async {
        let world = grokWorld(.sent)
        world.screen = GrokIdleScreen.recap
        world.nudge.waitingChanged(world.id)
        await world.finishProtocol()
        #expect(world.protocolLines == [line])
        #expect(world.typed.isEmpty)
        #expect(world.spaces == 0)
        #expect(world.notice == nil)
        #expect(world.scheduled.last?.delay == AntigravityMessageNudge.confirmWait)
        // One line for each batch.
        world.nudge.evaluate(world.id)
        #expect(world.protocolLines.count == 1)
        #expect(world.typed.isEmpty)
    }

    @Test("unavailable: the typed line after the screen check")
    func unavailableTypes() async {
        let world = grokWorld(.unavailable("lease=0"))
        world.nudge.waitingChanged(world.id)
        await world.finishProtocol()
        #expect(world.protocolLines.count == 1)
        #expect(world.typed == [line])
        #expect(world.notice == nil)

        let busy = grokWorld(.unavailable("version"))
        busy.screen = GrokIdleScreen.typed
        busy.nudge.waitingChanged(busy.id)
        await busy.finishProtocol()
        #expect(busy.typed.isEmpty)
        #expect(busy.notice != nil)
        #expect(busy.hasWait(AntigravityMessageNudge.retryDelays[0]))
    }

    @Test("An unchecked grok version: the notice names it until the batch ends")
    func uncheckedVersion() async {
        let sentence =
            "1 message waits. Grok Build updated to version 2.0.25. Rafu did not check direct delivery for this version, so it types the note at the empty prompt."
        let world = grokWorld(.unavailable("version=2.0.25"))
        world.screen = GrokIdleScreen.typed
        world.nudge.waitingChanged(world.id)
        await world.finishProtocol()
        #expect(world.typed.isEmpty)
        #expect(world.notice?.text == sentence)
        // The prompt is empty again: the line goes, and the notice with it.
        world.screen = GrokIdleScreen.rows
        world.run(delay: AntigravityMessageNudge.retryDelays[0])
        await world.finishProtocol()
        #expect(world.typed == [line])
        #expect(world.notice == nil)
        world.waiting = 0
        world.nudge.waitingChanged(world.id)
        world.protocolOutcome = .notIdle(GrokDaemonSchema.SessionStatus.awaitingInput)
        world.waiting = 1
        world.nudge.waitingChanged(world.id)
        await world.finishProtocol()
        #expect(world.notice?.text == "1 message waits.")

        // A Deliver that types nothing brings the open notice up to date.
        let manual = grokWorld(.unavailable("version=2.0.25"))
        manual.setting = .init(tellsIdleAgent: false, mode: .ask)
        manual.screen = GrokIdleScreen.typed
        manual.nudge.waitingChanged(manual.id)
        #expect(manual.notice?.text == "1 message waits.")
        #expect(manual.nudge.deliver(manual.id))
        await manual.finishProtocol()
        #expect(manual.typed.isEmpty)
        #expect(manual.notice?.text == sentence)
        #expect(
            manual.nudge.deliverProblemText(for: manual.id)?.contains("did not recognise") == true)
        // With no version in the reason the notice has no version sentence.
        let unknown = grokWorld(.unavailable("version"))
        unknown.screen = GrokIdleScreen.typed
        unknown.nudge.waitingChanged(unknown.id)
        await unknown.finishProtocol()
        #expect(unknown.notice?.text == "1 message waits.")
    }

    @Test("state: nothing typed, the notice, and a second look later")
    func notIdle() async {
        let world = grokWorld(.notIdle(GrokDaemonSchema.SessionStatus.awaitingInput))
        world.nudge.waitingChanged(world.id)
        await world.finishProtocol()
        #expect(world.typed.isEmpty)
        #expect(world.notice != nil)
        #expect(world.hasWait(AntigravityMessageNudge.retryDelays[0]))
        // The second look tries the protocol again.
        world.protocolOutcome = .sent
        world.run(delay: AntigravityMessageNudge.retryDelays[0])
        await world.finishProtocol()
        #expect(world.protocolLines.count == 2)
        #expect(world.typed.isEmpty)
        #expect(world.notice == nil)
    }

    @Test("uncertain: nothing typed, the notice, never a second line for the batch")
    func uncertain() async {
        let world = grokWorld(.uncertain("timeout"))
        world.nudge.waitingChanged(world.id)
        await world.finishProtocol()
        #expect(world.typed.isEmpty)
        #expect(world.notice != nil)
        #expect(!world.hasWait(AntigravityMessageNudge.retryDelays[0]))
        world.nudge.evaluate(world.id)
        world.nudge.statusChanged(world.id)
        #expect(world.protocolLines.count == 1)
        #expect(world.typed.isEmpty)
    }

    @Test("No second run while one is pending; evaluate does not cancel it")
    func onePending() async {
        let world = grokWorld(.sent)
        world.holdsProtocol = true
        world.nudge.waitingChanged(world.id)
        await world.untilHeld()
        world.nudge.evaluate(world.id)
        world.nudge.statusChanged(world.id)
        #expect(world.nudge.deliver(world.id))
        world.releaseProtocol()
        await world.finishProtocol()
        #expect(world.protocolLines.count == 1)
        #expect(world.typed.isEmpty)
        #expect(world.notice == nil)
    }

    @Test("A batch end cancels the pending run; its outcome is dropped")
    func batchEndCancels() async {
        let world = grokWorld(.sent)
        world.holdsProtocol = true
        world.nudge.waitingChanged(world.id)
        await world.untilHeld()
        let task = world.nudge.protocolRunTask(world.id)
        world.waiting = 0
        world.nudge.waitingChanged(world.id)
        #expect(world.nudge.protocolRunTask(world.id) == nil)
        world.releaseProtocol()
        await task?.value
        #expect(task?.isCancelled == true)
        #expect(!world.hasWait(AntigravityMessageNudge.confirmWait))
        // A new batch starts a new run.
        world.holdsProtocol = false
        world.waiting = 1
        world.nudge.waitingChanged(world.id)
        await world.finishProtocol()
        #expect(world.protocolLines.count == 2)
    }

    @Test("A protocol batch with no newer status opens the notice and sends nothing more")
    func unconfirmed() async {
        let world = grokWorld(.sent)
        world.nudge.waitingChanged(world.id)
        await world.finishProtocol()
        world.run(delay: AntigravityMessageNudge.confirmWait)
        #expect(world.notice != nil)
        #expect(world.protocolLines.count == 1)
        #expect(world.typed.isEmpty)
        #expect(world.nudge.protocolRunTask(world.id) == nil)
    }

    @Test("Deliver: sent by protocol; unavailable types; state gives the reason")
    func deliver() async {
        let world = grokWorld(.sent)
        world.setting = .init(tellsIdleAgent: false, mode: .ask)
        world.nudge.waitingChanged(world.id)
        #expect(world.protocolLines.isEmpty)
        #expect(world.nudge.deliver(world.id))
        await world.finishProtocol()
        #expect(world.protocolLines == [line])
        #expect(world.typed.isEmpty)
        #expect(world.notice == nil)
        #expect(!world.nudge.deliverFails(world.id))

        let fallback = grokWorld(.unavailable("socket-missing"))
        fallback.setting = .init(tellsIdleAgent: false, mode: .ask)
        #expect(fallback.nudge.deliver(fallback.id))
        await fallback.finishProtocol()
        #expect(fallback.typed == [line])

        let busy = grokWorld(.notIdle(GrokDaemonSchema.SessionStatus.running))
        busy.setting = .init(tellsIdleAgent: false, mode: .ask)
        #expect(busy.nudge.deliver(busy.id))
        await busy.finishProtocol()
        #expect(busy.typed.isEmpty)
        #expect(busy.nudge.deliverFails(busy.id))
        // The answer comes after the click, so the view needs the reason later.
        #expect(busy.nudge.deliverProblemText(for: busy.id)?.hasPrefix("Grok Build works") == true)

        let unsure = grokWorld(.uncertain("http2"))
        unsure.setting = .init(tellsIdleAgent: false, mode: .ask)
        #expect(unsure.nudge.deliver(unsure.id))
        await unsure.finishProtocol()
        #expect(unsure.typed.isEmpty)
        #expect(unsure.nudge.deliverProblems[unsure.id] == .uncertain)
        #expect(unsure.notice != nil)
    }

    @Test("The checks before the route still hold: a working agent or a key gets no run")
    func checksFirst() async {
        let working = grokWorld(.sent)
        working.state = .working
        working.nudge.waitingChanged(working.id)
        #expect(working.nudge.protocolRunTask(working.id) == nil)
        let key = grokWorld(.sent)
        key.lastKey = key.date
        key.nudge.waitingChanged(key.id)
        #expect(key.nudge.protocolRunTask(key.id) == nil)
        let off = grokWorld(.sent)
        off.setting = .init(tellsIdleAgent: false, mode: .ask)
        off.nudge.waitingChanged(off.id)
        #expect(off.nudge.protocolRunTask(off.id) == nil)
        #expect(working.protocolLines.isEmpty && key.protocolLines.isEmpty)
        #expect(off.protocolLines.isEmpty)
    }

    @Test("agy never uses the route")
    func agyNeverUsesRoute() async {
        let world = NudgeWorld()
        world.protocolOutcome = .sent
        world.nudge.waitingChanged(world.id)
        #expect(world.nudge.protocolRunTask(world.id) == nil)
        #expect(world.protocolLines.isEmpty)
        #expect(world.typed == [AntigravityMessageNote.typedLine(entryName: "rafu")])
        world.waiting = 0
        world.nudge.waitingChanged(world.id)
        world.waiting = 1
        #expect(world.nudge.deliver(world.id))
        #expect(world.protocolLines.isEmpty)
    }

    @Test("Step 9: a restarted terminal makes the result uncertain or unavailable")
    func generationSettles() {
        #expect(GrokProtocolRoute.settle(.sent, sameGeneration: true) == .sent)
        #expect(
            GrokProtocolRoute.settle(.sent, sameGeneration: false) == .uncertain("target-changed"))
        #expect(
            GrokProtocolRoute.settle(.unavailable("lease=0"), sameGeneration: false)
                == .unavailable("target-changed"))
    }

    @Test("A terminal with no live grok has no protocol target")
    func noTarget() {
        let controller = WorkspaceTerminalController(
            index: 1, startingDirectory: "/tmp",
            shell: TerminalShell(path: "/bin/zsh", name: "zsh", isDefault: true))
        #expect(controller.grokForegroundTarget() == nil)
        controller.markRunningForTesting()
        controller.noteForeground(.agent(.grokBuild))
        // Grok Build is the terminal's agent, but no view owns a PTY.
        #expect(controller.grokForegroundTarget() == nil)
    }
}

/// The background pull of `agy` (`rafu-wait-messages`): the typed line is
/// the backup while a waiter is registered, and a leftover OSC `working`
/// reads by the hook session.
@Suite("Antigravity message nudge with a message waiter")
@MainActor
struct AntigravityMessageWaiterNudgeTests {
    @Test("A registered waiter holds the line back and looks again after 10 s")
    func waiterHoldsTheLine() {
        let world = NudgeWorld()
        world.waiterHolds = true
        world.nudge.waitingChanged(world.id)
        #expect(world.typed.isEmpty)
        #expect(world.notice == nil)
        #expect(world.hasWait(AntigravityMessageNudge.confirmWait))
        // Still registered: one more look, nothing typed.
        world.run(delay: AntigravityMessageNudge.confirmWait)
        #expect(world.typed.isEmpty)
        #expect(world.hasWait(AntigravityMessageNudge.confirmWait))
        // The waiter is lost: the typed line goes out as today.
        world.waiterHolds = false
        world.run(delay: AntigravityMessageNudge.confirmWait)
        #expect(world.typed.count == 1)
    }

    @Test("A Grok Build terminal is never held by a waiter")
    func grokIgnoresTheWaiter() {
        let world = NudgeWorld()
        world.agent = .grokBuild
        world.app = .grok
        world.screen = GrokIdleScreen.rows
        world.waiterHolds = true
        world.nudge.waitingChanged(world.id)
        #expect(world.typed.count == 1)
    }

    @Test("Working with a recent waiter passes the idle check for agy, not for Grok Build")
    func workingWithWaiterIsIdleForAgyOnly() {
        let world = NudgeWorld()
        world.state = .working
        #expect(AntigravityMessageNudge.idleAgent(world.terminal) == nil)
        world.waiterIdleSince = world.date.addingTimeInterval(-30)
        #expect(AntigravityMessageNudge.idleAgent(world.terminal) == .antigravity)
        world.agent = .grokBuild
        world.app = .grok
        #expect(AntigravityMessageNudge.idleAgent(world.terminal) == nil)
        // A question is never idle.
        world.agent = .antigravity
        world.app = .antigravity
        world.state = .blocked
        #expect(AntigravityMessageNudge.idleAgent(world.terminal) == nil)
    }

    @Test("After a lost waiter the line goes out on a leftover working; the screen rule stays")
    func leftoverWorkingTypesOnlyOnTheIdleScreen() {
        let world = NudgeWorld()
        world.state = .working
        world.statusAt = world.date
        world.waiterIdleSince = world.date.addingTimeInterval(-30)
        world.screen = busyScreen
        world.nudge.waitingChanged(world.id)
        #expect(world.typed.isEmpty)
        world.screen = idleScreen
        world.nudge.statusChanged(world.id)
        #expect(world.typed.count == 1)
    }

    @Test("The idle spell of a leftover working counts from the newest hook event")
    func idleSpellFromHookTime() {
        let world = NudgeWorld()
        world.state = .working
        world.statusAt = world.date.addingTimeInterval(-600)
        world.waiterIdleSince = world.date.addingTimeInterval(-2)
        world.nudge.waitingChanged(world.id)
        #expect(world.typed.isEmpty)
        #expect(world.hasWait(AntigravityMessageNudge.idleWait - 2))
        world.run(delay: AntigravityMessageNudge.idleWait - 2)
        #expect(world.typed.count == 1)
    }
}

/// A Grok Build idle screen and the same screen with text in the input.
private enum GrokIdleScreen {
    static let frameTop = "  ╭" + String(repeating: "─", count: 40) + "╮"
    static let frameBottom = "  ╰" + String(repeating: "─", count: 22) + " Grok 4.7 (high) ─╯"
    static let rows = [
        "    Worked for 22s", "", frameTop, "  │ ❯" + String(repeating: " ", count: 37) + "│",
        frameBottom, "", "  Shift+Tab:mode  │  Ctrl+x:shortcuts            [unified]", "",
    ]
    /// The bottom rows of the idle session recap (`grok` 2.0.21): focus in
    /// the scrollback.
    static let recap = [
        "     ◆ Recap", "     The patch is in and the tests pass.", "", frameTop,
        "  │ ❯ Build anything" + String(repeating: " ", count: 23) + "│",
        "  ╰" + String(repeating: "─", count: 15) + " Auto · always-approve ─╯", "",
        "  Ctrl+e:expand thinking  │  Space:prompt            [unified]", "",
    ]
    static let typed = [
        "    Worked for 22s", "", frameTop, "  │ ❯ hi" + String(repeating: " ", count: 34) + "│",
        frameBottom, "",
        "  Enter:send  │  Opt+Enter:newline  │  Shift+Tab:mode  │  Ctrl+x:shortcuts", "",
    ]
}
