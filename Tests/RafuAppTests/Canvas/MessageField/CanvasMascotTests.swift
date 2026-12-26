import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Mascot of the board")
@MainActor
struct CanvasMascotTests {
    private typealias Rule = CanvasMascotRule
    private let agents = ChatFixtures.agents

    @Test("One mascot: the agent of the user, or an agent that needs an approval")
    func rule() {
        let (claude, codex, neon) = (ChatFixtures.claude, ChatFixtures.codex, ChatFixtures.neon)
        #expect(Rule.resolve(messaged: nil, agents: [claude, codex]) == nil)
        #expect(
            Rule.resolve(messaged: codex.id, agents: [claude, codex])
                == Rule(card: codex.id, mood: .done))
        // An approval takes it, also with no agent of the user.
        #expect(Rule.resolve(messaged: codex.id, agents: agents)?.card == neon.id)
        #expect(Rule.resolve(messaged: nil, agents: agents) == Rule(card: neon.id, mood: .needsYou))
        // Two that wait: the one of the user, else the first one.
        let second = ChatFixtures.agent(
            "Second", cli: .codex, program: .codex, status: .needsYou(.approval))
        #expect(Rule.resolve(messaged: second.id, agents: agents + [second])?.card == second.id)
        #expect(Rule.resolve(messaged: claude.id, agents: agents + [second])?.card == neon.id)
        // The card is gone.
        #expect(Rule.resolve(messaged: CanvasCardID(), agents: [claude]) == nil)
    }

    @Test("The mood has the state of the agent")
    func moods() {
        #expect(CanvasMascotMood(.working) == .working)
        #expect(CanvasMascotMood(.needsYou(.approval)) == .needsYou)
        #expect(CanvasMascotMood(.failed) == .needsYou)
        #expect(CanvasMascotMood(.doneUnread) == .done)
        #expect(CanvasMascotMood(.done) == .done)
        #expect(CanvasMascotMood(.stopped) == .asleep)
        #expect(CanvasMascotMood(.inactive) == .asleep)
        #expect(CanvasMascotMood(nil) == .asleep)
        #expect(CanvasMascotMood(nil, isStarting: true) == .working)
    }

    @Test("It walks to a new card and hops for a new state, only at Full and by the pointer")
    func motions() {
        let old = Rule(card: CanvasCardID(), mood: .working)
        let next = Rule(card: CanvasCardID(), mood: .working)
        let asks = Rule(card: old.card, mood: .needsYou)
        let done = Rule(card: old.card, mood: .done)
        func motion(
            _ from: Rule?, _ to: Rule?, _ level: RafuMotionLevel = .full, key: Bool = false
        ) -> CanvasMascotMotion? {
            .resolve(from: from, to: to, level: level, isKeyboard: key)
        }
        #expect(motion(nil, old) == .walk)
        #expect(motion(old, next) == .walk)
        #expect(motion(old, asks) == .hop(2))
        #expect(motion(old, done) == .hop(1))
        #expect(motion(old, old) == nil)
        #expect(motion(old, nil) == nil)
        for level in [RafuMotionLevel.calm, .off] {
            #expect(motion(nil, old, level) == nil)
            #expect(motion(old, asks, level) == nil)
        }
        #expect(motion(nil, old, key: true) == nil)
    }

    @Test("Each motion ends at rest", arguments: [CanvasMascotMotion.walk, .hop(1), .hop(2)])
    func ends(_ motion: CanvasMascotMotion) {
        #expect(motion.pose(at: 1) == .rest)
        #expect(motion.duration <= 0.75)
        var highest = 0.0
        for step in 0...100 {
            let pose = motion.pose(at: Double(step) / 100)
            #expect((0...1).contains(pose.way))
            #expect((0...7).contains(pose.lift))
            highest = max(highest, pose.lift)
        }
        #expect(highest > 1)
        if motion == .walk {
            #expect(motion.pose(at: 0).way == 1)
            #expect(abs(motion.pose(at: 0.5).way - 0.5) < 0.001)
        }
    }

    @Test("It keeps its place near the right end, and a size that a person can see")
    func metrics() {
        typealias Metrics = CanvasMascotMetrics
        #expect(Metrics.restOffset(cardWidth: 420) == 292)
        #expect(Metrics.walkLength(cardWidth: 420) == 284)
        #expect(Metrics.restOffset(cardWidth: 100) == 0)
        #expect(Metrics.walkLength(cardWidth: 100) == 0)
        #expect(Metrics.scale(zoom: 1) == 1)
        #expect(abs(Metrics.scale(zoom: 0.5) - 1.44) < 0.001)
        #expect(Metrics.scale(zoom: 0.1) == 2.2)
    }
}
