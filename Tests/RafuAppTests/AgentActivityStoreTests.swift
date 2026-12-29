import Foundation
import RafuCore
import Testing

@testable import RafuApp

private func hookEvent(
    _ name: String, session: String = "s", at seconds: TimeInterval, tool: String? = nil,
    subagent: String? = nil
) -> AgentHookEvent {
    AgentHookEvent(
        provider: .claude, sessionID: session, subagentID: subagent, hookEventName: name,
        cwd: "/repo/app",
        toolName: tool, time: Date(timeIntervalSince1970: seconds))
}

private func session(
    _ events: [AgentHookEvent]
) throws -> TrackedAgentSession {
    var ledger = AgentSessionLedger()
    for event in events { ledger.apply(event) }
    return try #require(ledger.sessions.first)
}

@MainActor
@Suite("Agent activity store")
struct AgentActivityStoreTests {
    private func makeStore() -> (AgentActivityStore, String) {
        let suite = TestDefaultsSuite.name("dev.rafu.tests.agent-activity")
        let root = FileManager.default.temporaryDirectory
            .appending(path: "rafu-activity-\(UUID().uuidString)/AgentTracking")
        let store = AgentActivityStore(
            paths: AgentTrackingPaths(root: root),
            defaults: UserDefaults(suiteName: suite) ?? .standard)
        return (store, suite)
    }

    @Test("Applied events become sessions; a later drain expires ended ones")
    func applyAndExpire() {
        let (store, suite) = makeStore()
        defer { TestDefaultsSuite.remove(suite) }
        store.apply(
            [hookEvent("UserPromptSubmit", at: 1), hookEvent("PermissionRequest", at: 2)],
            at: Date(timeIntervalSince1970: 3))
        #expect(store.sessions.count == 1)
        #expect(store.sessions.first?.state == .waitingForPermission)
        store.apply([hookEvent("SessionEnd", at: 4)], at: Date(timeIntervalSince1970: 5))
        #expect(store.sessions.first?.state == .ended)
        store.apply([], at: Date(timeIntervalSince1970: 500))
        #expect(store.sessions.isEmpty)
        store.stop()
    }

    @Test("A terminal reads the background conversation that it shows, and nobody else has it")
    func shownConversation() throws {
        @MainActor final class Shown { var ids: [String: String] = [:] }
        let shown = Shown()
        let suite = TestDefaultsSuite.name("dev.rafu.tests.agent-activity")
        defer { TestDefaultsSuite.remove(suite) }
        let root = FileManager.default.temporaryDirectory
            .appending(path: "rafu-activity-\(UUID().uuidString)/AgentTracking")
        let store = AgentActivityStore(
            paths: AgentTrackingPaths(root: root),
            defaults: UserDefaults(suiteName: suite) ?? .standard,
            shownSession: { shown.ids[$0] })
        defer { store.stop() }
        func event(_ name: String, _ session: String, below: Int32, at seconds: TimeInterval)
            -> AgentHookEvent
        {
            AgentHookEvent(
                provider: .claude, sessionID: session, hookEventName: name, cwd: "/repo/app",
                ancestorProcessIDs: [below], time: Date(timeIntervalSince1970: seconds))
        }
        let terminal = AgentTerminalCandidate(
            id: UUID(), processID: 4_200_000, cwd: "/repo/app", provider: .claude)
        store.apply(
            [
                event("SessionStart", "start", below: 4_200_000, at: 1),
                event("UserPromptSubmit", "background", below: 4_300_000, at: 2),
            ], at: Date(timeIntervalSince1970: 3))
        let own = try #require(AgentTerminalMatcher.session(for: terminal, in: store.sessions))
        #expect(own.sessionID == "start")
        #expect(store.sessionShown(inPlaceOf: own) == own)
        #expect(store.externalSessions(terminals: [terminal]).map(\.sessionID) == ["background"])

        // The hooks told nothing about this one.
        shown.ids["start"] = "unknown"
        #expect(store.sessionShown(inPlaceOf: own) == own)

        shown.ids["start"] = "background"
        #expect(store.sessionShown(inPlaceOf: own).sessionID == "background")
        #expect(store.sessionShown(inPlaceOf: own).state == .working)
        #expect(store.externalSessions(terminals: [terminal]).isEmpty)

        // No event comes for the start session, but the terminal still needs it.
        let late = AgentSessionLedger.idleRetention + 10
        store.apply(
            [event("Stop", "background", below: 4_300_000, at: late)],
            at: Date(timeIntervalSince1970: late))
        #expect(Set(store.sessions.map(\.sessionID)) == ["start", "background"])
        store.apply(
            [event("SessionEnd", "background", below: 4_300_000, at: late + 1)],
            at: Date(timeIntervalSince1970: late + 1))
        #expect(store.sessionShown(inPlaceOf: own) == own)
        shown.ids = [:]
        store.apply([], at: Date(timeIntervalSince1970: late + 2))
        #expect(!store.sessions.contains { $0.sessionID == "start" })
    }

