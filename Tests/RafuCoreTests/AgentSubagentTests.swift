import Foundation
import RafuCore
import Testing

// Sub-agent tracking (ADR 0029 amendment): which hook fields are kept and
// how, and the ledger's per-session sub-agent list.

private func payload(_ object: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: object)
}

private func event(
    _ name: String,
    session: String = "s",
    provider: AgentHookProvider = .claude,
    at seconds: TimeInterval,
    tool: String? = nil,
    turn: String? = nil,
    subagent: String? = nil,
    type: String? = nil,
    model: String? = nil,
    description: String? = nil
) -> AgentHookEvent {
    AgentHookEvent(
        provider: provider, sessionID: session, turnID: turn, subagentID: subagent,
        hookEventName: name, cwd: "/repo", toolName: tool,
        time: Date(timeIntervalSince1970: seconds), subagentType: type, subagentModel: model,
        subagentDescription: description)
}

@Suite("Sub-agent hook fields")
struct AgentSubagentEventTests {
    @Test("SubagentStart keeps agent_id and a sanitized agent_type")
    func subagentStart() throws {
        let start = try AgentHookEvent(
            provider: .claude,
            payload: payload([
                "hook_event_name": "SubagentStart", "session_id": "s", "cwd": "/r",
                "agent_id": "a1", "agent_type": "implementor\u{7}<script>",
            ]))
        #expect(start.subagentID == "a1")
        #expect(start.subagentType == "implementorscript")
        #expect(start.subagentModel == nil)
        #expect(start.subagentDescription == nil)
        #expect(!start.isSubagentSpawn)
    }

    @Test("agent_type is ignored without agent_id (a main-thread --agent session)")
    func agentTypeNeedsAgentID() throws {
        let tool = try AgentHookEvent(
            provider: .claude,
            payload: payload([
                "hook_event_name": "PreToolUse", "session_id": "s", "tool_name": "Bash",
                "agent_type": "reviewer",
            ]))
        #expect(tool.subagentType == nil)
    }

    @Test("A spawn keeps type, model, and a short description; never the prompt")
    func spawnKeepsThreeFields() throws {
        let spawn = try AgentHookEvent(
            provider: .claude,
            payload: payload([
                "hook_event_name": "PreToolUse", "session_id": "s", "tool_name": "Agent",
                "tool_use_id": "t1",
                "tool_input": [
                    "subagent_type": "Explore", "model": "haiku",
                    "description": "Find\n the   hook\tpayload", "prompt": "SECRET PROMPT TEXT",
                ],
            ]))
        #expect(spawn.isSubagentSpawn)
        #expect(spawn.subagentType == "Explore")
        #expect(spawn.subagentModel == "haiku")
        #expect(spawn.subagentDescription == "Find the hook payload")
        let encoded = String(decoding: try JSONEncoder().encode(spawn), as: UTF8.self)
        #expect(!encoded.contains("SECRET"))
    }

    @Test("Only Claude Agent/Task PreToolUse counts as a spawn")
    func spawnToolsOnly() throws {
        let input: [String: Any] = ["subagent_type": "Explore", "description": "d"]
        let other = try AgentHookEvent(
            provider: .claude,
            payload: payload([
                "hook_event_name": "PreToolUse", "session_id": "s", "tool_name": "Bash",
                "tool_input": input,
            ]))
        #expect(other.subagentDescription == nil && other.subagentType == nil)
        let post = try AgentHookEvent(
            provider: .claude,
            payload: payload([
                "hook_event_name": "PostToolUse", "session_id": "s", "tool_name": "Task",
                "tool_input": input,
            ]))
        #expect(post.subagentDescription == nil && !post.isSubagentSpawn)
        let codex = try AgentHookEvent(
            provider: .codex,
            payload: payload([
                "hook_event_name": "PreToolUse", "session_id": "s", "tool_name": "Agent",
                "tool_input": input,
            ]))
        #expect(!codex.isSubagentSpawn && codex.subagentDescription == nil)
    }

    @Test("Description: one line, whitespace folded, capped at 80 with an ellipsis")
    func descriptionCap() {
        #expect(AgentHookEvent.subagentDescription("  a \u{0}b\r\nc  ") == "a b c")
        #expect(AgentHookEvent.subagentDescription(" \n\t ") == nil)
        #expect(AgentHookEvent.subagentDescription(42) == nil)
        let long = String(repeating: "word ", count: 40)
        let capped = AgentHookEvent.subagentDescription(long)
        #expect(capped?.count ?? 0 <= AgentHookEvent.maximumSubagentDescriptionLength)
        #expect(capped?.hasSuffix("…") == true)
        let exact = String(repeating: "x", count: 80)
        #expect(AgentHookEvent.subagentDescription(exact) == exact)
    }

