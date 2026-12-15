import Foundation
import RafuWidgetShared
import Testing

// Live Activity contract: the four states, the user's order and on/off set,
// and the resolver that picks the state to show. Pure; nothing here touches
// ActivityKit or `UserDefaults`.

typealias LiveActivityKind = RafuActivityScene.Kind

private func settings(_ order: [LiveActivityKind], off: Set<LiveActivityKind> = [])
    -> RafuActivitySceneSettings
{
    RafuActivitySceneSettings(order: order, off: off)
}

private func inputs(_ kinds: Set<LiveActivityKind>) -> RafuActivitySceneInputs {
    RafuActivitySceneInputs(withContent: kinds)
}

@Suite struct LiveActivitySceneResolverTests {
    private let everything: Set<LiveActivityKind> = [.request, .meeting, .agents, .usage]

    @Test func defaultOrderPicksTheRequestFirst() {
        let kind = RafuActivitySceneResolver.resolve(settings: .default, inputs: inputs(everything))
        #expect(kind == .request)
    }

    @Test func defaultOrderFallsThroughToTheFirstKindWithContent() {
        let resolve = { (kinds: Set<LiveActivityKind>) in
            RafuActivitySceneResolver.resolve(settings: .default, inputs: inputs(kinds))
        }
        #expect(resolve([.meeting, .agents, .usage]) == .meeting)
        #expect(resolve([.agents, .usage]) == .agents)
        #expect(resolve([.usage]) == .usage)
    }

    @Test(arguments: [
        [LiveActivityKind.usage, .agents, .meeting, .request],
        [LiveActivityKind.meeting, .usage, .request, .agents],
        [LiveActivityKind.agents, .request, .usage, .meeting],
    ])
    func customOrderPicksItsFirstKind(order: [LiveActivityKind]) {
        let kind = RafuActivitySceneResolver.resolve(
            settings: settings(order), inputs: inputs(everything))
        #expect(kind == order[0])
        let withoutFirst = everything.subtracting([order[0]])
        let next = RafuActivitySceneResolver.resolve(
            settings: settings(order), inputs: inputs(withoutFirst))
        #expect(next == order[1])
    }

    @Test(arguments: [LiveActivityKind.request, .meeting, .agents, .usage])
    func aKindThatIsOffIsNeverReturned(off: LiveActivityKind) {
        let all = settings(LiveActivityKind.choosable, off: [off])
        let withAll = RafuActivitySceneResolver.resolve(settings: all, inputs: inputs(everything))
        #expect(withAll != off)
        // Also when it is the only kind with content: the quiet face, or nil.
        let alone = RafuActivitySceneResolver.resolve(settings: all, inputs: inputs([off]))
        #expect(alone == .idle)
        let aloneNoKeepAlive = RafuActivitySceneResolver.resolve(
            settings: all, inputs: inputs([off]), keepsAliveWhenIdle: false)
        #expect(aloneNoKeepAlive == nil)
    }

    @Test(arguments: [true, false])
    func allOffGivesNil(keepsAlive: Bool) {
        let allOff = settings(LiveActivityKind.choosable, off: Set(LiveActivityKind.choosable))
        #expect(allOff.allOff)
        let kind = RafuActivitySceneResolver.resolve(
            settings: allOff, inputs: inputs(everything), keepsAliveWhenIdle: keepsAlive)
        #expect(kind == nil)
    }

    @Test func noContentGivesTheIdleFaceOnlyWhenKeepingAlive() {
        #expect(
            RafuActivitySceneResolver.resolve(settings: .default, inputs: .none) == .idle)
        #expect(
            RafuActivitySceneResolver.resolve(
                settings: .default, inputs: .none, keepsAliveWhenIdle: false) == nil)
    }

    @Test func idleIsNeverAnInput() {
        let only = RafuActivitySceneInputs(withContent: [.idle])
        #expect(only.withContent.isEmpty)
        #expect(
            RafuActivitySceneResolver.resolve(
                settings: .default, inputs: only, keepsAliveWhenIdle: false) == nil)
    }

    @Test func inputsComeFromTheParts() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let request = RafuActivityState.RequestPart(
            slot: 0, agentID: "codex", terminalTitle: "t", kind: .command, summary: nil,
            offersDeny: true, offersAllow: false, offersSession: false)
        let stoppedMeeting = RafuActivityState.MeetingPart(started: nil)
        let waitingRuns = RafuActivityState.RunsPart(rows: [
            .init(agentID: "codex", terminalTitle: "t", phase: .waiting, since: now)
        ])
        let noPercent = RafuActivityState.UsagePart(agents: [
            .init(id: "claude", name: "Claude", session: nil, weekly: nil)
        ])
        let quiet = RafuActivitySceneInputs(
            request: nil, meeting: stoppedMeeting, runs: waitingRuns, usage: noPercent)
        #expect(quiet.withContent.isEmpty)

        let busy = RafuActivitySceneInputs(
            request: request,
            meeting: .init(started: now, paused: true, pausedElapsed: 30),
            runs: .init(rows: waitingRuns.rows, finished: "codex"),
            usage: .init(agents: [.init(id: "claude", name: "Claude", session: 4, weekly: nil)]))
        #expect(busy.withContent == [.request, .meeting, .agents, .usage])
        #expect(
            RafuActivitySceneInputs(
                request: nil, meeting: .init(started: nil, summaryReady: true), runs: nil,
                usage: nil
            ).withContent == [.meeting])
    }
}