    @Test("Only fresh turn-end events reach onTurnEnded, once per fold")
    func turnEndTrigger() {
        let (store, suite) = makeStore()
        defer { TestDefaultsSuite.remove(suite) }
        var calls: [Set<AgentHookProvider>] = []
        store.onTurnEnded = { calls.append($0) }
        let now = Date(timeIntervalSince1970: 1_000)
        // Work events never trigger.
        store.apply(
            [hookEvent("UserPromptSubmit", at: 990), hookEvent("PostToolUse", at: 991)], at: now)
        #expect(calls.isEmpty)
        // A fresh SubagentStop and Stop make one call.
        store.apply(
            [hookEvent("SubagentStop", at: 995), hookEvent("Stop", at: 996)], at: now)
        #expect(calls == [[.claude]])
        store.stop()
    }

    @Test("An old turn-end event, as from a spool replayed at launch, never triggers")
    func oldTurnEndDoesNotTrigger() {
        let (store, suite) = makeStore()
        defer { TestDefaultsSuite.remove(suite) }
        var calls = 0
        store.onTurnEnded = { _ in calls += 1 }
        let now = Date(timeIntervalSince1970: 10_000)
        store.apply(
            [
                hookEvent("UserPromptSubmit", at: 100), hookEvent("Stop", at: 200),
                hookEvent("SessionEnd", at: 300),
            ], at: now)
        #expect(calls == 0)
        store.stop()
    }

    @Test("A duplicate turn-end event the ledger rejects does not trigger twice")
    func duplicateTurnEndDoesNotTrigger() {
        let (store, suite) = makeStore()
        defer { TestDefaultsSuite.remove(suite) }
        var calls = 0
        store.onTurnEnded = { _ in calls += 1 }
        let now = Date(timeIntervalSince1970: 1_000)
        let stop = hookEvent("Stop", at: 995)
        store.apply([stop], at: now)
        store.apply([stop], at: now)
        #expect(calls == 1)
        store.stop()
    }

    @Test(
        "markReplyRead is a cheap no-op without a matching reply; a real read bumps the revision once"
    )
    func markReplyReadRevision() {
        let (store, suite) = makeStore()
        defer { TestDefaultsSuite.remove(suite) }
        let before = store.acknowledgedRevision
        let unknown = UUID()
        #expect(!store.isReplyAcknowledged(replyEventID: unknown))
        store.markReplyRead(replyEventID: unknown)
        #expect(store.acknowledgedRevision == before + 1)
        #expect(store.isReplyAcknowledged(replyEventID: unknown))
        // Reading the same reply again changes nothing.
        store.markReplyRead(replyEventID: unknown)
        #expect(store.acknowledgedRevision == before + 1)
    }

