import Foundation
import RafuCore

/// One model in the model picker. For Antigravity it holds each effort of the
/// model, because there the id of a model has its effort.
nonisolated struct ModelPickerRow: Identifiable, Equatable, Sendable {
    struct Variant: Equatable, Sendable {
        /// The id exactly as the list has it.
        let id: String
        let effort: String?
    }

    /// Stable when a refresh adds an effort.
    let id: String
    let name: String
    /// Only ids that the list really has. Empty for the row that leaves the
    /// choice to the program.
    let variants: [Variant]
    var note: String?
    /// The full id that the program reports for an alias, for example
    /// `claude-sonnet-5-6` for `sonnet`.
    var reportedID: String?

    /// The row that names no model.
    static func programDefault(_ name: String, note: String? = nil) -> ModelPickerRow {
        ModelPickerRow(id: "default", name: name, variants: [], note: note)
    }

    var isDefault: Bool { variants.isEmpty }
    var efforts: [String] { variants.compactMap(\.effort) }

    func contains(_ model: String?) -> Bool {
        guard let model else { return isDefault }
        return reportedID == model || variants.contains { $0.id == model }
    }
}

/// Makes the rows of the model picker from the models that Rafu knows. Pure.
nonisolated enum ModelPickerCatalog {
    /// From low to high.
    static let effortWords = ["low", "medium", "high", "xhigh", "max", "ultra"]
    /// A longer list has a search field.
    static let searchThreshold = 10

    static func rows(_ choices: [ConductorModelChoice], for cli: ConductorCLIID)
        -> [ModelPickerRow]
    {
        cli == .antigravity ? grouped(choices) : flat(choices)
    }

    static func flat(_ choices: [ConductorModelChoice]) -> [ModelPickerRow] {
        choices.map(single)
    }

    /// One row for each base model. A choice joins a group only when its label
    /// is `Base (Effort)` and its id ends with `-effort`. So "Orchestrator
    /// (Neon)" stays alone: Neon is not an effort.
    static func grouped(_ choices: [ConductorModelChoice]) -> [ModelPickerRow] {
        struct Key: Hashable {
            let base: String
            let stem: String
        }
        let parts = choices.map(parts(of:))
        // The labels that ship with Rafu can be older than the live ones, and
        // the live ones win. Else one model gives two rows.
        var liveBases: [String: String] = [:]
        for case (let choice, let part?) in zip(choices, parts) where choice.source == .discovered {
            if liveBases[part.stem] == nil { liveBases[part.stem] = part.base }
        }
        var keys: [Key] = []
        var variants: [Key: [ModelPickerRow.Variant]] = [:]
        var alone: [Key: ModelPickerRow] = [:]
        for (choice, part) in zip(choices, parts) {
            guard let part else {
                let key = Key(base: choice.displayName, stem: "=" + choice.id)
                keys.append(key)
                alone[key] = single(choice)
                continue
            }
            let base = choice.source == .curated ? liveBases[part.stem] ?? part.base : part.base
            let key = Key(base: base, stem: part.stem)
            if variants[key] == nil { keys.append(key) }
            variants[key, default: []].append(.init(id: choice.id, effort: part.effort))
        }
        return keys.compactMap { key in
            if let row = alone[key] { return row }
            guard let variants = variants[key] else { return nil }
            return ModelPickerRow(
                id: "group:\(key.stem):\(key.base)", name: key.base,
                variants: variants.sorted { rank($0.effort) < rank($1.effort) })
        }
    }

    /// Adds `model` when no row has it. For Claude Code, `reportedNote` puts a
    /// full id such as `claude-sonnet-5-6` on the row of its alias `sonnet`.
    static func adding(
        _ model: String?, named name: String, to rows: [ModelPickerRow], cli: ConductorCLIID,
        note: String, reportedNote: String? = nil
    ) -> [ModelPickerRow] {
        guard let model, !rows.contains(where: { $0.contains(model) }) else { return rows }
        var rows = rows
        if cli == .claudeCode, let reportedNote, let family = claudeFamily(model),
            let index = rows.firstIndex(where: { $0.variants.first?.id == family })
        {
            rows[index].reportedID = model
            rows[index].note = "\(reportedNote) \(model)"
            return rows
        }
        let row = ModelPickerRow(
            id: model, name: name, variants: [.init(id: model, effort: nil)], note: note)
        rows.insert(row, at: 0)
        return rows
    }

    static func matches(_ rows: [ModelPickerRow], query: String) -> [ModelPickerRow] {
        RafuDropdownFilter.filter(rows, query: query) { [$0.name] + $0.variants.map(\.id) }
    }

    /// The variant for `effort`, or the nearest lower one that the list has, or
    /// the lowest one. It only selects: it never makes an id.
    static func variant(of row: ModelPickerRow, effort: String?) -> ModelPickerRow.Variant? {
        let wanted = rank(effort ?? "medium")
        return row.variants.last { rank($0.effort) <= wanted } ?? row.variants.first
    }

    /// "Gemini Neon · High". Nil when the list does not have `model`.
    static func title(of model: String, effort: String?, in rows: [ModelPickerRow]) -> String? {
        for row in rows {
            guard let variant = row.variants.first(where: { $0.id == model }) else { continue }
            let effort = (variant.effort ?? effort).map(ChatStartForm.effortName)
            return [row.name, effort].compactMap(\.self).joined(separator: " · ")
        }
        return nil
    }

    // MARK: Parts

    private static func single(_ choice: ConductorModelChoice) -> ModelPickerRow {
        ModelPickerRow(
            id: choice.id, name: choice.displayName,
            variants: [.init(id: choice.id, effort: nil)])
    }

    private static func parts(of choice: ConductorModelChoice)
        -> (base: String, effort: String, stem: String)?
    {
        let label = choice.displayName.trimmingCharacters(in: .whitespaces)
        guard label.hasSuffix(")"), let open = label.lastIndex(of: "(") else { return nil }
        let base = label[..<open].trimmingCharacters(in: .whitespaces)
        let word = label[label.index(after: open)...].dropLast()
            .trimmingCharacters(in: .whitespaces).lowercased()
        guard !base.isEmpty, effortWords.contains(word), choice.id.hasSuffix("-" + word)
        else { return nil }
        let stem = String(choice.id.dropLast(word.count + 1))
        return stem.isEmpty ? nil : (base, word, stem)
    }

    private static func rank(_ effort: String?) -> Int {
        effort.flatMap(effortWords.firstIndex(of:)) ?? effortWords.count
    }

    /// `sonnet` for `claude-sonnet-5-6`.
    private static func claudeFamily(_ model: String) -> String? {
        let words = model.split(separator: "-")
        guard words.count > 2, words[0] == "claude" else { return nil }
        return String(words[1])
    }
}

