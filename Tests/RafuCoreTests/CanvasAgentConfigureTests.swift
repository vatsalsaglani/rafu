import Foundation
import Testing

@testable import RafuCore

private let node = "6F9619FF-8B86-D011-B42D-00C04FC964FF"

@Suite("agent_configure: allowlists, plans and readback")
struct CanvasAgentConfigureTests {
    // MARK: Launch argv

    @Test("Launch argv puts model and effort flags before the task, per agent")
    func launchArgv() {
        #expect(
            CanvasAgentLaunch.argv(
                agent: "claude", prompt: "fix it", model: "sonnet", effort: "low")
                == ["claude", "--model", "sonnet", "--effort", "low", "fix it"])
        #expect(
            CanvasAgentLaunch.argv(agent: "claude", prompt: nil, model: "opus", effort: nil)
                == ["claude", "--model", "opus"])
        #expect(
            CanvasAgentLaunch.argv(agent: "claude", prompt: nil, model: nil, effort: "max")
                == ["claude", "--effort", "max"])
        #expect(
            CanvasAgentLaunch.argv(
                agent: "codex", prompt: "run tests", model: "gpt-5", effort: "high")
                == ["codex", "-m", "gpt-5", "-c", "model_reasoning_effort=\"high\"", "run tests"])
        #expect(
            CanvasAgentLaunch.argv(agent: "codex", prompt: nil, model: nil, effort: "low")
                == ["codex", "-c", "model_reasoning_effort=\"low\""])
        #expect(
            CanvasAgentLaunch.argv(agent: "codex", prompt: nil, model: nil, effort: "ultra")
                == ["codex", "-c", "model_reasoning_effort=\"ultra\""])
        // The old form is unchanged.
        #expect(CanvasAgentLaunch.argv(agent: "codex", prompt: nil) == ["codex"])
    }

    @Test("Launch argv refuses a bad model, a foreign effort, auto, and another agent")
    func launchArgvRefuses() {
        #expect(
            CanvasAgentLaunch.argv(agent: "claude", prompt: nil, model: "a b", effort: nil) == nil)
        #expect(
            CanvasAgentLaunch.argv(agent: "claude", prompt: nil, model: nil, effort: "ultra") == nil
        )
        #expect(
            CanvasAgentLaunch.argv(agent: "claude", prompt: nil, model: nil, effort: "auto") == nil)
        #expect(
            CanvasAgentLaunch.argv(agent: "gemini", prompt: nil, model: "x", effort: nil) == nil)
    }

    @Test("terminal_create accepts model and effort only with claude, codex or agy")
    func terminalCreateParsesModelAndEffort() throws {
        let call = try CanvasAgentToolCall.parse(
            tool: "terminal_create",
            arguments: ["agent": "claude", "model": "Sonnet", "effort": "HIGH"])
        #expect(call.model == "sonnet")
        #expect(call.effort == "high")
        #expect(call.startsProcess)
        #expect(throws: CanvasAgentToolError.self) {
            try CanvasAgentToolCall.parse(tool: "terminal_create", arguments: ["model": "sonnet"])
        }
        #expect(throws: CanvasAgentToolError.self) {
            try CanvasAgentToolCall.parse(
                tool: "terminal_create", arguments: ["agent": "claude", "effort": "ultra"])
        }
        #expect(throws: CanvasAgentToolError.self) {
            try CanvasAgentToolCall.parse(
                tool: "terminal_create", arguments: ["agent": "gemini", "model": "flash"])
        }
    }

    // MARK: Allowlists

    @Test(
        "The model allowlist rejects spaces, quotes, shell characters and a leading dash",
        arguments: [
            "", "a b", "sonnet;rm", "\"opus\"", "'opus'", "-opus", ".opus", "opus$(x)", "op|us",
            "Opus", "op\nus", String(repeating: "a", count: 65),
        ])
    func modelAllowlistRejects(_ value: String) {
        #expect(!CanvasAgentConfigurePlan.isValidModel(value))
    }

    @Test(
        "The model allowlist accepts CLI names",
        arguments: ["sonnet", "opus", "gpt-5", "gpt-5.1-codex", "claude-sonnet-4-5", "o3_mini"])
    func modelAllowlistAccepts(_ value: String) {
        #expect(CanvasAgentConfigurePlan.isValidModel(value))
    }

    @Test("agent_configure parses, lowercases and bounds its arguments")
    func parseConfigure() throws {
        let call = try CanvasAgentToolCall.parse(
            tool: "agent_configure",
            arguments: [
                "node_id": node, "model": "Opus", "effort": "Low", "strategy": "IN_PLACE",
                "queue": true,
            ])
        #expect(call.tool == .agentConfigure)
        #expect(call.risk == .sensitive)
        #expect(call.model == "opus")
        #expect(call.effort == "low")
        #expect(call.strategy == "in_place")
        #expect(call.queue == true)
        let modeOnly = try CanvasAgentToolCall.parse(
            tool: "agent_configure", arguments: ["node_id": node, "mode": "plan"])
        #expect(modeOnly.mode == "plan")
        for bad: [String: Any] in [
            ["node_id": node],
            ["model": "opus"],
            ["node_id": node, "model": "opus; rm -rf /"],
            ["node_id": node, "effort": "turbo"],
            ["node_id": node, "mode": "append"],
            ["node_id": node, "mode": "bypass_permissions"],
            ["node_id": node, "model": "opus", "strategy": "fresh"],
            ["node_id": node, "model": "opus", "queue": "yes"],
            ["node_id": node, "model": "opus", "text": "hello"],
        ] {
            #expect(throws: CanvasAgentToolError.self) {
                try CanvasAgentToolCall.parse(tool: "agent_configure", arguments: bad)
            }
        }
    }

    @Test("note_write still checks its own modes")
    func noteModesUnchanged() {
        #expect(throws: CanvasAgentToolError.self) {
            try CanvasAgentToolCall.parse(
                tool: "note_write", arguments: ["node_id": node, "text": "x", "mode": "plan"])
        }
    }

    @Test("The approval names the strategy and never more than the tokens")
    func approvalSummary() throws {
        var call = try CanvasAgentToolCall.parse(
            tool: "agent_configure", arguments: ["node_id": node, "model": "sonnet"])
        call.strategy = "resume"
        #expect(call.approvalSummary.contains("Model: sonnet"))
        #expect(call.approvalSummary.contains { $0.hasPrefix("Restart:") })
        call.strategy = "in_place"
        call.queue = true
        #expect(call.approvalSummary.contains { $0.hasPrefix("In place:") })
        #expect(call.approvalSummary.contains { $0.hasPrefix("Queue:") })
    }

    // MARK: Plans

    @Test("Claude in place types /model then /effort, then reads back both")
    func claudeInPlace() throws {
        let plan = try CanvasAgentConfigurePlan.make(
            agent: .claude, request: .init(model: "sonnet", effort: "low"), strategy: nil,
            sessionID: nil)
        #expect(plan.strategy == .inPlace)
        #expect(!plan.restartsAgent)
        #expect(
            plan.steps == [
                .agentLine("/model sonnet"), .agentLine("/effort low"),
                .readback(
                    .init(tokens: ["sonnet", "low"], ignoredLineMarkers: ["/model", "/effort"])),
            ])
    }

    @Test("A Claude mode change is unsupported in place and resumes with flags")
    func claudeModeNeedsResume() throws {
        #expect(throws: CanvasAgentConfigureRefusal.unsupportedInPlace(agent: .claude)) {
            try CanvasAgentConfigurePlan.make(
                agent: .claude, request: .init(mode: "plan"), strategy: nil, sessionID: "abc")
        }
        let plan = try CanvasAgentConfigurePlan.make(
            agent: .claude, request: .init(model: "opus", effort: "high", mode: "accept_edits"),
            strategy: .resume, sessionID: "abc-123")
        #expect(plan.restartsAgent)
        #expect(
            plan.steps == [
                .exitAgent("/exit"),
                .shellCommand([
                    "claude", "--resume", "abc-123", "--model", "opus", "--effort", "high",
                    "--permission-mode", "acceptEdits",
                ]),
            ])
    }

    @Test("Codex resumes by default with -c config and reads back /status")
    func codexResume() throws {
        #expect(throws: CanvasAgentConfigureRefusal.unsupportedInPlace(agent: .codex)) {
            try CanvasAgentConfigurePlan.make(
                agent: .codex, request: .init(model: "gpt-5"), strategy: .inPlace, sessionID: "t1")
        }
        let plan = try CanvasAgentConfigurePlan.make(
            agent: .codex, request: .init(model: "gpt-5", effort: "low"), strategy: nil,
            sessionID: "0199-thread")
        #expect(plan.strategy == .resume)
        #expect(plan.steps.first == .exitAgent("/quit"))
        #expect(
            plan.steps[1]
                == .shellCommand([
                    "codex", "resume", "0199-thread", "-c", "model=\"gpt-5\"", "-c",
                    "model_reasoning_effort=\"low\"",
                ]))
        #expect(plan.steps[2] == .waitForAgent)
        #expect(plan.steps[3] == .agentLine("/status"))
        guard case .readback(let matcher) = plan.steps[4] else {
            Issue.record("expected a readback step")
            return
        }
        #expect(matcher.tokens == ["gpt-5", "low"])
    }

    @Test("A resume without a safe conversation id is refused")
    func resumeNeedsSession() {
        for id in [nil, "", "-rm", "a b", "x;y"] as [String?] {
            #expect(throws: CanvasAgentConfigureRefusal.noSession(agent: .codex)) {
                try CanvasAgentConfigurePlan.make(
                    agent: .codex, request: .init(model: "gpt-5"), strategy: nil, sessionID: id)
            }
        }
    }

    @Test("Per-agent allowlists refuse foreign efforts and modes")
    func perAgentAllowlists() {
        #expect(throws: CanvasAgentConfigureRefusal.invalidEffort(agent: .codex)) {
            try CanvasAgentConfigurePlan.make(
                agent: .codex, request: .init(effort: "auto"), strategy: nil, sessionID: "t")
        }
        #expect(throws: CanvasAgentConfigureRefusal.invalidMode(agent: .claude)) {
            try CanvasAgentConfigurePlan.make(
                agent: .claude, request: .init(mode: "read_only"), strategy: .resume,
                sessionID: "t")
        }
        #expect(throws: CanvasAgentConfigureRefusal.nothingToChange) {
            try CanvasAgentConfigurePlan.make(
                agent: .claude, request: .init(), strategy: nil, sessionID: nil)
        }
    }

    @Test("Every typed line is a fixed template plus one allowlisted token")
    func templatesHoldNoFreeText() throws {
        let allowed = ["/model ", "/effort ", "/status", "/exit", "/quit"]
        for agent in CanvasAgentConfigureAgent.allCases {
            for strategy in CanvasAgentConfigureStrategy.allCases {
                let request = CanvasAgentConfigureRequest(
                    model: "gpt-5", effort: agent.efforts.first,
                    mode: strategy == .resume ? agent.modes.first : nil)
                guard
                    let plan = try? CanvasAgentConfigurePlan.make(
                        agent: agent, request: request, strategy: strategy, sessionID: "s-1")
                else { continue }
                for step in plan.steps {
                    switch step {
                    case .agentLine(let line), .exitAgent(let line):
                        #expect(allowed.contains { line.hasPrefix($0) })
                        #expect(!CanvasAgentText.hasControl(line))
                        let token = line.split(separator: " ").dropFirst().joined()
                        #expect(token.isEmpty || token == "gpt-5" || agent.efforts.contains(token))
                    case .shellCommand(let argv):
                        #expect(CanvasAgentShell.refusal(for: argv) == nil)
                        #expect(argv.allSatisfy { !$0.contains(" ") && !$0.contains(";") })
                    case .resumeFromExitHint(let flags):
                        #expect(CanvasAgentShell.refusal(for: ["agy"] + flags) == nil)
                    case .waitForAgent, .readback, .speedReadback: break
                    }
                }
            }
        }
    }

    @Test("History resume and agent_configure build the same argv")
    func historyResumeFlags() {
        let claude = AgentHistorySessionKey(provider: .claudeCode, sessionID: "abc")
        #expect(
            AgentHistoryResumeCommand.arguments(for: claude, model: nil, effort: nil, mode: nil)
                == ["claude", "--resume", "abc"])
        #expect(
            AgentHistoryResumeCommand.arguments(
                for: claude, model: "sonnet", effort: "auto", mode: "plan")
                == ["claude", "--resume", "abc", "--model", "sonnet", "--permission-mode", "plan"])
        let codex = AgentHistorySessionKey(provider: .codex, sessionID: "t")
        #expect(
            AgentHistoryResumeCommand.arguments(
                for: codex, model: nil, effort: nil, mode: "read_only")
                == ["codex", "resume", "t", "-c", "sandbox_mode=\"read-only\""])
        #expect(
            AgentHistoryResumeCommand.arguments(for: codex, model: "a b", effort: nil, mode: nil)
                == nil)
    }

    // MARK: Readiness

    @Test("Readiness: only a finished or quiet agent takes a change")
    func readiness() {
        typealias Readiness = CanvasAgentConfigureReadiness
        #expect(Readiness.check(hookState: .finished, secondsSinceOutput: 0) == .idle)
        #expect(Readiness.check(hookState: .working, secondsSinceOutput: 60) == .busy)
        #expect(Readiness.check(hookState: .needsInput, secondsSinceOutput: 60) == .waitingForUser)
        #expect(
            Readiness.check(hookState: .waitingForPermission, secondsSinceOutput: nil)
                == .waitingForUser)
        #expect(Readiness.check(hookState: .ended, secondsSinceOutput: nil) == .notRunning)
        #expect(Readiness.check(hookState: nil, secondsSinceOutput: 1) == .busyWithoutHooks)
        #expect(Readiness.check(hookState: nil, secondsSinceOutput: 5) == .idle)
        #expect(Readiness.check(hookState: nil, secondsSinceOutput: nil) == .idle)
        #expect(Readiness.busy.canQueue)
        #expect(!Readiness.busyWithoutHooks.canQueue)
        #expect(Readiness.busy.code == "agent_busy")
        #expect(Readiness.busyWithoutHooks.message.contains("hooks"))
    }

    // MARK: Readback

    @Test("Readback ignores the typed command's echo and old lines")
    func readbackMatcher() {
        let matcher = CanvasAgentReadbackMatcher(
            tokens: ["sonnet", "low"], ignoredLineMarkers: ["/model", "/effort"])
        let before = ["> earlier prompt", "⎿ Set model to Opus"]
        let echoOnly = before + ["> /model sonnet", "> /effort low"]
        #expect(!matcher.matches(before: before, after: echoOnly))
        let answered =
            echoOnly + [
                "⎿ Set model to Sonnet 4.5 (claude-sonnet-4-5)", "⎿ Set effort level to low",
            ]
        #expect(matcher.matches(before: before, after: answered))
        // "below" is not the word "low".
        let partial = echoOnly + ["⎿ Set model to sonnet", "⎿ see below"]
        #expect(!matcher.matches(before: before, after: partial))
        // A line already on screen before the change never confirms it.
        let stale = ["⎿ Set model to sonnet", "⎿ effort low"]
        #expect(!matcher.matches(before: stale, after: stale))
    }

    @Test("Readback text is scrubbed and holds at most 200 characters")
    func readbackText() {
        let matcher = CanvasAgentReadbackMatcher(tokens: ["x"], ignoredLineMarkers: ["/model"])
        let secret = "sk-" + String(repeating: "A", count: 30)
        let text = matcher.readback(
            before: [], after: ["> /model x", "key \(secret)", String(repeating: "y", count: 400)])
        #expect(!text.contains(secret))
        #expect(!text.contains("/model"))
        #expect(text.count <= CanvasAgentReadbackMatcher.maximumReadbackCharacters)
    }

    @Test("The MCP definition lists agent_configure with enums from the allowlists")
    func definition() throws {
        let definition = try #require(
            CanvasAgentToolCatalog.definitions.first { $0["name"] as? String == "agent_configure" })
        let schema = try #require(definition["inputSchema"] as? [String: Any])
        let properties = try #require(schema["properties"] as? [String: Any])
        #expect(
            Set(properties.keys) == [
                "node_id", "model", "effort", "mode", "speed", "strategy", "queue",
            ])
        #expect(schema["required"] as? [String] == ["node_id"])
    }

    // MARK: Antigravity (agy)

    @Test("Antigravity names, allowlists and history mapping")
    func antigravityAllowlists() {
        #expect(CanvasAgentConfigureAgent(agent: "agy") == .agy)
        #expect(CanvasAgentConfigureAgent(agent: "antigravity") == .agy)
        #expect(CanvasAgentConfigureAgent(agent: "gemini") == nil)
        let agy = CanvasAgentConfigureAgent.agy
        #expect(agy.displayName == "Antigravity")
        #expect(agy.efforts == ["low", "medium", "high", "xhigh", "max"])
        #expect(agy.modes.isEmpty)
        #expect(agy.exitLine == "/exit")
        #expect(agy.historyProvider == .antigravity)
        #expect(CanvasAgentConfigureAgent(historyProvider: .antigravity) == .agy)
        #expect(
            agy.flags(model: "m", effort: "high", resume: true) == [
                "--model", "m", "--effort", "high",
            ])
        #expect(agy.flags(model: "m", effort: nil, resume: false) == ["--model", "m"])
        #expect(agy.modeFlags("plan").isEmpty)
    }

    @Test("Antigravity effort runs in place with one line and a readback")
    func antigravityEffortInPlace() throws {
        let plan = try CanvasAgentConfigurePlan.make(
            agent: .agy, request: .init(effort: "high"), strategy: nil, sessionID: nil)
        #expect(plan.strategy == .inPlace)
        #expect(!plan.restartsAgent)
        #expect(plan.steps.count == 2)
        #expect(plan.steps.first == .agentLine("/effort high"))
        guard case .readback(let matcher) = plan.steps.last else {
            Issue.record("The last step is not a readback")
            return
        }
        #expect(matcher.tokens == ["high"])
        #expect(matcher.ignoredLineMarkers.contains("/effort"))
        // The CHECKED answer of agy 1.5.20.
        #expect(matcher.matches(before: [], after: ["> /effort high", "Effort set to high"]))
        #expect(!matcher.matches(before: [], after: ["> /effort high"]))
    }

    @Test("Antigravity model resumes with the session id, then waits for the agent")
    func antigravityModelResumeWithSession() throws {
        let plan = try CanvasAgentConfigurePlan.make(
            agent: .agy, request: .init(model: "gemini-4-neon-high", effort: "low"),
            strategy: nil, sessionID: "8f2e0c1a-1111-4222-8333-444455556666")
        #expect(plan.strategy == .resume)
        #expect(plan.restartsAgent)
        #expect(
            plan.steps == [
                .exitAgent("/exit"),
                .shellCommand([
                    "agy", "--conversation=8f2e0c1a-1111-4222-8333-444455556666", "--model",
                    "gemini-4-neon-high", "--effort", "low",
                ]),
                .waitForAgent,
            ])
    }

    @Test("Antigravity model with no session id reads the exit hint")
    func antigravityModelResumeFromHint() throws {
        let plan = try CanvasAgentConfigurePlan.make(
            agent: .agy, request: .init(model: "gemini-4-neon-high"), strategy: .resume,
            sessionID: nil)
        #expect(
            plan.steps == [
                .exitAgent("/exit"),
                .resumeFromExitHint(flags: ["--model", "gemini-4-neon-high"]),
                .waitForAgent,
            ])
        // An unsafe id is still refused, not read from the screen.
        #expect(throws: CanvasAgentConfigureRefusal.noSession(agent: .agy)) {
            try CanvasAgentConfigurePlan.make(
                agent: .agy, request: .init(model: "m"), strategy: nil, sessionID: "bad id")
        }
    }

    @Test("Antigravity refuses a model in place and every mode")
    func antigravityRefusals() {
        #expect(throws: CanvasAgentConfigureRefusal.unsupportedInPlace(agent: .agy)) {
            try CanvasAgentConfigurePlan.make(
                agent: .agy, request: .init(model: "m"), strategy: .inPlace, sessionID: "s")
        }
        #expect(
            CanvasAgentConfigureRefusal.unsupportedInPlace(agent: .agy).message.contains(
                "/model opens a picker"))
        #expect(throws: CanvasAgentConfigureRefusal.invalidMode(agent: .agy)) {
            try CanvasAgentConfigurePlan.make(
                agent: .agy, request: .init(mode: "plan"), strategy: .resume, sessionID: "s")
        }
        #expect(
            CanvasAgentConfigureRefusal.invalidMode(agent: .agy).message
                == "Rafu does not change the Antigravity mode. Change it in the terminal with Shift+Tab."
        )
        #expect(throws: CanvasAgentConfigureRefusal.invalidEffort(agent: .agy)) {
            try CanvasAgentConfigurePlan.make(
                agent: .agy, request: .init(effort: "auto"), strategy: nil, sessionID: nil)
        }
    }

    @Test("No Antigravity plan holds a mode, skip-permissions or remote-control flag")
    func antigravityPlansHoldNoDangerousFlag() {
        let forbidden = ["--dangerously-skip-permissions", "--mode", "--remote-control"]
        for strategy in [nil] + CanvasAgentConfigureStrategy.allCases.map(Optional.some) {
            for session in [nil, "s-1"] {
                for request in [
                    CanvasAgentConfigureRequest(model: "m"),
                    CanvasAgentConfigureRequest(effort: "max"),
                    CanvasAgentConfigureRequest(model: "m", effort: "high"),
                ] {
                    guard
                        let plan = try? CanvasAgentConfigurePlan.make(
                            agent: .agy, request: request, strategy: strategy, sessionID: session)
                    else { continue }
                    for step in plan.steps {
                        let words: [String]
                        switch step {
                        case .agentLine(let line), .exitAgent(let line): words = [line]
                        case .shellCommand(let argv): words = argv
                        case .resumeFromExitHint(let flags): words = flags
                        case .waitForAgent, .readback, .speedReadback: words = []
                        }
                        for word in words {
                            #expect(!forbidden.contains { word == $0 || word.hasPrefix($0 + "=") })
                        }
                    }
                }
            }
        }
    }

    // MARK: Exit hint

    @Test("The exit hint gives the one fresh, safe conversation id")
    func exitHint() {
        let id = "8f2e0c1a-1111-4222-8333-444455556666"
        #expect(
            CanvasAgentExitHint.conversationID(freshLines: [
                "Goodbye.", "Resume this conversation with: agy --conversation=\(id)", "$",
            ]) == id)
        #expect(CanvasAgentExitHint.conversationID(freshLines: ["agy --conversation=\(id)."]) == id)
        // The same id twice is one id.
        #expect(
            CanvasAgentExitHint.conversationID(freshLines: [
                "agy --conversation=\(id)", "agy --conversation=\(id)",
            ]) == id)
        #expect(
            CanvasAgentExitHint.conversationID(freshLines: [
                "agy --conversation=aaa", "agy --conversation=bbb",
            ]) == nil)
        #expect(CanvasAgentExitHint.conversationID(freshLines: ["agy --conversation=-rm"]) == nil)
        #expect(CanvasAgentExitHint.conversationID(freshLines: ["agy --conversation="]) == nil)
        #expect(CanvasAgentExitHint.conversationID(freshLines: ["Goodbye.", "$"]) == nil)
        #expect(CanvasAgentExitHint.conversationID(freshLines: []) == nil)
    }

    @Test("An old exit hint that is not fresh is never used")
    func exitHintOnlyFromFreshLines() {
        let old = "agy --conversation=old-id"
        let fresh = CanvasAgentReadbackMatcher(tokens: [], ignoredLineMarkers: [])
            .freshLines(before: [old, "$"], after: [old, "$", "> /exit", "$"])
        #expect(CanvasAgentExitHint.conversationID(freshLines: fresh) == nil)
    }
}
