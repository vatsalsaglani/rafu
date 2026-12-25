import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Model picker rows")
struct ModelPickerCatalogTests {
    /// The rows of `agy models` on 2026-12-23, in its order.
    private static let live = [
        "gemini-4-neon-high\tGemini Neon (High)", "gemini-4-neon-xhigh\tGemini Neon (XHigh)",
        "gemini-4-neon-medium\tGemini Neon (Medium)", "gemini-4-neon-low\tGemini Neon (Low)",
        "gemini-4-carbon-medium\tGemini Carbon (Medium)",
        "gemini-4-carbon-high\tGemini Carbon (High)", "gemini-4-carbon-low\tGemini Carbon (Low)",
        "gemini-helium-high\tGemini Helium (High)", "gemini-helium-xhigh\tGemini Helium (XHigh)",
        "gemini-helium-medium\tGemini Helium (Medium)", "gemini-helium-low\tGemini Helium (Low)",
        "gemini-4-hydrogen-high\tGemini Hydrogen (High)",
        "gemini-4-hydrogen-xhigh\tGemini Hydrogen (XHigh)",
        "gemini-4-hydrogen-medium\tGemini Hydrogen (Medium)",
        "gemini-4-hydrogen-low\tGemini Hydrogen (Low)",
        "gemini-pro-orchestrator-neon\tOrchestrator (Neon)",
        "gemini-pro-orchestrator\tOrchestrator (Carbon)",
        "claude-opus-5-5-low\tClaude Opus 5.5 (Low)",
        "claude-opus-5-5-medium\tClaude Opus 5.5 (Medium)",
        "claude-opus-5-5-high\tClaude Opus 5.5 (High)",
        "claude-sonnet-5-5-low\tClaude Sonnet 5.5 (Low)",
        "claude-sonnet-5-5-medium\tClaude Sonnet 5.5 (Medium)",
        "claude-sonnet-5-5-high\tClaude Sonnet 5.5 (High)",
    ].joined(separator: "\n")

    private func liveChoices() throws -> [ConductorModelChoice] {
        try #require(AntigravityAdapter.parseDiscoveredModels(Self.live))
    }

    private func antigravity(_ model: String?) throws -> ModelPickerValues {
        ModelPickerValues(
            rows: ModelPickerCatalog.grouped(try liveChoices()), currentModel: model,
            isGrouped: true)
    }

    private func row(_ name: String, in values: ModelPickerValues) throws -> ModelPickerRow {
        try #require(values.rows.first { $0.name == name })
    }

    private let claude = ModelPickerCatalog.rows(
        ClaudeCodeAdapter().curatedModels(), for: .claudeCode)