/// What the user picked in the model picker.
nonisolated struct ModelPickerChoice: Equatable, Sendable {
    enum Model: Equatable, Sendable {
        /// Only the effort changes.
        case unchanged
        case programDefault
        case id(String)
    }

    var model: Model
    /// Nil: no change.
    var effort: String?
    /// Nil: no change.
    var speed: CodexSpeed?
    /// False for a key: then nothing moves.
    var isPointer = true
}

/// The values that the model picker shows, and its rules. Pure.
nonisolated struct ModelPickerValues: Equatable, Sendable {
    var rows: [ModelPickerRow]
    var currentModel: String?
    var currentEffort: String?
    /// The efforts of a program whose model ids have none.
    var efforts: [String] = []
    /// The model ids have the effort (Antigravity).
    var isGrouped = false
    /// The rows that show but cannot be chosen.
    var disabledRows: Set<ModelPickerRow.ID> = []
    /// The speeds of the Codex models. Nil for each other program.
    var speeds: CodexSpeedCatalog?
    var currentSpeed: CodexSpeed?

    var hasSearch: Bool { rows.count > ModelPickerCatalog.searchThreshold }
    var currentRow: ModelPickerRow? { rows.first { $0.contains(currentModel) } }

    /// The row with the highlight at the start: the current model, or the first
    /// match while the user searches.
    func startRow(query: String) -> ModelPickerRow? {
        let matches = ModelPickerCatalog.matches(rows, query: query)
        let isSearching = query.contains { !$0.isWhitespace }
        guard !isSearching, let currentRow else { return matches.first }
        return currentRow
    }

    func efforts(of row: ModelPickerRow) -> [String] {
        // Each Codex model has its own efforts.
        if let speeds { return speeds.efforts(for: codexModel(row)) }
        return isGrouped && !row.isDefault ? row.efforts : efforts
    }

    private func codexModel(_ row: ModelPickerRow) -> String? {
        row.isDefault ? nil : row.variants.first?.id
    }

    /// `wanted`, or the nearest lower effort that a Codex model has.
    private func fitting(_ wanted: String, _ row: ModelPickerRow) -> String? {
        efforts(of: row).contains(wanted)
            ? wanted : speeds?.nearestEffort(to: wanted, for: codexModel(row))
    }

    /// One effort is not a choice.
    func hasGauge(_ row: ModelPickerRow) -> Bool {
        !disabledRows.contains(row.id) && efforts(of: row).count > 1
    }

    /// The effort of the current model.
    var knownEffort: String? {
        currentRow?.variants.first { $0.id == currentModel }?.effort ?? currentEffort
    }

    /// The step that the gauge of `row` shows. `draft` is a step that the user
    /// set with the keys and did not apply yet.
    func effort(of row: ModelPickerRow, draft: String?) -> String? {
        let wanted = draft ?? knownEffort
        if isGrouped, !row.isDefault {
            return ModelPickerCatalog.variant(of: row, effort: wanted)?.effort
        }
        return wanted.flatMap { fitting($0, row) }
    }

    /// The step beside the one that shows.
    func effort(of row: ModelPickerRow, draft: String?, movedBy offset: Int) -> String? {
        let steps = efforts(of: row)
        guard hasGauge(row) else { return draft }
        guard let shown = effort(of: row, draft: draft), let index = steps.firstIndex(of: shown)
        else { return steps.first }
        return steps[min(max(index + offset, 0), steps.count - 1)]
    }

    /// The speeds to choose from. Empty when there is no choice.
    func speeds(of row: ModelPickerRow) -> [CodexSpeed] {
        guard let speeds, !disabledRows.contains(row.id) else { return [] }
        let offered = speeds.speeds(for: row.variants.first?.id)
        return offered.count > 1 ? offered : []
    }

    /// The speed that shows for `row`.
    func speed(of row: ModelPickerRow, draft: CodexSpeed?) -> CodexSpeed {
        let wanted = draft ?? currentSpeed ?? .normal
        return speeds(of: row).contains(wanted) ? wanted : .normal
    }

    /// "2x speed, increased usage"
    func speedDetail(of row: ModelPickerRow, _ speed: CodexSpeed) -> String {
        speeds?.detail(of: speed == .normal ? .fast : speed, for: row.variants.first?.id)
            ?? "Increased usage"
    }

    /// What a choice of `row` means. Nil when it cannot be chosen. The current
    /// model can be chosen too: the user can have another one since the last
    /// answer.
    func choice(
        of row: ModelPickerRow, effort draft: String? = nil, speed: CodexSpeed? = nil,
        isPointer: Bool
    ) -> ModelPickerChoice? {
        guard !disabledRows.contains(row.id) else { return nil }
        let speed = speed.flatMap { speeds(of: row).contains($0) ? $0 : nil }
        let isOnlySetting = (draft != nil || speed != nil) && row.contains(currentModel)
        if row.isDefault {
            return ModelPickerChoice(
                model: isOnlySetting ? .unchanged : .programDefault, effort: draft,
                speed: speed, isPointer: isPointer)
        }
        if isGrouped {
            return ModelPickerCatalog.variant(of: row, effort: draft ?? knownEffort).map {
                ModelPickerChoice(model: .id($0.id), isPointer: isPointer)
            }
        }
        // A model that does not have the effort of now gets the nearest one.
        let fitted = (draft ?? knownEffort).flatMap { fitting($0, row) }
        let draft = draft == nil && fitted == knownEffort ? nil : fitted ?? draft
        if isOnlySetting {
            return ModelPickerChoice(
                model: .unchanged, effort: draft, speed: speed, isPointer: isPointer)
        }
        return row.variants.first.map {
            ModelPickerChoice(
                model: .id($0.id), effort: draft, speed: speed, isPointer: isPointer)
        }
    }
}
