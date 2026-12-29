import Foundation

/// One area of voice tools that are not board tools: its tool list, its risk
/// table and its persona rules. Each later voice package (Meetings control,
/// Up next answers, small app tools) fills the area in its own file, so the
/// shared voice files stay closed. The area holds data only; the runner for
/// the area lives in the app target (`VoiceToolExecutor.routeAppTool`).
public nonisolated struct VoiceToolArea: Equatable, Sendable {
    /// A short stable name, for example `meetings`. Unique in `VoiceAppToolAreas.all`.
    public var id: String
    /// The tools the voice backend gets for this area, in order.
    public var tools: [VoiceFunctionTool]
    /// One risk for each tool, under the same Off / Ask / Allow rules.
    public var risks: [String: CanvasAgentRisk]
    /// One short paragraph for the backend instructions, or `nil`.
    public var personaRules: String?

    public init(
        id: String, tools: [VoiceFunctionTool], risks: [String: CanvasAgentRisk],
        personaRules: String?
    ) {
        self.id = id
        self.tools = tools
        self.risks = risks
        self.personaRules = personaRules
    }

    /// True when this area has a tool with that name.
    public func declares(_ name: String) -> Bool {
        tools.contains { $0.name == name }
    }
}

/// The list of areas and the checker that refuses a bad area. A later
/// package finds its mistake in `VoiceToolAreaTests`, not in a live voice
/// session.
public nonisolated enum VoiceAppToolAreas {
    public static let all: [VoiceToolArea] = [
        VoiceMeetingTools.area, VoiceRequestTools.area, VoiceAppTools.area, VoiceChatTools.area,
    ]

    /// The area tools, in area order.
    public static func tools(in areas: [VoiceToolArea] = all) -> [VoiceFunctionTool] {
        areas.flatMap(\.tools)
    }

    /// The risk of an area tool, or `nil` when no area declares the name.
    public static func risk(of name: String, in areas: [VoiceToolArea] = all) -> CanvasAgentRisk? {
        for area in areas where area.declares(name) { return area.risks[name] }
        return nil
    }

    /// The rules paragraphs of the areas that have one, in area order.
    public static func personaRules(in areas: [VoiceToolArea] = all) -> [String] {
        areas.compactMap { area in
            guard let rules = area.personaRules, !rules.isEmpty else { return nil }
            return rules
        }
    }

    /// Names an area tool must not use. The executor sends each
    /// `CanvasAgentTool` name to the board path first, so an area tool with
    /// such a name can never run. Example: a later "read a meeting by voice"
    /// tool cannot be named `meeting_read`, because that is a hidden board tool.
    public static var reservedNames: Set<String> {
        var names = Set(CanvasAgentTool.allCases.map(\.rawValue))
        names.formUnion(VoiceToolSchema.orchestratorNames)
        names.formUnion(VoiceToolSchema.viewNames)
        names.formUnion(VoiceToolSchema.workOrderNames)
        names.formUnion(VoiceToolSchema.metaNames)
        return names
    }

    /// Everything wrong with these areas. Empty means the areas are sound.
    public static func problems(in areas: [VoiceToolArea], reserved: Set<String>) -> [String] {
        var problems: [String] = []
        var seenAreas = Set<String>()
        var owner: [String: String] = [:]
        for area in areas {
            if !seenAreas.insert(area.id).inserted {
                problems.append("Two areas have the id \(area.id).")
            }
            for tool in area.tools {
                let name = tool.name
                if !isValidName(name) {
                    problems.append("\(area.id): \(name) is not a valid tool name.")
                }
                if reserved.contains(name) {
                    problems.append("\(area.id): \(name) is a reserved name.")
                }
                if let first = owner[name] {
                    problems.append(
                        first == area.id
                            ? "\(area.id): \(name) is declared twice."
                            : "\(name) is in the areas \(first) and \(area.id).")
                } else {
                    owner[name] = area.id
                }
                if area.risks[name] == nil {
                    problems.append("\(area.id): \(name) has no risk.")
                }
                if tool.parameters["type"] != "object"
                    || tool.parameters["additionalProperties"] != false
                {
                    problems.append("\(area.id): \(name) does not take a closed object.")
                }
            }
            let names = Set(area.tools.map(\.name))
            for key in area.risks.keys.sorted() where !names.contains(key) {
                problems.append("\(area.id): the risk for \(key) has no tool.")
            }
        }
        return problems
    }

    /// Lower case letters, digits and `_`; 1 to 64 characters; first a letter.
    static func isValidName(_ name: String) -> Bool {
        guard (1...64).contains(name.utf8.count), let first = name.unicodeScalars.first,
            first.value >= 97, first.value <= 122
        else { return false }
        return name.unicodeScalars.allSatisfy {
            ($0.value >= 97 && $0.value <= 122) || ($0.value >= 48 && $0.value <= 57)
                || $0 == "_"
        }
    }
}