    @Test("The acknowledged-reply set is a bounded FIFO, capped at 256")
    func acknowledgedReplyFIFOCap() {
        let (store, suite) = makeStore()
        defer { TestDefaultsSuite.remove(suite) }
        let ids = (0..<(AgentActivityStore.maximumAcknowledgedReplies + 1)).map { _ in UUID() }
        for id in ids { store.markReplyRead(replyEventID: id) }
        #expect(!store.isReplyAcknowledged(replyEventID: ids[0]))
        for id in ids.dropFirst() { #expect(store.isReplyAcknowledged(replyEventID: id)) }
    }

    @Test("Connected providers persist in the injected defaults")
    func connectedProviders() {
        let (store, suite) = makeStore()
        defer { TestDefaultsSuite.remove(suite) }
        store.setConnected(.codex, true)
        store.setConnected(.claude, true)
        store.setConnected(.claude, false)
        #expect(store.connectedProviders == [.codex])
        let reloaded = AgentActivityStore(
            paths: store.paths, defaults: UserDefaults(suiteName: suite) ?? .standard)
        #expect(reloaded.connectedProviders == [.codex])
    }

    @Test("The work of a conversation stays until no chat reads its terminal")
    func chatWork() {
        let (store, suite) = makeStore()
        defer { TestDefaultsSuite.remove(suite) }
        let id = UUID()
        store.setChatWork(.init(work: .init(subagents: 1)), controllerID: id)
        #expect(store.chatWork[id]?.work.total == 1)
        store.setChatWork(nil, controllerID: id)
        #expect(store.chatWork.isEmpty)
    }

    @Test("Draining the real spool folds files written by the helper format")
    func drainSpool() async throws {
        let (store, suite) = makeStore()
        defer {
            TestDefaultsSuite.remove(suite)
            try? FileManager.default.removeItem(at: store.paths.root.deletingLastPathComponent())
        }
        try AgentHookSpool.write(
            AgentHookEvent(provider: .codex, sessionID: "c", hookEventName: "UserPromptSubmit"),
            to: store.paths.spool)
        await store.drain()
        #expect(store.sessions.map(\.id) == ["codex:c"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.paths.spool.path).isEmpty)
        store.stop()
    }

    @Test("A native directory notification drains an atomically written hook event")
    func watchSpool() async throws {
        let (store, suite) = makeStore()
        defer {
            store.stop()
            TestDefaultsSuite.remove(suite)
            try? FileManager.default.removeItem(at: store.paths.root.deletingLastPathComponent())
        }
        let descriptor = try #require(await AgentActivityIO.openSpool(store.paths.spool))
        let (events, continuation) = AsyncStream<Void>.makeStream(
            bufferingPolicy: .bufferingNewest(1))
        let watcher = AgentActivityIO.makeWatcher(descriptor: descriptor) {
            await store.drain()
            if store.sessions.first?.state == .needsInput { continuation.yield(()) }
        }
        watcher.resume()
        defer {
            watcher.cancel()
            continuation.finish()
        }
        try AgentHookSpool.write(
            AgentHookEvent(
                provider: .claude, sessionID: "native-watch", hookEventName: "PreToolUse",
                toolName: "AskUserQuestion"), to: store.paths.spool)
        let received = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in events { return true }
                return false
            }
            group.addTask {
                // A failure deadline, not a delay used to synchronize the watcher.
                // Generous on purpose: the notification and the drain need the
                // main queue, the cooperative pool and the disk, and a machine
                // under parallel-build load can starve all three for tens of
                // seconds. A passing run never waits for it.
                try? await Task.sleep(for: .seconds(120))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        #expect(received)
        #expect(store.sessions.first?.state == .needsInput)
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.paths.spool.path).isEmpty)
    }
}

@Suite("Agent tracked phase")
struct AgentTrackedPhaseTests {
    private let now = Date(timeIntervalSince1970: 100)

