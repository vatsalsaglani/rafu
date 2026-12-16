import Foundation
import RafuWidgetShared
import Testing

// Live Activity contract: the content state the app pushes to macOS. Its
// size limit, the fields it may never hold, and the usage mapping from the
// widget snapshot. Synthetic data only.

private let stateNow = Date(timeIntervalSince1970: 1_800_000_000)
private let minute: TimeInterval = 60
private let hour: TimeInterval = 3_600

private func window(_ label: String, _ used: Double, minutes: Int?, resets: TimeInterval = hour)
    -> WidgetUsageSnapshot.Window
{
    WidgetUsageSnapshot.Window(
        label: label, usedPercent: used, resetsAt: stateNow.addingTimeInterval(resets),
        windowMinutes: minutes)
}

private func provider(
    _ id: String, _ windows: [WidgetUsageSnapshot.Window], stale: Bool = false,
    observedAt: Date = stateNow, account: String? = nil
) -> WidgetUsageSnapshot.Provider {
    let base = RafuActivityPresentation.baseAgentID(id)
    return WidgetUsageSnapshot.Provider(
        id: id, displayName: base.prefix(1).uppercased() + base.dropFirst(), observedAt: observedAt,
        isStale: stale, windows: windows, source: "providerAPI", accountLabel: account)
}

private func snapshot(
    _ providers: [WidgetUsageSnapshot.Provider], mode: String = "used", sample: Bool = false
) -> WidgetUsageSnapshot {
    WidgetUsageSnapshot(
        writtenAt: stateNow, displayMode: mode, palette: "color", isSample: sample,
        providers: providers)
}

/// Every field at its longest, each free-text character 4 bytes of UTF-8.
private func worstCaseState() -> RafuActivityState {
    let wide = String(repeating: "😀", count: 500)
    let agents = (0..<10).map { index in
        RafuActivityState.UsagePart.Agent(
            id: "antigravity.1234567\(index)",
            name: RafuActivityPresentation.oneLine(wide, limit: RafuActivityPresentation.nameLimit)
                .text,
            session: 100, weekly: 100,
            sessionReset: stateNow.addingTimeInterval(4.9 * hour + 0.123_456),
            weeklyReset: stateNow.addingTimeInterval(160 * hour + 0.654_321), stale: true)
    }
    let facts = RafuActivityPresentation.RequestFacts(
        agentID: "antigravity", terminalTitle: wide, kind: .permissions, text: wide,
        terminalOnly: false, permitsAccept: true, permitsAcceptForSession: true,
        permitsDecline: true)
    let rows = (0..<10).map { index in
        RafuActivityState.RunsPart.Row(
            agentID: "antigravity",
            terminalTitle: RafuActivityPresentation.oneLine(
                wide, limit: RafuActivityPresentation.titleLimit
            ).text,
            phase: .waiting, since: stateNow.addingTimeInterval(-Double(index) * 1_234.567_89))
    }
    return RafuActivityState(
        scene: .request,
        usage: .init(agents: agents, showsRemaining: true),
        request: RafuActivityPresentation.requestPart(
            facts, slot: 2, showsText: true, sending: true),
        meeting: .init(
            started: stateNow.addingTimeInterval(-7_654.321), paused: true,
            pausedElapsed: 99_999_999, summaryReady: true),
        runs: .init(rows: rows, finished: "antigravity"),
        page: 99_999, showsControls: true,
        wordmark: RafuActivityWordmark.sanitized("😀" + String(repeating: "\u{0301}", count: 40)),
        writtenAt: stateNow.addingTimeInterval(0.987_654))
}

/// Every key name in a JSON value, at every depth.
private func keys(in value: Any) -> Set<String> {
    if let object = value as? [String: Any] {
        return object.reduce(into: Set(object.keys)) { $0.formUnion(keys(in: $1.value)) }
    }
    if let array = value as? [Any] {
        return array.reduce(into: Set<String>()) { $0.formUnion(keys(in: $1)) }
    }
    return []
}

@Suite struct LiveActivityStateTests {
    @Test func worstCaseEncodesBelowThreeThousandBytes() throws {
        let state = worstCaseState()
        #expect(state.usage?.agents.count == 4)
        #expect(state.runs?.rows.count == 4)
        for strategy in [
            JSONEncoder.DateEncodingStrategy.deferredToDate, .iso8601, .secondsSince1970,
        ] {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = strategy
            let size = try encoder.encode(state).count
            #expect(size < 3_000, "worst case is \(size) bytes")
        }
        let plist = try PropertyListEncoder().encode(state)
        #expect(plist.count < 3_000, "worst case is \(plist.count) bytes as a binary plist")
    }

    @Test func roundTripsThroughJSON() throws {
        let state = worstCaseState()
        let decoded = try JSONDecoder().decode(
            RafuActivityState.self, from: JSONEncoder().encode(state))
        #expect(decoded == state)
        let idle = RafuActivityState.idle(writtenAt: stateNow)
        let decodedIdle = try JSONDecoder().decode(
            RafuActivityState.self, from: JSONEncoder().encode(idle))
        #expect(decodedIdle == idle)
        #expect(decodedIdle.scene == .idle)
        #expect(!decodedIdle.showsControls)
    }

