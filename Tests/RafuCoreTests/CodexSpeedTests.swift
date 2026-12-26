import Foundation
import Testing

@testable import RafuCore

@Suite("Codex speed")
struct CodexSpeedTests {
    private static let node = UUID().uuidString
    private static let id = "0199f0a1-0000-7000-8000-00000000000a"

    /// The shape of `models_cache.json` of codex-cli 0.180.0.
    private let catalog = CodexSpeedCatalog(
        data: Data(
            #"""
            {"models":[
              {"slug":"m-fast","additional_speed_tiers":["fast"],"service_tiers":[
                {"id":"priority","name":"Fast","description":"2x speed, increased usage"}]},
              {"slug":"m-ultra","service_tiers":[
                {"id":"priority","name":"Fast","description":"1.5x speed"},
                {"id":"ultrafast","name":"Ultrafast","description":"3x speed"}]},
              {"slug":"m-slow","additional_speed_tiers":[],"service_tiers":[]},
              {"slug":"m-old"}, {"service_tiers":[]}, 7]}
            """#.utf8))

    @Test("The list gives the models that Codex shows, in its order")
    func models() {
        let catalog = CodexSpeedCatalog(
            data: Data(
                #"""
                {"models":[
                  {"slug":"m-2","display_name":"M-2","visibility":"list","priority":2},
                  {"slug":"m-old","display_name":"M-Old","visibility":"hide","priority":3},
                  {"slug":"m-1","visibility":"list","priority":1},
                  {"slug":"m 3; x","visibility":"list","priority":0},
                  {"slug":"m-last","visibility":"list"}, {"slug":"m-none"}]}
                """#.utf8))
        #expect(catalog.models.map(\.id) == ["m-1", "m-2", "m-last"])
        #expect(catalog.models.map(\.name) == ["m-1", "M-2", "m-last"])
        #expect(CodexSpeedCatalog(data: Data("no".utf8)).models.isEmpty)
    }

    @Test("Each model has its own efforts, and a missing one gives the nearest lower one")
    func efforts() {
        let catalog = CodexSpeedCatalog(
            data: Data(
                #"""
                {"models":[
                  {"slug":"m-big","supported_reasoning_levels":[
                    {"effort":"low"},{"effort":"max"},{"effort":"ultra"},{"effort":"persistent"}]},
                  {"slug":"m-small","supported_reasoning_levels":[
                    {"effort":"low"},{"effort":"high"},{"effort":"max"}]}]}
                """#.utf8))
        #expect(catalog.efforts(for: "m-big") == ["low", "max", "ultra"])
        #expect(catalog.efforts(for: "m-none") == ["low", "medium", "high"])
        #expect(catalog.nearestEffort(to: "ultra", for: "m-small") == "max")
        #expect(catalog.nearestEffort(to: "medium", for: "m-small") == "low")
        #expect(catalog.nearestEffort(to: "ultra", for: "m-none") == nil)
        #expect(catalog.refusal(ofEffort: "ultra", for: "m-small") != nil)
        #expect(catalog.refusal(ofEffort: "ultra", for: "m-big") == nil)
        #expect(catalog.refusal(ofEffort: "ultra", for: nil) == nil)
    }

    @Test("The start and the resume name the speed, for Codex only")
    func argv() {
        #expect(
            CanvasAgentLaunch.argv(
                agent: "codex", prompt: "Fix it", model: "m-1", effort: nil, speed: .fast)
                == ["codex", "-m", "m-1", "-c", #"service_tier="fast""#, "Fix it"])
        #expect(
            CanvasAgentLaunch.argv(
                agent: "claude", prompt: nil, model: nil, effort: nil, speed: .fast) == nil)
        let codex = AgentHistorySessionKey(provider: .codex, sessionID: Self.id)
        let arguments = AgentHistoryResumeCommand.arguments(
            for: codex, model: nil, effort: nil, mode: nil, speed: .normal)
        #expect(arguments == ["codex", "resume", Self.id, "-c", #"service_tier="default""#])
        // The launcher still links this conversation.
        #expect(CanvasCodexResume.boundThread(Array(arguments?.dropFirst() ?? [])) == Self.id)
        for provider in [AgentHistoryProvider.claudeCode, .antigravity, .grokBuild] {
            #expect(
                AgentHistoryResumeCommand.arguments(
                    for: .init(provider: provider, sessionID: Self.id), model: nil, effort: nil,
                    mode: nil, speed: .fast) == nil)
        }
    }

    @Test("A speed change resumes, and other agents are refused")
    func plan() throws {
        let plan = try CanvasAgentConfigurePlan.make(
            agent: .codex, request: .init(speed: .fast), strategy: nil, sessionID: Self.id)
        #expect(plan.strategy == .resume && plan.sessionID == Self.id)
        #expect(
            plan.steps == [
                .exitAgent("/quit"),
                .shellCommand(["codex", "resume", Self.id, "-c", #"service_tier="fast""#]),
                .waitForAgent, .speedReadback(.fast),
            ])
        #expect(throws: CanvasAgentConfigureRefusal.unsupportedInPlace(agent: .codex)) {
            try CanvasAgentConfigurePlan.make(
                agent: .codex, request: .init(speed: .fast), strategy: .inPlace, sessionID: Self.id)
        }
        for agent in [CanvasAgentConfigureAgent.claude, .agy] {
            #expect(throws: CanvasAgentConfigureRefusal.speedNeedsCodex) {
                try CanvasAgentConfigurePlan.make(
                    agent: agent, request: .init(speed: .fast), strategy: nil, sessionID: Self.id)
            }
        }
    }

    @Test("The tools take an allowlisted speed, for Codex only")
    func tools() throws {
        let call = try CanvasAgentToolCall.parse(
            tool: "agent_configure", arguments: ["node_id": Self.node, "speed": "Fast"])
        #expect(call.speed == "fast")
        #expect(call.approvalSummary.contains("Speed: Fast (uses more of your Codex usage)"))
        _ = try CanvasAgentToolCall.parse(
            tool: "terminal_create", arguments: ["agent": "codex", "speed": "ultrafast"])
        #expect(throws: CanvasAgentToolError.self) {
            try CanvasAgentToolCall.parse(
                tool: "agent_configure", arguments: ["node_id": Self.node, "speed": "turbo\" x"])
        }
        for arguments in [["agent": "claude", "speed": "fast"], ["speed": "fast"]] {
            #expect(
                throws: CanvasAgentToolError.invalidArgumentReason(
                    key: "speed", reason: "Only Codex has a speed setting in Rafu.")
            ) {
                try CanvasAgentToolCall.parse(tool: "terminal_create", arguments: arguments)
            }
        }
        for name in ["agent_configure", "terminal_create"] {
            let tool = try #require(
                CanvasAgentToolCatalog.definitions.first { $0["name"] as? String == name })
            let schema = tool["inputSchema"] as? [String: Any]
            let speed = (schema?["properties"] as? [String: Any])?["speed"] as? [String: Any]
            #expect(speed?["enum"] as? [String] == ["default", "fast", "ultrafast"])
        }
    }

    @Test("The model list decides what is offered")
    func offers() {
        #expect(catalog.speeds(for: "m-fast") == [.normal, .fast])
        #expect(catalog.speeds(for: "m-ultra") == [.normal, .fast, .ultrafast])
        #expect(catalog.speeds(for: "m-slow") == [.normal])
        #expect(catalog.detail(of: .fast, for: "m-fast") == "2x speed, increased usage")
        #expect(catalog.refusal(of: .fast, for: "m-slow") != nil)
        #expect(catalog.refusal(of: .ultrafast, for: "m-ultra") == nil)
        #expect(
            catalog.refusal(of: .ultrafast, for: "m-fast")?.contains("silently use normal speed")
                == true)
        // Not in the list, no lists for it, no model, or no file.
        for (list, model) in [
            (catalog, "m-new"), (catalog, "m-old"), (catalog, nil), (.empty, "m-fast"),
            (CodexSpeedCatalog(data: Data("no".utf8)), "m-fast"),
        ] as [(CodexSpeedCatalog, String?)] {
            #expect(list.refusal(of: .fast, for: model) == nil)
            #expect(list.refusal(of: .ultrafast, for: model) != nil)
            #expect(list.refusal(of: .normal, for: model) == nil)
        }
    }

    private static func line(_ tier: String?) -> String {
        let tier = tier.map { #","service_tier":"\#($0)""# } ?? ""
        return
            #"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model":"m-1"\#(tier)}}}"#
            + "\n"
    }

    @Test("The newest settings come from the end of the file, also past a long line")
    func newest() async throws {
        let file = FileManager.default.temporaryDirectory.appending(
            path: "rafu-codex-speed-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(await CodexSessionSettings.newest(in: file) == nil)
        // A message that only quotes the event, and a line longer than two chunks.
        let quote = #"{"type":"response_item","payload":{"text":"thread_settings_applied"}}"# + "\n"
        let long = #"{"type":"x","payload":""# + String(repeating: "a", count: 2_500_000) + "\"}\n"
        var text = Self.line("default") + Self.line("priority") + quote + long
        try Data(text.utf8).write(to: file)
        #expect(await CodexSessionSettings.newest(in: file)?.speed == .fast)
        #expect(await CodexSessionSettings.newest(in: file)?.model == "m-1")
        let end = try #require(await CodexSessionSettings.end(of: file))
        #expect(await CodexSessionSettings.newest(in: file, after: end) == nil)
        // The last line can be half written.
        text += Self.line("default") + String(Self.line("priority").dropLast(20))
        try Data(text.utf8).write(to: file)
        #expect(await CodexSessionSettings.newest(in: file, after: end)?.speed == .normal)
        #expect(CodexSpeed(recordedTier: "flex") == nil)
    }
}
