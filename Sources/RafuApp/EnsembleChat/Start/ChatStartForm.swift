import Foundation
import RafuCore

/// The values of the start form, and the check that makes a start from them.
nonisolated struct ChatStartForm: Equatable, Sendable {
    private(set) var cli: ConductorCLIID = .claudeCode
    /// The account, as an entry id. Nil: the first account that can start.
    var entryID: String?
    /// Nil: the program decides.
    var model: String?
    var effort: String?
    /// Codex only.
    var speed: CodexSpeed?
    var instruction = ""

    enum Refusal: Error, Equatable, Sendable {
        case notReady(String)
        case tooLong
        case startsWithHyphen
        case notAccepted

        var message: String {
            switch self {
            case .notReady(let help): help
            case .tooLong:
                "The first instruction is too long for one line. Put the details in a file, and name the file here."
            case .startsWithHyphen: "The first instruction cannot start with a hyphen."
            case .notAccepted: "The program cannot start with these values."
            }
        }
    }

    /// Models and efforts belong to one program, so a new program clears them.
    mutating func select(_ cli: ConductorCLIID) {
        guard cli != self.cli else { return }
        self.cli = cli
        entryID = nil
        model = nil
        effort = nil
        speed = nil
    }

    /// What the picker shows. Its first row leaves the model to the program.
    func pickerValues(models: [ConductorModelChoice], speeds: CodexSpeedCatalog = .empty)
        -> ModelPickerValues
    {
        let models = models.filter { CanvasAgentConfigurePlan.isValidModel($0.id) }
        let rows = ModelPickerCatalog.adding(
            model, named: model ?? "", to: ModelPickerCatalog.rows(models, for: cli), cli: cli,
            note: "Not in the list")
        return ModelPickerValues(
            rows: [.programDefault("Default model")] + rows, currentModel: model,
            currentEffort: effort, efforts: Self.efforts(for: cli),
            isGrouped: cli == .antigravity, speeds: cli == .codex ? speeds : nil,
            currentSpeed: speed)
    }

    /// "Sonnet · High"
    func pickerTitle(_ values: ModelPickerValues) -> String {
        if let model {
            return ModelPickerCatalog.title(of: model, effort: effort, in: values.rows) ?? model
        }
        return ["Default model", effort.map(Self.effortName)].compactMap(\.self)
            .joined(separator: " · ")
    }

    mutating func choose(_ choice: ModelPickerChoice, speeds: CodexSpeedCatalog = .empty) {
        switch choice.model {
        case .unchanged: break
        case .programDefault: model = nil
        case .id(let id):
            model = id
            // The id of an Antigravity model has the effort.
            if cli == .antigravity { effort = nil }
        }
        if let new = choice.effort { effort = new }
        if let new = choice.speed { speed = new }
        if let speed, speeds.refusal(of: speed, for: model) != nil { self.speed = nil }
    }

    func entry(in programs: [ChatStartProgram]) -> CanvasAgentStartCatalog.Entry? {
        let entries = programs.first { $0.cli == cli }?.entries ?? []
        guard let entryID else { return entries.first(where: \.isEnabled) }
        return entries.first { $0.id == entryID }
    }

    /// Reads the readiness from `programs`, so give it a fresh list.
    func launch(in programs: [ChatStartProgram]) throws(Refusal) -> ChatStartLaunch {
        let program = programs.first { $0.cli == cli }
        if case .blocked(_, let help) = program?.state { throw .notReady(help) }
        guard program?.isReady == true else {
            throw .notReady("Rafu still checks the programs. Try again in a moment.")
        }
        guard let entry = entry(in: programs), entry.isEnabled else {
            throw .notReady("This account cannot start. Sign in from the Agents pane first.")
        }
        return ChatStartLaunch(entry: entry, line: try line(), instruction: trimmedInstruction)
    }

    private var trimmedInstruction: String {
        instruction.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The shell line. The instruction is a quoted argument of the program,
    /// not a second line: a second line could go to the shell or to a sign-in
    /// or folder question, because the program needs time to start.
    private func line() throws(Refusal) -> String {
        let text = trimmedInstruction
        guard text.utf8.count <= CanvasAgentToolCall.maximumCommandArgumentBytes else {
            throw .tooLong
        }
        guard !text.hasPrefix("-") else { throw .startsWithHyphen }
        // `claude update` is a command of the program, `claude 'update '` is a
        // prompt. So one word gets a space at its end. Antigravity takes the
        // text after a flag, so it has no such words.
        let isOneWord = !text.contains(where: \.isWhitespace)
        guard
            var argv = CanvasAgentStartLine.argv(
                agent: CanvasAgentStartLine.agentName(cli), prompt: text.isEmpty ? nil : text,
                model: model, effort: effort, speed: speed)
        else { throw .notAccepted }
        // The space goes on here: `argv(agent:)` trims the prompt.
        if !text.isEmpty, isOneWord, cli != .antigravity { argv[argv.count - 1] += " " }
        switch CanvasAgentShell.refusal(for: argv) {
        case .argumentTooLong, .lineTooLong: throw .tooLong
        case .some: throw .notAccepted
        case nil: break
        }
        guard let line = CanvasAgentShell.commandLine(argv) else { throw .notAccepted }
        return line
    }

    /// The efforts that `cli` takes at a start.
    static func efforts(for cli: ConductorCLIID) -> [String] {
        CanvasAgentLaunch.launchEfforts(CanvasAgentStartLine.agentName(cli)) ?? []
    }

    /// "Extra high" for `xhigh`.
    static func effortName(_ effort: String) -> String {
        effort == "xhigh" ? "Extra high" : effort.capitalized
    }
}

/// A checked start.
nonisolated struct ChatStartLaunch: Equatable, Sendable {
    let entry: CanvasAgentStartCatalog.Entry
    let line: String
    /// The text of the user that `line` contains. Empty when there is none.
    let instruction: String
}