    @Test("The 23 Antigravity ids give 8 rows, and each id stays")
    func groups() throws {
        let choices = try liveChoices()
        let rows = ModelPickerCatalog.grouped(choices)
        #expect(choices.count == 23)
        #expect(
            rows.map(\.name) == [
                "Gemini Neon", "Gemini Carbon", "Gemini Helium", "Gemini Hydrogen",
                "Orchestrator (Neon)", "Orchestrator (Carbon)", "Claude Opus 5.5",
                "Claude Sonnet 5.5",
            ])
        #expect(rows[0].efforts == ["low", "medium", "high", "xhigh"])
        #expect(rows[1].efforts == ["low", "medium", "high"])
        #expect(Set(rows.flatMap { $0.variants.map(\.id) }) == Set(choices.map(\.id)))
        #expect(Set(rows.map(\.id)).count == 8)
    }

    @Test("Orchestrator is a model, so it has no gauge")
    func orchestrator() throws {
        let values = try antigravity("gemini-pro-orchestrator")
        for name in ["Orchestrator (Neon)", "Orchestrator (Carbon)"] {
            let row = try row(name, in: values)
            #expect(row.efforts.isEmpty && row.variants.count == 1 && !values.hasGauge(row))
        }
    }

    @Test("The label and the id must both name the same effort")
    func strictGroups() {
        func names(_ id: String, _ label: String) -> [String] {
            ModelPickerCatalog.grouped([
                ConductorModelChoice(id: id, displayName: label, source: .discovered)
            ]).map(\.name)
        }
        #expect(names("a-high", "A (High)") == ["A"])
        #expect(names("a-low", "A (High)") == ["A (High)"])
        #expect(names("a-high", "A High") == ["A High"])
        #expect(names("-high", "A (High)") == ["A (High)"])
    }

    @Test("An old label of Rafu joins the live group of the same model")
    func curatedLabels() throws {
        let merged = ConductorModelCatalog.merge(
            curated: AntigravityAdapter.curatedModelChoices, discovered: try liveChoices())
        let rows = ModelPickerCatalog.grouped(merged)
        #expect(rows.count { $0.name.contains("Neon") && !$0.efforts.isEmpty } == 1)
        #expect(rows.first?.name == "Gemini Neon" && rows.first?.efforts.count == 4)
        // With no live list, Rafu shows what it has.
        #expect(
            ModelPickerCatalog.grouped(AntigravityAdapter.curatedModelChoices).first?.name
                == "Gemini 4 Neon")
    }

    @Test("A missing effort gives the nearest lower one of the list, never a new id")
    func missingEffort() throws {
        let values = try antigravity("gemini-4-neon-xhigh")
        let carbon = try row("Gemini Carbon", in: values)
        #expect(
            values.choice(of: carbon, isPointer: true)?.model == .id("gemini-4-carbon-high"))
        let known = Set(try liveChoices().map(\.id))
        for row in values.rows {
            for effort in ModelPickerCatalog.effortWords + ["auto", "none"] {
                let variant = try #require(ModelPickerCatalog.variant(of: row, effort: effort))
                #expect(known.contains(variant.id))
            }
        }
    }

    @Test("The highlight starts on the current model, not on the first row")
    func startRow() throws {
        let values = try antigravity("claude-opus-5-5-low")
        #expect(values.startRow(query: "")?.name == "Claude Opus 5.5")
        #expect(values.startRow(query: "  ")?.name == "Claude Opus 5.5")
        #expect(values.startRow(query: "helium")?.name == "Gemini Helium")
        #expect(values.startRow(query: "nothing") == nil)
        #expect(values.knownEffort == "low")
    }

    @Test("Claude has one row for an alias and the full id that runs")
    func claudeAlias() throws {
        let rows = ModelPickerCatalog.adding(
            "claude-sonnet-5-6", named: "Sonnet 5.6", to: claude, cli: .claudeCode,
            note: "Not in the list", reportedNote: "Running as")
        #expect(rows.map(\.name) == ["Fable", "Opus", "Sonnet", "Haiku"])
        #expect(rows[2].note == "Running as claude-sonnet-5-6")
        let values = ModelPickerValues(
            rows: rows, currentModel: "claude-sonnet-5-6", currentEffort: "medium",
            efforts: ["low", "medium", "high"])
        #expect(values.currentRow?.name == "Sonnet")
        // A family that the list does not have, and an id that the user typed.
        for (id, note) in [("claude-mythos-1", "Running as"), ("claude-sonnet-5-6", nil)] {
            let more = ModelPickerCatalog.adding(
                id, named: id, to: claude, cli: .claudeCode, note: "Not in the list",
                reportedNote: note)
            #expect(more.count == 5 && more.first?.note == "Not in the list")
        }
    }

    @Test("An unlisted Codex model keeps its row and its id")
    func codexUnlisted() {
        let listed = ModelPickerCatalog.rows(CodexAdapter().curatedModels(), for: .codex)
        let rows = ModelPickerCatalog.adding(
            "gpt-6.2-sol", named: "gpt-6.2-sol", to: listed, cli: .codex, note: "Not in the list")
        #expect(rows.count == listed.count + 1)
        #expect(rows.first?.name == "gpt-6.2-sol" && rows.first?.note == "Not in the list")
        let again = ModelPickerCatalog.adding(
            "gpt-5.5", named: "x", to: listed, cli: .codex, note: "")
        #expect(again == listed)
    }

    @Test("The keys move the effort one step and stop at the ends")
    func effortSteps() throws {
        let values = ModelPickerValues(
            rows: claude, currentModel: "opus", currentEffort: "high",
            efforts: ["low", "medium", "high"])
        let opus = try row("Opus", in: values)
        #expect(values.effort(of: opus, draft: nil, movedBy: -1) == "medium")
        #expect(values.effort(of: opus, draft: nil, movedBy: 1) == "high")
        #expect(values.effort(of: opus, draft: "low", movedBy: -1) == "low")
        // `auto` is not in this list, so the gauge starts from its first step.
        var auto = values
        auto.currentEffort = "auto"
        #expect(auto.effort(of: opus, draft: nil) == nil)
        #expect(auto.effort(of: opus, draft: nil, movedBy: 1) == "low")
    }

    @Test("A choice has only what changes")
    func choices() throws {
        let values = ModelPickerValues(
            rows: [.programDefault("Default model")] + claude, currentModel: "opus",
            currentEffort: "high", efforts: ["low", "medium", "high"], disabledRows: ["haiku"])
        func choice(_ name: String, _ effort: String?) throws -> ModelPickerChoice? {
            values.choice(of: try row(name, in: values), effort: effort, isPointer: false)
        }
        #expect(
            try choice("Opus", "low") == .init(model: .unchanged, effort: "low", isPointer: false))
        #expect(try choice("Opus", nil) == .init(model: .id("opus"), isPointer: false))
        #expect(
            try choice("Fable", "low")
                == .init(model: .id("fable"), effort: "low", isPointer: false))
        #expect(try choice("Default model", nil) == .init(model: .programDefault, isPointer: false))
        #expect(try choice("Haiku", nil) == nil)
    }

    @Test("The gauge is full up to the choice, but auto is no amount")
    func gaugeFill() {
        let steps = ["low", "medium", "high", "auto"]
        func filled(_ chosen: String?) -> [String] {
            steps.filter { ModelPickerValues.isFilled($0, chosen: chosen, in: steps) }
        }
        #expect(filled("medium") == ["low", "medium"])
        #expect(filled("auto") == ["auto"])
        #expect(filled(nil).isEmpty)
    }

    @Test("The start form keeps one effort for an Antigravity model")
    func startForm() throws {
        var form = ChatStartForm()
        form.choose(.init(model: .id("sonnet"), effort: "high"))
        let claudeValues = form.pickerValues(models: ClaudeCodeAdapter().curatedModels())
        #expect(form.pickerTitle(claudeValues) == "Sonnet · High")
        #expect(claudeValues.currentRow?.name == "Sonnet")
        form.choose(.init(model: .programDefault))
        #expect(form.model == nil && form.effort == "high")

        form.select(.antigravity)
        form.choose(.init(model: .unchanged, effort: "low"))
        form.choose(.init(model: .id("gemini-4-neon-high")))
        #expect(form.effort == nil)
        #expect(
            form.pickerTitle(form.pickerValues(models: try liveChoices())) == "Gemini Neon · High")
    }

    @Test("The chat picker shows the choice that waits as the current one")
    @MainActor
    func chatValues() throws {
        let reported = ChatAgentSettings(
            program: .claudeCode, model: "claude-sonnet-5-6", effort: "medium")
        let now = ChatModelMenu.values(
            cli: .claudeCode, reported: reported, choice: nil, isNextStart: false)
        #expect(now.currentRow?.name == "Sonnet" && now.knownEffort == "medium")
        #expect(now.currentRow?.note == "Running as claude-sonnet-5-6")
        #expect(now.efforts.contains("auto"))
        let next = ChatModelMenu.values(
            cli: .claudeCode, reported: reported, choice: .init(model: "opus", effort: "high"),
            isNextStart: true)
        #expect(next.currentRow?.name == "Opus" && next.knownEffort == "high")
        #expect(!next.efforts.contains("auto"))
        // Nothing is known: the first row is the default, and it is the current one.
        let unknown = ChatModelMenu.values(
            cli: .codex, reported: nil, choice: nil, isNextStart: true)
        #expect(unknown.currentRow?.isDefault == true)
        // Antigravity quits when it does not know the model at a start.
        let old = ChatAgentSettings(program: .antigravity, model: "gemini-1-old")
        #expect(
            ChatModelMenu.values(cli: .antigravity, reported: old, choice: nil, isNextStart: true)
                .disabledRows == ["gemini-1-old"])
        #expect(
            ChatModelMenu.values(cli: .antigravity, reported: old, choice: nil, isNextStart: false)
                .disabledRows.isEmpty)
    }
}
