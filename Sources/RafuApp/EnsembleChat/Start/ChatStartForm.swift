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
    var instruction = ""

    enum Refusal: Error, Equatable, Sendable {
        case notReady(String)
        case tooLong
        case startsWithHyphen
        case oneWord
        case notAccepted

        var message: String {
            switch self {
            case .notReady(let help): help
            case .tooLong:
                "The first instruction is too long for one line. Put the details in a file, and name the file here."
            case .startsWithHyphen: "The first instruction cannot start with a hyphen."
            case .oneWord:
                "Write more than one word. The program can read one word as a command."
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
        return ChatStartLaunch(entry: entry, line: try line())
    }

    /// The shell line. The instruction is a quoted argument of the program,
    /// not a second line: a second line could go to the shell or to a sign-in
    /// or folder question, because the program needs time to start.
    private func line() throws(Refusal) -> String {
        let text = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf8.count <= CanvasAgentToolCall.maximumCommandArgumentBytes else {
            throw .tooLong
        }
        guard !text.hasPrefix("-") else { throw .startsWithHyphen }
        // `claude update` is a command of the program. Antigravity takes the
        // text after a flag, so it has no such words.
        if !text.isEmpty, cli != .antigravity, !text.contains(where: \.isWhitespace) {
            throw .oneWord
        }
        guard
            let argv = CanvasAgentStartLine.argv(
                agent: CanvasAgentStartLine.agentName(cli), prompt: text.isEmpty ? nil : text,
                model: model, effort: effort)
        else { throw .notAccepted }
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
}
