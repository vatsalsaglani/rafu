import RafuCore
import SwiftUI

@testable import RafuApp

/// The sample agents of the prototype (`docs/plans/look-and-feel/effort.html`).
@MainActor
enum EffortFixtures {
    nonisolated static let six = ["low", "medium", "high", "xhigh", "max", "ultra"]
    nonisolated static let five = Array(six.prefix(5))

    private nonisolated static let codexModels: [(id: String, name: String, efforts: [String])] = [
        ("gpt-6.3-astra", "GPT-6.3-Astra", six), ("gpt-6.2-astra", "GPT-6.2-Astra", six),
        ("gpt-6.2-sol", "GPT-6.2-Sol", six), ("gpt-6.1-terra", "GPT-6.1 Terra", six),
        ("gpt-6.1-sol", "GPT-6.1-Sol", six), ("gpt-6-astra", "GPT-6-Astra", six),
        ("gpt-6-sol", "GPT-6-Sol", six), ("gpt-6-luna", "GPT-6-Luna", five),
        ("gpt-5.6-luna", "GPT-5.6-Luna", five),
    ]

    /// `levels` gives each model the same number of levels.
    static func codex(
        effort: String? = "high", levels: Int? = nil, speed: CodexSpeed = .normal,
        hasUltrafast: Bool = false, hasFast: Bool = true
    ) -> ModelPickerValues {
        let fast = CodexSpeedCatalog.Tier(
            id: "priority", name: "Fast", detail: "2x speed, increased usage")
        let ultrafast = CodexSpeedCatalog.Tier(
            id: "ultrafast", name: "Ultrafast", detail: "3x speed, high usage")
        let catalog = CodexSpeedCatalog(
            tiers: Dictionary(
                uniqueKeysWithValues: codexModels.map {
                    ($0.id, hasUltrafast ? [fast, ultrafast] : hasFast ? [fast] : [])
                }),
            efforts: Dictionary(
                uniqueKeysWithValues: codexModels.map {
                    ($0.id, levels.map { Array(six.prefix($0)) } ?? $0.efforts)
                }))
        return ModelPickerValues(
            rows: rows(codexModels.map { ($0.id, $0.name) }), currentModel: "gpt-6.3-astra",
            currentEffort: effort, speeds: catalog, currentSpeed: speed)
    }

    static func claude(effort: String? = "medium") -> ModelPickerValues {
        ModelPickerValues(
            rows: rows([
                ("fable", "Fable"), ("opus", "Opus"), ("sonnet", "Sonnet"), ("haiku", "Haiku"),
            ]),
            currentModel: "sonnet", currentEffort: effort, efforts: five + ["auto"])
    }

    /// Antigravity: the ids of the models have the effort.
    static func antigravity(model: String = "neon-high") -> ModelPickerValues {
        func row(_ id: String, _ name: String, _ efforts: [String]) -> ModelPickerRow {
            ModelPickerRow(
                id: id, name: name,
                variants: efforts.isEmpty
                    ? [.init(id: id, effort: nil)]
                    : efforts.map { .init(id: "\(id)-\($0)", effort: $0) })
        }
        return ModelPickerValues(
            rows: [
                row("neon", "Gemini Neon", Array(six.prefix(4))),
                row("carbon", "Gemini Carbon", Array(six.prefix(3))),
                row("helium", "Gemini Helium", Array(six.prefix(4))),
                row("orch-neon", "Orchestrator (Neon)", []),
                row("opus55", "Claude Opus 5.5", Array(six.prefix(3))),
            ], currentModel: model, isGrouped: true)
    }

    private static func rows(_ models: [(String, String)]) -> [ModelPickerRow] {
        models.map {
            ModelPickerRow(id: $0.0, name: $0.1, variants: [.init(id: $0.0, effort: nil)])
        }
    }
}
