import Foundation

/// The speed of a Codex conversation (`service_tier`). The raw value is the
/// token of a tool call and of the option `-c service_tier="…"`. CLI facts:
/// docs/references/agent-cli-commands.md.
public nonisolated enum CodexSpeed: String, CaseIterable, Codable, Sendable {
    case normal = "default"
    case fast
    case ultrafast

    /// From `service_tier` of a session file, where Codex writes `priority` for
    /// `fast`. Nil for a value that Rafu does not know.
    public init?(recordedTier: String) {
        switch recordedTier {
        case "default": self = .normal
        case "priority": self = .fast
        case "ultrafast": self = .ultrafast
        default: return nil
        }
    }

    public var displayName: String {
        switch self {
        case .normal: "Normal"
        case .fast: "Fast"
        case .ultrafast: "Ultrafast"
        }
    }

    /// The options at a start and on `codex resume <id>`. They change no file.
    public var flags: [String] { ["-c", "service_tier=\"\(rawValue)\""] }
}

/// The models of Codex and the speeds that each has, from the list that Codex
/// keeps and updates in `models_cache.json`. Rafu only reads it.
public nonisolated struct CodexSpeedCatalog: Equatable, Sendable {
    public struct Tier: Equatable, Sendable {
        public let id: String
        public let name: String
        /// "2x speed, increased usage"
        public let detail: String?

        public init(id: String, name: String, detail: String? = nil) {
            self.id = id
            self.name = name
            self.detail = detail
        }

        /// `priority` is the id that Codex gives to Fast.
        var speed: CodexSpeed? {
            let words = [id, name].map { $0.lowercased() }
            if words.contains("ultrafast") { return .ultrafast }
            return words.contains("priority") || words.contains("fast") ? .fast : nil
        }
    }

    public struct Model: Equatable, Sendable {
        public let id: String
        public let name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    /// The models that Codex shows in its own picker, in the same order. Empty
    /// when the list was not read.
    public let models: [Model]

    /// 0.6 MB with 13 models on 2026-12-25: each model has its instructions.
    static let maximumFileBytes = 8 << 20
    static let maximumModels = 200

    private let tiers: [String: [Tier]]
    private let efforts: [String: [String]]

    /// The efforts of a model that the list does not have.
    static let commonEfforts = ["low", "medium", "high"]

    /// It knows no model.
    public static let empty = CodexSpeedCatalog(tiers: [:])

    public init(
        tiers: [String: [Tier]], models: [Model] = [], efforts: [String: [String]] = [:]
    ) {
        self.tiers = tiers
        self.efforts = efforts
        self.models = models
    }

    /// `models[]` with `slug`, `service_tiers` and `additional_speed_tiers`. A
    /// model with neither list is left out: then its speeds are not known.
    public init(data: Data) {
        let models = AgentHistoryJSON.array(AgentHistoryJSON.object(data)?["models"]) ?? []
        var tiers: [String: [Tier]] = [:]
        var shown: [(rank: Int, model: Model)] = []
        var efforts: [String: [String]] = [:]
        for case let model as [String: Any] in models.prefix(Self.maximumModels) {
            guard let slug = AgentHistoryJSON.nonEmptyString(model["slug"]) else { continue }
            // `hide` is for a retired model and for one that Codex uses itself.
            if model["visibility"] as? String == "list",
                CanvasAgentConfigurePlan.isValidModel(slug)
            {
                let name = AgentHistoryJSON.nonEmptyString(model["display_name"]) ?? slug
                shown.append(
                    (
                        model["priority"] as? Int ?? .max,
                        Model(id: slug, name: AgentHistoryText.singleLine(name, limit: 60))
                    ))
            }
            let levels = (AgentHistoryJSON.array(model["supported_reasoning_levels"]) ?? [])
                .prefix(16).compactMap { AgentHistoryJSON.dictionary($0)?["effort"] as? String }
            let known = CanvasAgentConfigureAgent.codex.efforts.filter(levels.contains)
            if !known.isEmpty { efforts[slug] = known }
            let listed = AgentHistoryJSON.array(model["service_tiers"])
            let more = AgentHistoryJSON.array(model["additional_speed_tiers"])
            guard listed != nil || more != nil else { continue }
            tiers[slug] =
                (listed ?? []).prefix(16).compactMap { value in
                    guard let tier = AgentHistoryJSON.dictionary(value),
                        let id = AgentHistoryJSON.nonEmptyString(tier["id"])
                    else { return nil }
                    return Tier(
                        id: id, name: AgentHistoryJSON.nonEmptyString(tier["name"]) ?? id,
                        detail: AgentHistoryJSON.nonEmptyString(tier["description"])
                            .map { AgentHistoryText.singleLine($0, limit: 80) })
                }
                + (more ?? []).prefix(16).compactMap { $0 as? String }.map {
                    Tier(id: $0, name: $0)
                }
        }
        self.tiers = tiers
        self.efforts = efforts
        self.models = shown.enumerated()
            .sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }
            .map(\.element.model)
    }

    public static func file(in codexHome: URL) -> URL {
        codexHome.appending(path: "models_cache.json", directoryHint: .notDirectory)
    }

    /// Empty when the file is not there, or is too large.
    @concurrent
    public static func load(codexHome: URL) async -> CodexSpeedCatalog {
        guard let handle = try? FileHandle(forReadingFrom: file(in: codexHome)) else {
            return .empty
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maximumFileBytes + 1),
            data.count <= maximumFileBytes
        else { return .empty }
        return CodexSpeedCatalog(data: data)
    }

    /// The efforts of a model, from low to high.
    public func efforts(for model: String?) -> [String] {
        model.flatMap { efforts[$0] } ?? Self.commonEfforts
    }

    /// The effort that `model` has for `wanted`: the same one, or the nearest
    /// lower one. Nil when the list does not have the model.
    public func nearestEffort(to wanted: String, for model: String?) -> String? {
        guard let steps = model.flatMap({ efforts[$0] }) else { return nil }
        let order = CanvasAgentConfigureAgent.codex.efforts
        guard let rank = order.firstIndex(of: wanted) else { return nil }
        return steps.last { (order.firstIndex(of: $0) ?? .max) <= rank }
    }

    /// Why Rafu does not use `effort` with `model`. Nil when it can, and also
    /// when the list does not have the model.
    public func refusal(ofEffort effort: String, for model: String?) -> String? {
        guard let model, let steps = efforts[model], !steps.contains(effort) else { return nil }
        return "\(model) has the efforts \(steps.joined(separator: ", "))."
    }

    /// The speeds to offer, with Normal first. Only Normal: there is no choice.
    /// Fast is also there for a model that the list does not have.
    public func speeds(for model: String?) -> [CodexSpeed] {
        guard let listed = model.flatMap({ tiers[$0] }) else { return [.normal, .fast] }
        let speeds = Set(listed.compactMap(\.speed))
        return CodexSpeed.allCases.filter { $0 == .normal || speeds.contains($0) }
    }

    /// The words of Codex for a speed of a model.
    public func detail(of speed: CodexSpeed, for model: String?) -> String? {
        model.flatMap { tiers[$0] }?.first { $0.speed == speed && $0.detail != nil }?.detail
    }

    /// Why Rafu does not start or change to `speed`. Nil when it can.
    public func refusal(of speed: CodexSpeed, for model: String?) -> String? {
        guard !speeds(for: model).contains(speed) else { return nil }
        let name = model ?? "this model"
        return speed == .ultrafast
            ? "The Codex model list has no ultra fast speed for \(name). Codex would accept it and then silently use normal speed."
            : "The Codex model list has no Fast speed for \(name)."
    }
}
