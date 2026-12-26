import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Speed in the model picker")
struct ModelPickerSpeedTests {
    static let catalog = CodexSpeedCatalog(tiers: [
        "m-fast": [.init(id: "priority", name: "Fast", detail: "2x speed, increased usage")],
        "m-ultra": [
            .init(id: "priority", name: "Fast"), .init(id: "ultrafast", name: "Ultrafast"),
        ],
        "m-slow": [],
    ])
    private let models = ["m-fast", "m-ultra", "m-slow", "m-new"].map {
        ConductorModelChoice(id: $0, displayName: $0, source: .curated)
    }

    private func form(_ model: String, _ speed: CodexSpeed? = nil) -> ChatStartForm {
        var form = ChatStartForm()
        form.select(.codex)
        form.choose(.init(model: .id(model), speed: speed), speeds: Self.catalog)
        return form
    }

    @Test("Each model shows only its own speeds, and other programs show none")
    func values() throws {
        let values = form("m-fast", .fast).pickerValues(models: models, speeds: Self.catalog)
        func row(_ name: String) throws -> ModelPickerRow {
            try #require(values.rows.first { $0.name == name })
        }
        #expect(values.speeds(of: try row("m-fast")) == [.normal, .fast])
        #expect(values.speeds(of: try row("m-ultra")).count == 3)
        #expect(values.speeds(of: try row("m-slow")).isEmpty)
        #expect(values.speeds(of: try row("m-new")) == [.normal, .fast])
        #expect(values.speed(of: try row("m-fast"), draft: nil) == .fast)
        #expect(values.speed(of: try row("m-slow"), draft: nil) == .normal)
        #expect(values.speedDetail(of: try row("m-fast"), .normal) == "2x speed, increased usage")
        // The speed alone does not name the model again.
        #expect(
            values.choice(of: try row("m-fast"), speed: .normal, isPointer: true)
                == .init(model: .unchanged, speed: .normal))
        #expect(
            values.choice(of: try row("m-new"), speed: .fast, isPointer: true)
                == .init(model: .id("m-new"), speed: .fast))
        #expect(
            values.choice(of: try row("m-slow"), speed: .fast, isPointer: true)?.speed == nil)
        var claude = ChatStartForm()
        claude.select(.claudeCode)
        let other = claude.pickerValues(models: models, speeds: Self.catalog)
        #expect(other.rows.allSatisfy { other.speeds(of: $0).isEmpty })
    }

    @Test("The live Codex list replaces the shipped one, and only for Codex")
    @MainActor
    func liveModels() {
        let live = CodexSpeedStore(
            catalog: .init(tiers: [:], models: [.init(id: "m-new", name: "M New")]))
        CodexSpeedStore.$override.withValue(live) {
            let settings = ConductorSettingsModel()
            #expect(settings.availableModels(for: .codex).map(\.id) == ["m-new"])
            #expect(settings.availableModels(for: .claudeCode).count > 1)
        }
        CodexSpeedStore.$override.withValue(CodexSpeedStore(catalog: .empty)) {
            #expect(
                ConductorSettingsModel().availableModels(for: .codex)
                    == CodexAdapter().curatedModels())
        }
    }

    @Test("The slider has the efforts of the Codex model, and a new model gets one that it has")
    func efforts() throws {
        let catalog = CodexSpeedCatalog(
            tiers: [:],
            efforts: ["m-fast": ["low", "max", "ultra"], "m-slow": ["low", "high", "max"]])
        var form = ChatStartForm()
        form.select(.codex)
        form.choose(.init(model: .id("m-fast"), effort: "ultra"), speeds: catalog)
        let values = form.pickerValues(models: models, speeds: catalog)
        let fast = try #require(values.rows.first { $0.name == "m-fast" })
        let slow = try #require(values.rows.first { $0.name == "m-slow" })
        #expect(values.efforts(of: fast) == ["low", "max", "ultra"])
        #expect(values.effort(of: slow, draft: nil) == "max")
        #expect(
            values.choice(of: slow, isPointer: true)
                == .init(model: .id("m-slow"), effort: "max"))
        #expect(
            values.choice(of: fast, effort: "low", isPointer: true)
                == .init(model: .unchanged, effort: "low"))
        #expect(values.efforts(of: values.rows[0]) == ["low", "medium", "high"])
    }

    @Test("A new model drops a speed that it does not have")
    func formSpeed() {
        var form = form("m-ultra", .ultrafast)
        #expect(form.speed == .ultrafast)
        form.choose(.init(model: .id("m-fast")), speeds: Self.catalog)
        #expect(form.speed == nil)
        form.choose(.init(model: .unchanged, speed: .fast), speeds: Self.catalog)
        #expect(form.speed == .fast)
        form.select(.claudeCode)
        #expect(form.speed == nil)
    }

    @Test("The chat shows the speed that the session file has, or the choice that waits")
    @MainActor
    func chat() {
        let reported = ChatAgentSettings(program: .codex, model: "m-fast", speed: .fast)
        let now = ChatModelMenu.values(
            cli: .codex, reported: reported, choice: nil, isNextStart: false, speeds: Self.catalog)
        #expect(now.currentSpeed == .fast)
        let next = ChatModelMenu.values(
            cli: .codex, reported: reported, choice: .init(speed: .normal), isNextStart: true,
            speeds: Self.catalog)
        #expect(next.currentSpeed == .normal)
        #expect(
            ChatAgentSettingsText.change(.init(model: "m-a", speed: .fast), choices: [])
                == "m-a · Fast speed")
        #expect(ChatAgentSettingsText.withSpeed("m-a", .normal) == "m-a")
        #expect(ChatAgentSettingsText.withSpeed("m-a", .fast) == "m-a, Fast speed")
    }
}