@Suite struct LiveActivitySceneSettingsTests {
    @Test func defaultIsAllFourOnInOrder() {
        let value = RafuActivitySceneSettings.default
        #expect(value.order == [.request, .meeting, .agents, .usage])
        #expect(value.off.isEmpty)
        #expect(value.enabledOrder == [.request, .meeting, .agents, .usage])
        #expect(RafuActivitySceneSettings.storageKey == "liveActivity.scenes")
    }

    @Test func movesUpAndDownAndStopsAtTheEnds() {
        var value = RafuActivitySceneSettings.default
        value.moveUp(.usage)
        #expect(value.order == [.request, .meeting, .usage, .agents])
        value.moveDown(.request)
        #expect(value.order == [.meeting, .request, .usage, .agents])
        value.moveUp(.meeting)
        #expect(value.order == [.meeting, .request, .usage, .agents])
        value.moveDown(.agents)
        #expect(value.order == [.meeting, .request, .usage, .agents])
        #expect(!value.canMoveUp(.meeting))
        #expect(value.canMoveDown(.meeting))
        #expect(value.canMoveUp(.agents))
        #expect(!value.canMoveDown(.agents))
        #expect(!value.canMoveUp(.idle))
        #expect(!value.canMoveDown(.idle))
    }

    @Test func movesLikeListOnMove() {
        var value = RafuActivitySceneSettings.default
        // Drag "request" to the end.
        value.move(fromOffsets: IndexSet(integer: 0), toOffset: 4)
        #expect(value.order == [.meeting, .agents, .usage, .request])
        // Drag "usage" to the top.
        value.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        #expect(value.order == [.usage, .meeting, .agents, .request])
        // Two rows at once, and an index out of range is ignored.
        value.move(fromOffsets: IndexSet([0, 3, 9]), toOffset: 2)
        #expect(value.order == [.meeting, .usage, .request, .agents])
        value.move(fromOffsets: IndexSet(integer: 9), toOffset: 0)
        #expect(value.order == [.meeting, .usage, .request, .agents])
    }

    @Test func togglesAndSetsOn() {
        var value = RafuActivitySceneSettings.default
        value.toggle(.meeting)
        #expect(!value.isOn(.meeting))
        #expect(value.enabledOrder == [.request, .agents, .usage])
        value.toggle(.meeting)
        #expect(value.isOn(.meeting))
        value.setOn(false, for: .usage)
        value.setOn(false, for: .usage)
        #expect(value.off == [.usage])
        value.setOn(false, for: .idle)
        #expect(value.off == [.usage])
        #expect(!value.isOn(.idle))
        // Turning a state off keeps its place in the order.
        #expect(value.order == LiveActivityKind.choosable)
        #expect(value.position(of: .usage) == 3)
    }

    @Test func normalizedRemovesDoublesAndIdleAndAddsMissingKinds() {
        let value = settings([.usage, .idle, .usage, .request], off: [.idle, .agents]).normalized()
        // meeting (default index 1) and agents (default index 2) come back.
        #expect(value.order == [.usage, .meeting, .agents, .request])
        #expect(value.off == [.agents])
        #expect(settings([]).normalized() == .default)
    }

    @Test func decodingDropsUnknownKindsAndRestoresMissingOnes() {
        let json = #"{"order":["agents","hologram","usage","agents"],"off":["usage","hologram"]}"#
        let value = RafuActivitySceneSettings.decode(Data(json.utf8))
        // request (default index 0) and meeting (default index 1) come back
        // at their default places; agents stays before usage.
        #expect(value.order == [.request, .meeting, .agents, .usage])
        #expect(value.off == [.usage])
    }

    @Test(arguments: [
        nil, Data(), Data("not json".utf8), Data(#"{"order":5}"#.utf8), Data("[]".utf8),
    ])
    func badDataReadsAsTheDefault(data: Data?) {
        #expect(RafuActivitySceneSettings.decode(data) == .default)
    }

    @Test func missingFieldsReadAsTheDefaults() {
        #expect(RafuActivitySceneSettings.decode(Data("{}".utf8)) == .default)
        let onlyOff = RafuActivitySceneSettings.decode(Data(#"{"off":["meeting"]}"#.utf8))
        #expect(onlyOff.order == LiveActivityKind.choosable)
        #expect(onlyOff.off == [.meeting])
    }

    @Test func roundTripsThroughJSONDeterministically() throws {
        var value = RafuActivitySceneSettings.default
        value.moveUp(.usage)
        value.setOn(false, for: .agents)
        value.setOn(false, for: .request)
        let data = value.encoded()
        #expect(RafuActivitySceneSettings.decode(data) == value)
        #expect(
            String(decoding: data, as: UTF8.self)
                == #"{"off":["request","agents"],"order":["request","meeting","usage","agents"]}"#)
        // The same value always gives the same bytes.
        #expect(value.encoded() == value.encoded())
    }
}