    @Test("Label: config-name characters only, at most 64, nil when empty")
    func labelSanitizer() {
        #expect(AgentHookEvent.subagentLabel("general-purpose") == "general-purpose")
        #expect(AgentHookEvent.subagentLabel("plugin:agent_v2.1") == "plugin:agent_v2.1")
        #expect(AgentHookEvent.subagentLabel("ünïcödé✨") == "ncd")
        #expect(AgentHookEvent.subagentLabel("✨✨") == nil)
        #expect(AgentHookEvent.subagentLabel(String(repeating: "a", count: 100))?.count == 64)
    }

    @Test("Schema 1: a spool file from an older helper decodes without the new fields")
    func oldHelperDecodes() throws {
        let current = event("SubagentStart", at: 5, subagent: "a1", type: "Explore")
        var object = try #require(
            try JSONSerialization.jsonObject(with: try JSONEncoder().encode(current))
                as? [String: Any])
        for key in ["subagentType", "subagentModel", "subagentDescription"] {
            object.removeValue(forKey: key)
        }
        let decoded = try JSONDecoder().decode(
            AgentHookEvent.self, from: try JSONSerialization.data(withJSONObject: object))
        #expect(decoded.schemaVersion == 1)
        #expect(decoded.subagentID == "a1")
        #expect(decoded.subagentType == nil)
        var ledger = AgentSessionLedger()
        let accepted = ledger.apply(decoded)
        #expect(accepted)
        #expect(ledger.sessions.first?.subagents.map(\.id) == ["a1"])
    }
}

@Suite("Sub-agent ledger")
struct AgentSubagentLedgerTests {
    private func subagents(_ ledger: AgentSessionLedger) -> [TrackedSubagent] {
        ledger.sessions.first?.subagents ?? []
    }

    @Test("Start adds, stop removes; a spawn's model and description join its start")
    func startStop() {
        var ledger = AgentSessionLedger()
        ledger.apply(event("UserPromptSubmit", at: 1))
        ledger.apply(
            event(
                "PreToolUse", at: 2, tool: "Agent", type: "implementor", model: "opus",
                description: "Build the menu card"))
        ledger.apply(event("SubagentStart", at: 3, subagent: "a1", type: "implementor"))
        ledger.apply(event("SubagentStart", at: 4, subagent: "a2", type: "Explore"))
        #expect(subagents(ledger).map(\.id) == ["a1", "a2"])
        let first = subagents(ledger)[0]
        #expect(first.type == "implementor")
        #expect(first.model == "opus")
        #expect(first.taskDescription == "Build the menu card")
        #expect(subagents(ledger)[1].model == nil)

        ledger.apply(event("SubagentStop", at: 5, subagent: "a1", type: "implementor"))
        #expect(subagents(ledger).map(\.id) == ["a2"])
        // A late event never revives a stopped sub-agent.
        ledger.apply(event("PostToolUse", at: 6, tool: "Read", subagent: "a1"))
        #expect(subagents(ledger).map(\.id) == ["a2"])
    }

    @Test("A spawn without a type is claimed by the next start of any type")
    func untypedSpawn() {
        var ledger = AgentSessionLedger()
        ledger.apply(event("PreToolUse", at: 1, tool: "Task", description: "Look around"))
        ledger.apply(event("SubagentStart", at: 2, subagent: "a1", type: "general-purpose"))
        #expect(subagents(ledger).first?.taskDescription == "Look around")
        #expect(subagents(ledger).first?.type == "general-purpose")
    }

    @Test("Parent Stop keeps sub-agents; SessionEnd clears them")
    func parentStopAndSessionEnd() {
        var ledger = AgentSessionLedger()
        ledger.apply(event("UserPromptSubmit", at: 1))
        ledger.apply(event("SubagentStart", at: 2, subagent: "a1"))
        ledger.apply(event("SubagentStart", at: 3, subagent: "a2"))
        ledger.apply(event("Stop", at: 4))
        #expect(ledger.sessions.first?.state == .finished)
        #expect(subagents(ledger).count == 2)
        ledger.apply(event("SessionEnd", at: 5))
        #expect(subagents(ledger).isEmpty)
    }

    @Test("A tool event from an unknown sub-agent adds it (Rafu started mid-run)")
    func implicitInsert() {
        var ledger = AgentSessionLedger()
        ledger.apply(event("PostToolUse", at: 1, tool: "Read", subagent: "a9", type: "Explore"))
        #expect(subagents(ledger).map(\.id) == ["a9"])
        #expect(subagents(ledger).first?.type == "Explore")
    }

