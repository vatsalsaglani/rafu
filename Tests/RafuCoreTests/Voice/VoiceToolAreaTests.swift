import Foundation
import Testing

@testable import RafuCore

@Suite("Voice tool areas")
struct VoiceToolAreaTests {
    private static func area(
        id: String = "synthetic", names: [String] = ["synthetic_tool"],
        risks: [String: CanvasAgentRisk]? = nil
    ) -> VoiceToolArea {
        VoiceToolArea(
            id: id, tools: names.map { VoiceToolSchema.tool($0, "A synthetic tool.") },
            risks: risks
                ?? Dictionary(
                    names.map { ($0, CanvasAgentRisk.edit) }, uniquingKeysWith: { a, _ in a }),
            personaRules: nil)
    }

    private static func problems(_ areas: [VoiceToolArea]) -> [String] {
        VoiceAppToolAreas.problems(in: areas, reserved: VoiceAppToolAreas.reservedNames)
    }

    /// The gate for each later voice package: its area must stay sound.
    @Test("The real areas have no problem")
    func realAreasAreSound() {
        #expect(Self.problems(VoiceAppToolAreas.all).isEmpty)
        #expect(VoiceAppToolAreas.all.map(\.id) == ["meetings", "requests", "app", "chat"])
    }

    @Test("A sound synthetic area has no problem")
    func syntheticAreaIsSound() {
        #expect(Self.problems([Self.area()]).isEmpty)
    }

    @Test("Reserved names hold each board tool, hidden ones too, and each fixed voice tool")
    func reservedNames() {
        let reserved = VoiceAppToolAreas.reservedNames
        for tool in CanvasAgentTool.allCases {
            #expect(reserved.contains(tool.rawValue), Comment(rawValue: tool.rawValue))
        }
        for name in VoiceToolSchema.orchestratorNames + VoiceToolSchema.viewNames
            + VoiceToolSchema.workOrderNames + VoiceToolSchema.metaNames
        {
            #expect(reserved.contains(name), Comment(rawValue: name))
        }
    }

    @Test("A reserved name is a problem")
    func reservedCollision() {
        for name in ["meeting_read", "terminal_create", "voice_confirm", "show_view"] {
            #expect(!Self.problems([Self.area(names: [name])]).isEmpty, Comment(rawValue: name))
        }
    }

    @Test("A name in two areas, or twice in one area, is a problem")
    func duplicateNames() {
        #expect(
            !Self.problems([Self.area(id: "a"), Self.area(id: "b")]).isEmpty)
        #expect(
            !Self.problems([Self.area(names: ["synthetic_tool", "synthetic_tool"])]).isEmpty)
    }

    @Test("A tool with no risk, and a risk with no tool, are problems")
    func riskMismatch() {
        #expect(!Self.problems([Self.area(risks: [:])]).isEmpty)
        #expect(
            !Self.problems([Self.area(risks: ["synthetic_tool": .edit, "extra": .read])]).isEmpty)
    }

    @Test("A name must be lower case letters, digits and underscore, 1 to 64, first a letter")
    func nameShape() {
        let bad = ["", "Upper", "has-dash", "has space", "1start", "_start", "é_tool"]
        for name in bad + [String(repeating: "a", count: 65)] {
            #expect(!Self.problems([Self.area(names: [name])]).isEmpty, Comment(rawValue: name))
        }
        for name in ["a", "tool_2", String(repeating: "a", count: 64)] {
            #expect(Self.problems([Self.area(names: [name])]).isEmpty, Comment(rawValue: name))
        }
    }

    @Test("Two areas with the same id are a problem")
    func duplicateAreaIDs() {
        let first = Self.area(id: "same", names: ["tool_one"])
        let second = Self.area(id: "same", names: ["tool_two"])
        #expect(!Self.problems([first, second]).isEmpty)
    }

    @Test("A tool that does not take a closed object is a problem")
    func openParameters() {
        let open = VoiceFunctionTool(
            name: "open_tool", description: "Open.",
            parameters: .object(["type": .string("object")]))
        let area = VoiceToolArea(
            id: "open", tools: [open], risks: ["open_tool": .read], personaRules: nil)
        #expect(!Self.problems([area]).isEmpty)
    }

    @Test("declares, risk and persona rules read the area")
    func lookups() {
        let area = VoiceToolArea(
            id: "x", tools: [VoiceToolSchema.tool("x_tool", "X.")], risks: ["x_tool": .sensitive],
            personaRules: "Rule.")
        #expect(area.declares("x_tool"))
        #expect(!area.declares("y_tool"))
        #expect(VoiceAppToolAreas.risk(of: "x_tool", in: [area]) == .sensitive)
        #expect(VoiceAppToolAreas.risk(of: "y_tool", in: [area]) == nil)
        #expect(VoiceAppToolAreas.personaRules(in: [area, Self.area()]) == ["Rule."])
    }
}
