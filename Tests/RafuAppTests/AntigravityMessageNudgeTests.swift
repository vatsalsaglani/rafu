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
    var setting: AntigravityMessageNudge.EnsembleSetting? = .init(
        tellsIdleAgent: true, mode: .ask)
    private(set) var typed: [String] = []
    /// The pending waits, newest last. A test runs one by hand.
    private(set) var scheduled: [(delay: TimeInterval, work: @MainActor () -> Void)] = []
    let requests = AgentRequestStore()
    lazy var nudge = AntigravityMessageNudge(
        requests: requests,
        waiting: { [unowned self] in $0 == self.id ? self.waiting : 0 },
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
            })
    }

    var notice: CanvasAgentRequest? {
        requests.requests(for: id).first(where: AntigravityMessageNudge.isMessageNotice)
    }

    func runLastWait() {
        let wait = scheduled.removeLast()
        wait.work()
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

    @Test("Deliver works with the switch off; a failed check turns it into Open terminal")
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
        #expect(world.typed.count == 1)
        // The next change of state offers Deliver again.
        world.nudge.statusChanged(world.id)
        #expect(!world.nudge.deliverFails(world.id))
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
}

/// A Grok Build idle screen and the same screen with text in the input.
private enum GrokIdleScreen {
    static let frameTop = "  ╭" + String(repeating: "─", count: 40) + "╮"
    static let frameBottom = "  ╰" + String(repeating: "─", count: 22) + " Grok 4.7 (high) ─╯"
    static let rows = [
        "    Worked for 22s", "", frameTop, "  │ ❯" + String(repeating: " ", count: 37) + "│",
        frameBottom, "", "  Shift+Tab:mode  │  Ctrl+x:shortcuts            [unified]", "",
    ]
    static let typed = [
        "    Worked for 22s", "", frameTop, "  │ ❯ hi" + String(repeating: " ", count: 34) + "│",
        frameBottom, "",
        "  Enter:send  │  Opt+Enter:newline  │  Shift+Tab:mode  │  Ctrl+x:shortcuts", "",
    ]
}