    @Test("Sub-agents silent for 30 minutes expire; active ones stay")
    func expiry() {
        var ledger = AgentSessionLedger()
        ledger.apply(event("SubagentStart", at: 0, subagent: "old"))
        ledger.apply(event("SubagentStart", at: 1_700, subagent: "new"))
        let early = ledger.expire(now: Date(timeIntervalSince1970: 1_790))
        #expect(!early)
        #expect(subagents(ledger).count == 2)
        let late = ledger.expire(now: Date(timeIntervalSince1970: 1_801))
        #expect(late)
        #expect(subagents(ledger).map(\.id) == ["new"])
    }

    @Test("At most 16 sub-agents per session; the least recently active drops")
    func cap() {
        var ledger = AgentSessionLedger()
        for index in 0..<20 {
            ledger.apply(event("SubagentStart", at: TimeInterval(index), subagent: "a\(index)"))
        }
        let ids = subagents(ledger).map(\.id)
        #expect(ids.count == TrackedAgentSession.maximumSubagents)
        #expect(ids.first == "a4")
        #expect(ids.last == "a19")
    }

    @Test("Sub-agent events skip the turn guard but never change the parent")
    func turnGuardExemption() {
        var ledger = AgentSessionLedger()
        ledger.apply(event("UserPromptSubmit", provider: .codex, at: 1, turn: "t2"))
        ledger.apply(event("SubagentStart", provider: .codex, at: 2, turn: "t1", subagent: "c1"))
        let row = ledger.sessions.first
        #expect(row?.subagents.map(\.id) == ["c1"])
        #expect(row?.turnID == "t2")
        // A late parent Stop from the old turn still cannot finish the turn.
        let lateStop = ledger.apply(event("Stop", provider: .codex, at: 3, turn: "t1"))
        #expect(!lateStop)
        #expect(ledger.sessions.first?.state == .working)
    }

    /// The order and the ids of the events as Codex 0.180.0 sent them on
    /// 2026-12-31: parent turn `p`, child turn `c`, one session id.
    private func codexTurnWithSubagent() -> AgentSessionLedger {
        var ledger = AgentSessionLedger()
        func apply(_ name: String, _ at: TimeInterval, turn: String, child: Bool = false) {
            ledger.apply(
                event(name, provider: .codex, at: at, turn: turn, subagent: child ? "c1" : nil))
        }
        apply("UserPromptSubmit", 1, turn: "p")
        apply("PreToolUse", 2, turn: "p")
        apply("SubagentStart", 3, turn: "c", child: true)
        apply("UserPromptSubmit", 4, turn: "c", child: true)
        apply("PreToolUse", 5, turn: "c", child: true)
        apply("PostToolUse", 6, turn: "c", child: true)
        apply("SubagentStop", 7, turn: "c", child: true)
        return ledger
    }

    @Test("The own turn of a Codex sub-agent does not hide the turn of its parent")
    func codexSubagentTurn() {
        var ledger = codexTurnWithSubagent()
        #expect(ledger.sessions.first?.turnID == "p")
        #expect(ledger.sessions.first?.state == .working)
        // Codex makes its context shorter in the turn; the next step works again.
        ledger.apply(event("SessionStart", provider: .codex, at: 8))
        let step = ledger.apply(event("PreToolUse", provider: .codex, at: 9, turn: "p"))
        #expect(step)
        #expect(ledger.sessions.first?.state == .working)
        #expect(ledger.sessions.first?.updatedAt == Date(timeIntervalSince1970: 9))
        let stop = ledger.apply(event("Stop", provider: .codex, at: 10, turn: "p"))
        #expect(stop)
        #expect(ledger.sessions.first?.state == .finished)
        #expect(ledger.sessions.first?.replyEventID != nil)
    }

    @Test("A Codex sub-agent that goes on after its parent does not make the parent work")
    func codexSubagentAfterParent() {
        var ledger = codexTurnWithSubagent()
        ledger.apply(event("SubagentStart", provider: .codex, at: 8, turn: "d", subagent: "c2"))
        ledger.apply(event("Stop", provider: .codex, at: 9, turn: "p"))
        ledger.apply(event("PreToolUse", provider: .codex, at: 10, turn: "d", subagent: "c2"))
        #expect(ledger.sessions.first?.state == .finished)
        #expect(ledger.sessions.first?.subagents.map(\.id) == ["c2"])
    }

