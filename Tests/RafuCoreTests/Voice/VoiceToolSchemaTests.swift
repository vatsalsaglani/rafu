import Foundation
import Testing

@testable import RafuCore

@Suite("Voice tool schema")
struct VoiceToolSchemaTests {
    @Test("Every CanvasAgentTool has exactly one function tool with a closed schema")
    func ensembleToolsMirrorTheCatalog() {
        let tools = VoiceToolSchema.ensembleTools(from: CanvasAgentToolCatalog.definitions)
        #expect(
            tools.map(\.name)
                == CanvasAgentTool.allCases.map(\.rawValue).filter {
                    !VoiceToolSchema.hiddenEnsembleTools.contains($0)
                })
        #expect(!tools.contains { $0.name == "view_render" || $0.name == "view_update" })
        for tool in tools {
            #expect(tool.type == "function")
            #expect(tool.parameters["type"] == "object", Comment(rawValue: tool.name))
            #expect(tool.parameters["additionalProperties"] == false, Comment(rawValue: tool.name))
        }
        let describe = tools.first { $0.name == "ensemble_describe" }
        #expect(describe?.parameters["properties"]?["ensemble"]?["type"] == "string")
    }

    @Test("The orchestrator set is the VPLAN list of seven")
    func orchestratorSet() {
        #expect(
            VoiceToolSchema.orchestratorTools.map(\.name) == [
                "list_ensembles", "ensemble_open", "ensemble_create", "handoff_to_agent",
                "take_back", "cross_board_summary", "voice_status",
            ])
        #expect(VoiceToolSchema.orchestratorNames == VoiceToolSchema.orchestratorTools.map(\.name))
    }

    @Test("Rafu scope holds every tool once; Ensemble scope drops the orchestrator")
    func scopes() {
        let rafu = VoiceToolSchema.tools(for: .rafu).map(\.name)
        #expect(Set(rafu).count == rafu.count)
        #expect(
            rafu.count
                == CanvasAgentTool.allCases.count - VoiceToolSchema.hiddenEnsembleTools.count
                + 7 + VoiceToolSchema.viewNames.count
                + VoiceToolSchema.workOrderNames.count + VoiceToolSchema.metaNames.count
                + VoiceAppToolAreas.tools(in: VoiceAppToolAreas.all).count)
        let ensemble = VoiceToolSchema.tools(for: .ensemble(boardID: "x")).map(\.name)
        #expect(!ensemble.contains("list_ensembles"))
        #expect(ensemble.contains("voice_undo"))
        for tool in VoiceToolSchema.tools(for: .rafu) {
            #expect(tool.parameters["additionalProperties"] == false, Comment(rawValue: tool.name))
        }
    }

    @Test("Phase 2 tools are declared and marked")
    func phaseTwo() {
        let names = Set(VoiceToolSchema.tools(for: .rafu).map(\.name))
        #expect(VoiceToolSchema.phaseTwoNames.isSubset(of: names))
        #expect(!VoiceToolSchema.phaseTwoNames.contains("voice_undo"))
        #expect(VoiceToolSchema.confirmNames.isSubset(of: names))
        #expect(VoiceToolSchema.confirmNames.isDisjoint(with: VoiceToolSchema.phaseTwoNames))
        #expect(VoiceToolSchema.extraRisk(of: "work_order_create") == .sensitive)
        #expect(VoiceToolSchema.extraRisk(of: "list_ensembles") == .read)
        #expect(VoiceToolSchema.extraRisk(of: "view_tidy") == .edit)
        #expect(VoiceToolSchema.extraRisk(of: "show_view") == .edit)
    }

    @Test("show_view replaces the two MCP view tools with a flat spec")
    func showView() {
        let names = VoiceToolSchema.tools(for: .rafu).map(\.name)
        #expect(names.contains(VoiceToolSchema.showViewName))
        #expect(VoiceToolSchema.hiddenEnsembleTools.isDisjoint(with: names))
        let tool = VoiceToolSchema.showViewTool
        #expect(tool.parameters["additionalProperties"] == false)
        #expect(tool.parameters["properties"]?["elements"]?["type"] == "object")
        #expect(tool.parameters["properties"]?["root"]?["type"] == "string")
        #expect(tool.parameters["required"] == ["title", "root", "elements"])
    }

    @Test("show_view appears once in both scopes; the MCP view tools never")
    func showViewInBothScopes() {
        for scope in [VoiceToolScope.rafu, .ensemble(boardID: "x")] {
            let names = VoiceToolSchema.tools(for: scope).map(\.name)
            #expect(names.filter { $0 == "show_view" }.count == 1)
            #expect(!names.contains("view_render"))
            #expect(!names.contains("view_update"))
        }
        let tool = VoiceToolSchema.showViewTool
        #expect(tool.description.contains(CanvasAgentViewVocabulary.text))
        #expect(tool.description.contains("reset true"))
        #expect(tool.parameters["properties"]?["node"]?["type"] == "string")
        #expect(tool.parameters["properties"]?["reset"]?["type"] == "boolean")
        #expect(
            tool.parameters["properties"]?["elements"]?["additionalProperties"]?["required"]
                == ["type"])
    }

    @Test("compose_view appears once in both scopes, is an edit, and needs only prompt")
    func composeView() {
        for scope in [VoiceToolScope.rafu, .ensemble(boardID: "x")] {
            let names = VoiceToolSchema.tools(for: scope).map(\.name)
            #expect(names.filter { $0 == VoiceToolSchema.composeViewName }.count == 1)
        }
        #expect(VoiceToolSchema.viewNames.contains("compose_view"))
        #expect(VoiceToolSchema.extraRisk(of: "compose_view") == .edit)
        let tool = VoiceToolSchema.composeViewTool
        #expect(tool.name == "compose_view")
        #expect(tool.parameters["additionalProperties"] == false)
        #expect(tool.parameters["required"] == ["prompt"])
        for key in ["prompt", "context", "title", "near"] {
            #expect(
                tool.parameters["properties"]?[key]?["type"] == "string", Comment(rawValue: key))
        }
        #expect(!tool.description.contains("Canvas"))
        #expect(!tool.description.contains("Conductor"))
    }

    @Test("Literal schemas convert without turning booleans into numbers")
    func jsonConversion() {
        let value = VoiceJSON(any: ["a": true, "b": 1, "c": 1.5, "d": ["x"]] as [String: Any])
        #expect(value == ["a": true, "b": 1, "c": 1.5, "d": ["x"]])
        #expect(VoiceJSON.object(["b": 1, "a": "x"]).jsonString() == #"{"a":"x","b":1}"#)
    }

    @Test("The three live models, newest first, and the default")
    func liveModels() throws {
        #expect(
            VoiceLiveModel.known.map(\.rawValue) == [
                "gpt-live-1.2", "gpt-live-1.1", "gpt-live-1",
            ])
        #expect(
            VoiceLiveModel.known.map(\.title) == [
                "GPT-Live 1.2", "GPT-Live 1.1", "GPT-Live 1",
            ])
        #expect(VoiceLiveModel.default == .live12)
        for model in VoiceLiveModel.known {
            let start = VoiceSessionPlan.start(
                persona: .rafu, model: model, backend: .terra, tools: [])
            let session = try #require(
                try JSONSerialization.jsonObject(with: JSONEncoder().encode(start))
                    as? [String: Any])
            #expect(session["model"] as? String == model.rawValue)
            // The server refuses unknown fields.
            #expect(Set(session.keys) == ["audio", "delegation", "instructions", "model"])
            let delegation = session["delegation"] as? [String: Any]
            let responses = try #require(delegation?["responses"] as? [String: Any])
            #expect(
                Set(responses.keys) == [
                    "instructions", "model", "parallel_tool_calls", "tool_choice", "tools",
                ])
        }
    }

    @Test("35 voices, with the ten that came with GPT-Live 1.2")
    func voices() {
        #expect(VoiceVoice.allCases.count == 35)
        #expect(
            VoiceVoice.allCases.suffix(10).map(\.title) == [
                "Tanyang", "Bailin", "Senda", "Lino", "Yaz", "Orkun", "Sandeul", "Aabha", "Yomna",
                "Nader",
            ])
    }

    @Test("The Rafu persona builds a start and an update with the chosen backend")
    func persona() {
        let tools = VoiceToolSchema.tools(for: .rafu)
        let start = VoiceSessionPlan.start(
            persona: VoicePersona.rafu.with(voice: .cedar), model: .live1, backend: .luna,
            tools: tools)
        #expect(start.model == "gpt-live-1")
        #expect(start.voice == .cedar)
        #expect(start.delegation.model == "gpt-6-luna")
        #expect(start.delegation.tools.count == tools.count)
        // The check-in and the agent updates are commentary. A real session said
        // it each time with this sentence, and not always with a shorter one.
        #expect(
            start.instructions.hasSuffix(
                "Commentary that arrives with no request from the user is a spoken notice from Rafu: say it aloud at once, word for word, also when the user is silent."
            ))
        let update = VoiceSessionPlan.update(
            persona: .rafu, backend: .terra, tools: tools, context: "Style: brief.")
        #expect(update.instructions.hasSuffix("Style: brief."))
        #expect(VoiceBackendModel.default == .terra)
        #expect(VoiceVoice.default == .marin)
        let rules = VoicePersona.rafu.backendInstructions()
        #expect(rules.contains("You have no node on the board. Never pass link."))
        #expect(rules.contains("Never use yourself as from or to in edge_create."))
        #expect(rules.contains("A dialog inside Claude or Codex is not a Rafu Confirm card."))
        #expect(rules.contains("Answer a terminal dialog with terminal_send."))
        #expect(rules.contains("A node's agent is the launched agent, not proof that it runs."))
        #expect(rules.contains("do not tell the user to close views"))
    }

    @Test("Voice terminal_create has no link, x or y; node_update keeps x and y")
    func voiceDropsLinkAndPosition() {
        let tools = VoiceToolSchema.ensembleTools(from: CanvasAgentToolCatalog.definitions)
        func properties(_ name: String) -> VoiceJSON? {
            tools.first { $0.name == name }?.parameters["properties"]
        }
        for name in ["terminal_create", "note_create", "node_create", "diagram_build"] {
            let props = properties(name)
            #expect(props != nil, Comment(rawValue: name))
            #expect(props?["link"] == nil, Comment(rawValue: name))
            #expect(props?["x"] == nil, Comment(rawValue: name))
            #expect(props?["y"] == nil, Comment(rawValue: name))
            #expect(props?["near"] != nil, Comment(rawValue: name))
        }
        #expect(properties("node_update")?["x"] != nil)
        #expect(properties("node_update")?["y"] != nil)
        // The MCP catalog itself keeps link, x and y for agents.
        let mcp = CanvasAgentToolCatalog.definitions.first {
            $0["name"] as? String == "terminal_create"
        }
        let mcpProperties = (mcp?["inputSchema"] as? [String: Any])?["properties"] as? [String: Any]
        #expect(mcpProperties?["link"] != nil)
        #expect(mcpProperties?["x"] != nil)
    }

    @Test("Voice descriptions never say \"your node\" and name the voice rules")
    func voiceDescriptions() {
        let tools = VoiceToolSchema.ensembleTools(from: CanvasAgentToolCatalog.definitions)
        for tool in tools {
            #expect(
                !tool.description.lowercased().contains("your node"), Comment(rawValue: tool.name))
            #expect(
                !tool.parameters.jsonString().lowercased().contains("your node"),
                Comment(rawValue: tool.name))
        }
        let create = tools.first { $0.name == "terminal_create" }?.description ?? ""
        #expect(create.contains("There is no link option by voice"))
        #expect(create.contains("beside the selected or focused node"))
        let send = tools.first { $0.name == "terminal_send" }?.description ?? ""
        #expect(
            send.contains("into any terminal for the user") && send.contains("chat_draft_write"))
        #expect(!send.contains("you created"))
        let edge = tools.first { $0.name == "edge_create" }?.description ?? ""
        #expect(edge.contains("never use yourself as from or to"))
        for name in VoiceToolSchema.voiceDescriptions.keys {
            #expect(tools.contains { $0.name == name }, Comment(rawValue: name))
        }
    }

    // MARK: Tool areas (the seam for app tools that are not board tools)

    /// One synthetic area with one tool, to prove the seam without a real tool.
    private static func syntheticArea(
        id: String = "synthetic", tool name: String = "synthetic_tool",
        risk: CanvasAgentRisk = .edit, rules: String? = nil
    ) -> VoiceToolArea {
        VoiceToolArea(
            id: id, tools: [VoiceToolSchema.tool(name, "A synthetic tool.")],
            risks: [name: risk], personaRules: rules)
    }

    @Test("The voice tool list is the same names in the same order as before areas existed")
    func toolListIsUnchanged() {
        let definitions = CanvasAgentToolCatalog.definitions
        let board = VoiceToolSchema.ensembleTools(from: definitions).map(\.name)
        let rest =
            (VoiceToolSchema.viewTools + VoiceToolSchema.workOrderTools
            + VoiceToolSchema.metaTools).map(\.name)
        // With no areas the list is the pinned list from before areas existed.
        #expect(
            VoiceToolSchema.tools(for: .rafu, areas: []).map(\.name)
                == VoiceToolSchema.orchestratorTools.map(\.name) + board + rest)
        // The real areas add their tools after the orchestrator tools and change nothing else.
        #expect(
            VoiceToolSchema.tools(for: .rafu).map(\.name)
                == VoiceToolSchema.orchestratorTools.map(\.name)
                + VoiceAppToolAreas.tools(in: VoiceAppToolAreas.all).map(\.name) + board + rest)
        #expect(VoiceToolSchema.tools(for: .ensemble(boardID: "x")).map(\.name) == board + rest)
    }

    @Test(
        "An area tool is in the Rafu list once, after the orchestrator tools, and never in Ensemble scope"
    )
    func areaToolPlacement() {
        let area = Self.syntheticArea()
        let rafu = VoiceToolSchema.tools(for: .rafu, areas: [area]).map(\.name)
        #expect(rafu.filter { $0 == "synthetic_tool" }.count == 1)
        #expect(rafu.firstIndex(of: "synthetic_tool") == VoiceToolSchema.orchestratorTools.count)
        #expect(
            !VoiceToolSchema.tools(for: .ensemble(boardID: "x"), areas: [area]).map(\.name)
                .contains("synthetic_tool"))
    }

    @Test("The risk of an area tool comes from its area; fixed cases and unknown names stay")
    func areaRisk() {
        let area = Self.syntheticArea(risk: .sensitive)
        #expect(VoiceToolSchema.extraRisk(of: "synthetic_tool", areas: [area]) == .sensitive)
        #expect(VoiceToolSchema.extraRisk(of: "synthetic_tool") == nil)
        #expect(VoiceToolSchema.extraRisk(of: "no_such_tool", areas: [area]) == nil)
        #expect(VoiceToolSchema.extraRisk(of: "show_view", areas: [area]) == .edit)
        #expect(VoiceToolSchema.extraRisk(of: "list_ensembles", areas: [area]) == .read)
    }

    @Test("The backend instructions are the base text when no area has rules")
    func instructionsAreUnchanged() {
        let plain = VoicePersona.rafu.backendInstructions(areas: [])
        #expect(
            plain
                == VoicePersona.rafu.backendInstructions(areas: [Self.syntheticArea(rules: nil)]))
        #expect(
            VoicePersona.rafu.backendInstructions(context: "Style: brief.", areas: [])
                == plain + "\n\nStyle: brief.")
    }

    @Test("Area rules come after the base text and before the context paragraph")
    func areaRulesPlacement() {
        let area = Self.syntheticArea(rules: "Synthetic rule.")
        let plain = VoicePersona.rafu.backendInstructions(areas: [])
        let with = VoicePersona.rafu.backendInstructions(context: "Style: brief.", areas: [area])
        #expect(with == plain + "\n\nSynthetic rule.\n\nStyle: brief.")
        #expect(
            VoicePersona.rafu.backendInstructions(areas: [area]) == plain + "\n\nSynthetic rule.")
    }

    @Test("The Ensemble persona gets no area rules")
    func ensemblePersonaGetsNoAreaRules() {
        let persona = VoicePersona(
            id: "e", name: "E", voice: .default, liveInstructions: "Live.",
            backendInstructions: "Base.", scope: .ensemble(boardID: "x"))
        let area = Self.syntheticArea(rules: "Synthetic rule.")
        #expect(persona.backendInstructions(areas: [area]) == "Base.")
    }
}