    @Test("A Rafu terminal: hook work and attention win; the bell owns reply ready")
    func terminalPhase() throws {
        let working = try session([hookEvent("UserPromptSubmit", at: 90)])
        #expect(
            AgentTrackedPhase.terminalPhase(session: working, status: .running, now: now)
                == .working)
        let waiting = try session([hookEvent("PermissionRequest", at: 90)])
        #expect(
            AgentTrackedPhase.terminalPhase(session: waiting, status: .running, now: now)
                == .needsYou)
        let replied = try session([hookEvent("Stop", at: 90)])
        #expect(
            AgentTrackedPhase.terminalPhase(session: replied, status: .bell, now: now)
                == .replyReady)
        #expect(
            AgentTrackedPhase.terminalPhase(session: replied, status: .running, now: now)
                == .idle)
        #expect(
            AgentTrackedPhase.terminalPhase(session: replied, status: .exited(code: 0), now: now)
                == nil)
        #expect(AgentTrackedPhase.terminalPhase(session: nil, status: .running, now: now) == nil)
    }

    @Test("Stale work falls back to the output-based phase")
    func staleWork() throws {
        let working = try session([hookEvent("UserPromptSubmit", at: 0)])
        let later = Date(timeIntervalSince1970: TrackedAgentSession.staleInterval + 1)
        #expect(
            AgentTrackedPhase.terminalPhase(session: working, status: .running, now: later)
                == nil)
        #expect(AgentTrackedPhase.externalPhase(session: working, now: later) == .idle)
    }

    @Test("A Claude wait older than five minutes reads idle")
    func aClaudeWaitOlderThanFiveMinutesIsStale() throws {
        let waiting = try session([hookEvent("PermissionRequest", at: 0)])
        let later = Date(timeIntervalSince1970: TrackedAgentSession.attentionStaleInterval + 1)
        #expect(
            AgentTrackedPhase.terminalPhase(session: waiting, status: .running, now: later)
                == .idle)
        #expect(AgentTrackedPhase.externalPhase(session: waiting, now: later) == .idle)
        #expect(
            AgentTrackedPhase.terminalPhase(
                session: waiting, status: .running, now: Date(timeIntervalSince1970: 60))
                == .needsYou)
    }

    @Test("A Codex wait is never stale")
    func aCodexWaitIsNeverStale() {
        let waiting = TrackedAgentSession(
            provider: .codex, sessionID: "c", state: .waitingForPermission,
            startedAt: Date(timeIntervalSince1970: 0))
        let later = Date(timeIntervalSince1970: TrackedAgentSession.attentionStaleInterval * 10)
        #expect(
            AgentTrackedPhase.terminalPhase(session: waiting, status: .running, now: later)
                == .needsYou)
        #expect(AgentTrackedPhase.externalPhase(session: waiting, now: later) == .needsYou)
    }

    @Test("A finished turn is neither ready nor waiting while its work goes on")
    func backgroundPhase() throws {
        let replied = try session([
            hookEvent("SubagentStart", at: 80, subagent: "a1"), hookEvent("Stop", at: 90),
        ])
        for status in [TerminalSessionStatus.running, .bell] {
            #expect(
                AgentTrackedPhase.terminalPhase(
                    session: replied, status: status, backgroundCount: 2, now: now)
                    == .background(2))
        }
        #expect(AgentTrackedPhase.externalPhase(session: replied, now: now) == .background(1))
        let phase = NotchAgentPhase.background(2)
        #expect(phase.label == "2 in background" && phase.isLive && !phase.needsAttention)
        #expect(
            AgentTrackedPhase.stateWord(phase: phase, session: replied) == "In background")
        let row = NotchAgentRow(id: UUID(), title: "a", cli: .codex, phase: phase)
        #expect(
            NotchAgentSummary.summarize([row]).spokenSummary
                == "1 agent, 1 with work in the background")
        #expect(RafuMascotState.resolve(agents: [row]).mood == .working)
    }

    @Test("Outside Rafu: a reply is ready only while fresh")
    func externalReply() throws {
        let replied = try session([hookEvent("Stop", at: 90)])
        #expect(AgentTrackedPhase.externalPhase(session: replied, now: now) == .replyReady)
        let old = Date(timeIntervalSince1970: 90 + TrackedAgentSession.replyFreshInterval + 1)
        #expect(AgentTrackedPhase.externalPhase(session: replied, now: old) == .idle)
    }

    @Test("Node header words")
    func stateWords() throws {
        let waiting = try session([hookEvent("PermissionRequest", at: 90)])
        #expect(AgentTrackedPhase.stateWord(phase: .needsYou, session: waiting) == "Needs approval")
        let asking = try session([hookEvent("PreToolUse", at: 90, tool: "AskUserQuestion")])
        #expect(AgentTrackedPhase.stateWord(phase: .needsYou, session: asking) == "Needs input")
        #expect(AgentTrackedPhase.stateWord(phase: .working, session: asking) == "Working")
        #expect(AgentTrackedPhase.stateWord(phase: nil, session: asking) == nil)
    }

    @Test("Provider and CLI identities map both ways")
    func providerMapping() {
        for provider in AgentHookProvider.allCases {
            #expect(AgentHookProvider(cli: provider.cli) == provider)
        }
        #expect(AgentHookProvider(cli: .geminiCLI) == nil)
        #expect(AgentHookProvider(cli: .antigravity) == .agy)
        #expect(AgentHookProvider.agy.cli == .antigravity)
        #expect(UsageRefreshTrigger.usageProvider(for: .agy) == .antigravity)
    }

    @Test("A notch row prefers the tracked phase over output timing")
    func notchRowPrefersTrackedPhase() {
        let input = NotchTerminalInput(
            id: UUID(), title: "claude", cli: .claudeCode, status: .running,
            isProducingOutput: false, trackedPhase: .needsYou)
        #expect(NotchAgentRow.rows(from: [input]).first?.phase == .needsYou)
        let fallback = NotchTerminalInput(
            id: UUID(), title: "claude", cli: .claudeCode, status: .running,
            isProducingOutput: true)
        #expect(NotchAgentRow.rows(from: [fallback]).first?.phase == .working)
    }
}