    @Test("A question of a Codex sub-agent waits; its next event gives the state back")
    func codexSubagentQuestion() {
        for stops in [false, true] {
            var ledger = codexTurnWithSubagent()
            if stops { ledger.apply(event("Stop", provider: .codex, at: 8, turn: "p")) }
            let before = ledger.sessions.first?.state
            ledger.apply(
                event("PermissionRequest", provider: .codex, at: 9, turn: "d", subagent: "c2"))
            #expect(ledger.sessions.first?.state == .waitingForPermission)
            // Another sub-agent does not answer it.
            ledger.apply(event("PreToolUse", provider: .codex, at: 10, turn: "e", subagent: "c3"))
            #expect(ledger.sessions.first?.state == .waitingForPermission)
            ledger.apply(event("PostToolUse", provider: .codex, at: 11, turn: "d", subagent: "c2"))
            #expect(ledger.sessions.first?.state == before)
        }
    }

    @Test("Events of a sub-agent keep a parent that waits for it current")
    func subagentKeepsParentCurrent() {
        var ledger = codexTurnWithSubagent()
        ledger.apply(event("SubagentStart", provider: .codex, at: 8, turn: "d", subagent: "c2"))
        ledger.apply(event("PreToolUse", provider: .codex, at: 900, turn: "d", subagent: "c2"))
        #expect(ledger.sessions.first?.isStale(at: Date(timeIntervalSince1970: 1_000)) == false)
        #expect(ledger.sessions.first?.isStale(at: Date(timeIntervalSince1970: 1_600)) == true)
    }

    @Test("A sub-agent stop older than the newest event still removes it")
    func outOfOrderStop() {
        var ledger = AgentSessionLedger()
        ledger.apply(event("SubagentStart", at: 1, subagent: "a1"))
        ledger.apply(event("PostToolUse", at: 10, tool: "Read"))
        let stopped = ledger.apply(event("SubagentStop", at: 5, subagent: "a1"))
        #expect(stopped)
        #expect(subagents(ledger).isEmpty)
        #expect(ledger.sessions.first?.updatedAt == Date(timeIntervalSince1970: 10))
    }

    @Test("A background sub-agent stays after the parent's Stop through a long silence")
    func silentSubagentStays() {
        var ledger = AgentSessionLedger()
        ledger.apply(event("SubagentStart", at: 912, subagent: "advisor"))
        ledger.apply(event("PostToolUse", at: 982, tool: "Read", subagent: "advisor"))
        ledger.apply(event("UserPromptSubmit", at: 1_069))
        ledger.apply(event("Stop", at: 1_105))
        // Claude Code sends this after each turn, with an id that never started.
        ledger.apply(event("SubagentStop", at: 1_107, subagent: "other"))
        ledger.expire(now: Date(timeIntervalSince1970: 1_501))
        #expect(ledger.sessions.first?.state == .finished)
        #expect(subagents(ledger).map(\.id) == ["advisor"])
        ledger.expire(now: Date(timeIntervalSince1970: 982 + 29 * 60))
        #expect(subagents(ledger).count == 1)
        ledger.expire(now: Date(timeIntervalSince1970: 982 + 31 * 60))
        #expect(subagents(ledger).isEmpty)
    }

    @Test("A SessionStart in the middle of a turn does not finish it")
    func sessionStartInATurn() {
        var ledger = AgentSessionLedger()
        ledger.apply(event("UserPromptSubmit", at: 1))
        ledger.apply(event("SubagentStart", at: 2, subagent: "a1"))
        ledger.apply(event("SessionStart", at: 3))
        #expect(ledger.sessions.first?.state == .working)
        ledger.apply(event("SubagentStop", at: 4, subagent: "a1"))
        ledger.apply(event("SessionStart", at: 5))
        #expect(ledger.sessions.first?.state == .finished)
    }

    @Test("The larger count wins, and a sub-agent that ended in the file does not count")
    func joinedWork() {
        let hooks = ["a", "b"].map {
            TrackedSubagent(id: $0, startedAt: Date(timeIntervalSince1970: 1))
        }
        func joined(_ file: AgentBackgroundWork?, _ ended: Set<String> = []) -> AgentBackgroundWork
        {
            .joined(file: file, ended: ended, hooks: hooks)
        }
        #expect(joined(nil).subagents == 2)
        #expect(joined(.init(subagents: 3, commands: 1)) == .init(subagents: 3, commands: 1))
        #expect(joined(.init(), ["a"]).total == 1)
        #expect(joined(.init(), ["a", "b"]).isEmpty)
        #expect(
            AgentBackgroundWork(subagents: 1, commands: 2, monitors: 1).words
                == "1 subagent, 2 commands, 1 monitor")
        #expect(AgentBackgroundWork().words == nil)
    }
}