    @Test func hasNoPathEmailMessageOrCredentialField() throws {
        let object = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(worstCaseState()))
        let names = keys(in: object).map { $0.lowercased() }
        let forbidden = [
            "path", "folder", "directory", "detail", "email", "handle", "account", "message",
            "token", "key", "secret", "password", "credential", "transcript", "title", "plan",
            "question", "diff", "text", "body", "url",
        ]
        for name in names {
            for word in forbidden where name.contains(word) {
                // The terminal title is the one title the state may carry.
                if name == "terminaltitle" { continue }
                Issue.record("state field \(name) contains \(word)")
            }
        }
        #expect(names.contains("terminaltitle"))
        // The full key list, so a new field is a reviewed change.
        #expect(
            Set(names) == [
                "scene", "usage", "agents", "showsremaining", "i", "n", "s", "w", "sr", "wr", "x",
                "request", "slot", "agentid", "terminaltitle", "kind", "summary", "offersdeny",
                "offersallow", "offerssession", "sending", "meeting", "started", "paused",
                "pausedelapsed", "summaryready", "runs", "rows", "a", "t", "p", "d", "finished",
                "page", "showscontrols", "wordmark", "writtenat",
            ])
    }

    @Test func worstCaseWordmarkIsAtItsLimit() throws {
        let wordmark = try #require(worstCaseState().wordmark)
        #expect(wordmark.unicodeScalars.count == RafuActivityWordmark.maxScalars)
    }

    @Test func stateWithoutWordmarkDecodesWithNoName() throws {
        var state = RafuActivityState.idle(writtenAt: stateNow)
        state.wordmark = "ab"
        let data = try JSONEncoder().encode(state)
        var object = try #require(
            try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["wordmark"] as? String == "ab")
        object.removeValue(forKey: "wordmark")
        let old = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(RafuActivityState.self, from: old)
        #expect(decoded.wordmark == nil)
        #expect(decoded.scene == .idle)
        // No name sends no key.
        let idle = try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(RafuActivityState.idle(writtenAt: stateNow)))
        #expect(!keys(in: idle).contains("wordmark"))
    }

    @Test func worstCaseQuestionSetEncodesBelowThreeThousandBytes() throws {
        var state = worstCaseState()
        let wide = String(repeating: "😀", count: 500)
        state.request = RafuActivityPresentation.requestPart(
            .init(
                agentID: "antigravity", terminalTitle: wide, kind: .questions, text: wide,
                terminalOnly: false, permitsAccept: true, permitsAcceptForSession: true,
                permitsDecline: true, questionCount: 99),
            slot: 2, showsText: true, sending: true)
        #expect(state.request?.questionCount == 99)
        #expect(state.request?.offersAllow == false)
        let json = try JSONEncoder().encode(state)
        #expect(json.count < 3_000, "worst case is \(json.count) bytes")
        let plist = try PropertyListEncoder().encode(state)
        #expect(plist.count < 3_000, "worst case is \(plist.count) bytes as a binary plist")
        let decoded = try JSONDecoder().decode(RafuActivityState.self, from: json)
        #expect(decoded == state)
        // The count has a short key; no key names a question.
        let object = try JSONSerialization.jsonObject(with: json)
        let names = keys(in: object)
        #expect(names.contains("qn"))
        #expect(!names.contains { $0.lowercased().contains("question") })
    }

    @Test func pagesWrapAtBothEnds() {
        var state = RafuActivityState(
            scene: .usage,
            usage: .init(agents: [
                .init(id: "claude", name: "Claude", session: 1, weekly: 2),
                .init(id: "codex", name: "Codex", session: 3, weekly: nil),
            ]), writtenAt: stateNow)
        #expect(state.pageCount == 3)
        state = state.steppingPage(by: -1)
        #expect(state.page == 2)
        state = state.steppingPage(by: 1)
        #expect(state.page == 0)
        state = state.steppingPage(by: 4)
        #expect(state.page == 1)
        let empty = RafuActivityState.idle(writtenAt: stateNow).steppingPage(by: 1)
        #expect(empty.page == 0)
    }

    @Test func slotsGoZeroOneTwoZero() {
        let next = RafuActivityState.RequestPart.nextSlot
        #expect(next(0) == 1)
        #expect(next(1) == 2)
        #expect(next(2) == 0)
        #expect(next(-1) == 0)
    }
}

