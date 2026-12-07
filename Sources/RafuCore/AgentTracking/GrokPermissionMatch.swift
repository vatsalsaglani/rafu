import Foundation

/// One Grok Build question that Up next may answer: the terminal status, the
/// hook event and the screen agree. Pure.
///
/// | Screen | Match |
/// |---|---|
/// | Command dialog | status message = hook `description` = dialog title; the shown command = hook `command`; allow-once row "Yes, proceed" |
/// | Whole-file write dialog | status message = title = "Allow Edit to <hook file_path>?"; no command rows; allow-once row "Yes" |
/// | Question card, one single-choice question | status `kind=question`, message = the prompt (or the title); card title = the prompt (or the title); card labels = hook labels, in order |
///
/// Every other prompt (a tool server tool, another edit tool, more
/// questions, a plan, a form, folder trust) has no match: Up next shows a
/// notice with "Open terminal".
///
/// A match keeps the digits it read, but the coordinator reads the screen
/// again before the key and takes the digit from that fresh read: the
/// digit of an option differs in each dialog.
public nonisolated struct GrokPermissionMatch: Equatable, Sendable {
    /// What the question is about. The texts come from the hook, never from
    /// the screen.
    public enum Subject: Equatable, Sendable {
        case command(command: String, description: String)
        case fileWrite(path: String)
        /// One single-choice question: its hook id and its labels in order.
        case question(id: String, labels: [String])
    }

    public let subject: Subject
    /// The allow-once digit (a permission dialog).
    public let allowDigit: Int?
    /// The deny digit (a permission dialog). Deny also ends Grok's turn.
    public let denyDigit: Int?
    /// The digit of each label (a question card).
    public let choiceDigits: [String: Int]

    /// The title prefix and suffix of the whole-file write dialog.
    public static let editTitleHead = "Allow Edit to "
    public static let editTitleTail = "?"

    /// The digit for `decision`: allow once for `.accept`, deny for
    /// `.cancel` (the row says "Deny and stop"), the label's row for a
    /// one-label answer of the question. `nil` for every other decision:
    /// the remember, never, session and always-approve rows are never
    /// pressed.
    public func digit(for decision: CanvasAgentRequestDecision) -> Int? {
        switch (subject, decision) {
        case (.command, .accept), (.fileWrite, .accept): return allowDigit
        case (.command, .cancel), (.fileWrite, .cancel): return denyDigit
        case (.question(let id, _), .answers(let answers)):
            guard answers.count == 1, let answer = answers[id], answer.text == nil,
                answer.labels.count == 1
            else { return nil }
            return choiceDigits[answer.labels[0]]
        default: return nil
        }
    }

    /// The match, or `nil` unless the status, the hook event and `screen`
    /// (the full viewport) agree exactly. See the type's table.
    public static func match(
        status: AntigravityTerminalStatus, event: AgentHookEvent, screen: [String]?
    ) -> GrokPermissionMatch? {
        guard status.app == .grok, status.state == .blocked, status.messageIsExact,
            let message = status.message, event.provider == .grok,
            event.hookEventName == AgentHookGrokInput.answerEventName,
            let toolName = event.toolName, let summary = event.requestSummary,
            summary.isComplete, let screen
        else { return nil }
        switch status.kind {
        case .permission:
            return permission(
                message: message, toolName: toolName, summary: summary, screen: screen)
        case .question:
            return question(message: message, toolName: toolName, summary: summary, screen: screen)
        default:
            return nil
        }
    }

    private static func permission(
        message: String, toolName: String, summary: AgentPermissionRequestSummary,
        screen: [String]
    ) -> GrokPermissionMatch? {
        guard let dialog = GrokPermissionDialog.read(screen), dialog.title == message,
            let allow = dialog.row(.allowOnce), let deny = dialog.row(.deny),
            let allowDigit = allow.digit, let denyDigit = deny.digit
        else { return nil }
        let subject: Subject
        switch (toolName, summary.classification) {
        case (AgentPermissionRequestSummary.grokCommandToolName, .command):
            guard let command = summary.command, let description = summary.description,
                description == message, dialog.shownCommand == command,
                allow.text == GrokPermissionDialog.allowOnceCommandText
            else { return nil }
            subject = .command(command: command, description: description)
        case (AgentPermissionRequestSummary.grokWriteToolName, .fileChange):
            guard summary.fileChanges.count == 1, let path = summary.filePath,
                message == editTitleHead + path + editTitleTail, dialog.commandRows.isEmpty,
                allow.text == GrokPermissionDialog.allowOnceText
            else { return nil }
            subject = .fileWrite(path: path)
        default:
            return nil
        }
        return GrokPermissionMatch(
            subject: subject, allowDigit: allowDigit, denyDigit: denyDigit, choiceDigits: [:])
    }

    private static func question(
        message: String, toolName: String, summary: AgentPermissionRequestSummary,
        screen: [String]
    ) -> GrokPermissionMatch? {
        guard toolName == AgentPermissionRequestSummary.grokQuestionToolName,
            summary.classification == .questions, summary.questions.count == 1
        else { return nil }
        let question = summary.questions[0]
        guard !question.terminalOnly, !question.allowsMultiple, !question.allowsFreeText,
            let card = GrokQuestionCard.read(screen)
        else { return nil }
        // The prompt, or the card's title: the capture showed one text for both.
        let names = Set([question.text, question.header].filter { !$0.isEmpty })
        let labels = question.choices.map(\.label)
        guard names.contains(message), names.contains(card.title),
            card.choices.map(\.label) == labels
        else { return nil }
        return GrokPermissionMatch(
            subject: .question(id: question.id, labels: labels), allowDigit: nil,
            denyDigit: nil,
            choiceDigits: Dictionary(
                uniqueKeysWithValues: card.choices.map { ($0.label, $0.digit) }))
    }
}