@Suite struct LiveActivityUsageMappingTests {
    @Test func mapsTheSessionAndWeeklyWindows() throws {
        let claude = provider(
            "claude",
            [
                window("7d", 41.4, minutes: 10_080, resets: 70 * hour),
                window("Fable 7d", 24, minutes: 10_080),
                window("5h", 62.6, minutes: 300, resets: 2 * hour),
            ])
        let part = try #require(
            RafuActivityState.UsagePart.make(snapshot: snapshot([claude]), now: stateNow))
        let agent = try #require(part.agents.first)
        #expect(agent.id == "claude")
        #expect(agent.name == "Claude")
        #expect(agent.session == 63)
        #expect(agent.weekly == 41)
        #expect(agent.sessionReset == stateNow.addingTimeInterval(2 * hour))
        #expect(agent.weeklyReset == stateNow.addingTimeInterval(70 * hour))
        #expect(!agent.stale)
        #expect(!part.showsRemaining)
    }

    @Test func findsWindowsByLabelWithoutMinutesAndFallsBackToTheFirst() throws {
        let labelled = provider(
            "codex", [window("5h", 8, minutes: nil), window("7d", 34, minutes: nil)])
        let monthly = provider("kimi", [window("monthly", 150, minutes: 43_200)])
        let part = try #require(
            RafuActivityState.UsagePart.make(
                snapshot: snapshot([labelled, monthly]), now: stateNow))
        #expect(part.agents.map(\.session) == [8, 100])
        #expect(part.agents.map(\.weekly) == [34, nil])
    }

    @Test func capsAtFourAgentsAndSkipsRowsWithoutAPercent() throws {
        let ids = ["claude", "codex", "grokBuild", "antigravity", "cline"]
        var providers = ids.map { provider($0, [window("5h", 10, minutes: 300)]) }
        providers.insert(provider("cursor", []), at: 1)
        let part = try #require(
            RafuActivityState.UsagePart.make(snapshot: snapshot(providers), now: stateNow))
        #expect(part.agents.map(\.id) == ["claude", "codex", "grokBuild", "antigravity"])
        #expect(
            RafuActivityState.UsagePart(agents: Array(repeating: part.agents[0], count: 9))
                .agents.count == 4)
    }

    @Test func keepsTheMostConstrainedProfileRows() throws {
        let providers = [
            provider("claude", [window("5h", 10, minutes: 300)], account: "Default"),
            provider("claude.aaaaaaaa", [window("5h", 90, minutes: 300)], account: "Work"),
            provider("codex", [window("5h", 50, minutes: 300)], account: "Default"),
            provider("codex.bbbbbbbb", [window("5h", 70, minutes: 300)], account: "Personal"),
            provider("grokBuild", [window("5h", 60, minutes: 300)]),
        ]
        let part = try #require(
            RafuActivityState.UsagePart.make(snapshot: snapshot(providers), now: stateNow))
        #expect(
            part.agents.map(\.id) == ["claude.aaaaaaaa", "codex", "codex.bbbbbbbb", "grokBuild"])
        #expect(part.agents[0].name == "Claude · Work")
    }

    @Test func marksStaleRows() throws {
        let providers = [
            provider("claude", [window("5h", 10, minutes: 300)], stale: true),
            provider(
                "codex", [window("5h", 10, minutes: 300)],
                observedAt: stateNow.addingTimeInterval(-21 * minute)),
            provider(
                "grokBuild", [window("5h", 10, minutes: 300)],
                observedAt: stateNow.addingTimeInterval(-19 * minute)),
        ]
        let part = try #require(
            RafuActivityState.UsagePart.make(snapshot: snapshot(providers), now: stateNow))
        #expect(part.agents.map(\.stale) == [true, true, false])
    }

    @Test func carriesTheDisplayMode() throws {
        let rows = [provider("claude", [window("5h", 30, minutes: 300)])]
        let remaining = try #require(
            RafuActivityState.UsagePart.make(
                snapshot: snapshot(rows, mode: "remaining"), now: stateNow))
        #expect(remaining.showsRemaining)
        #expect(remaining.agents[0].session == 30)
        let unknown = try #require(
            RafuActivityState.UsagePart.make(snapshot: snapshot(rows, mode: "odd"), now: stateNow))
        #expect(!unknown.showsRemaining)
    }

    @Test func givesNothingForSampleDataOrNoPercent() {
        let rows = [provider("claude", [window("5h", 30, minutes: 300)])]
        #expect(
            RafuActivityState.UsagePart.make(snapshot: snapshot(rows, sample: true), now: stateNow)
                == nil)
        #expect(RafuActivityState.UsagePart.make(snapshot: snapshot([]), now: stateNow) == nil)
        let nan = [provider("claude", [window("5h", .nan, minutes: 300)])]
        #expect(RafuActivityState.UsagePart.make(snapshot: snapshot(nan), now: stateNow) == nil)
    }

    @Test func clampsPercentagesAndCutsLongNames() throws {
        let long = WidgetUsageSnapshot.Provider(
            id: "claude", displayName: String(repeating: "N", count: 80), observedAt: stateNow,
            isStale: false,
            windows: [window("5h", -4, minutes: 300), window("7d", 180, minutes: 10_080)])
        let part = try #require(
            RafuActivityState.UsagePart.make(snapshot: snapshot([long]), now: stateNow))
        #expect(part.agents[0].session == 0)
        #expect(part.agents[0].weekly == 100)
        #expect(part.agents[0].name.unicodeScalars.count == RafuActivityPresentation.nameLimit)
        #expect(part.agents[0].name.hasSuffix("…"))
    }
}
