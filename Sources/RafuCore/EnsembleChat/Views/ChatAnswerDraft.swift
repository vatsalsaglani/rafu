import Foundation

/// Why the answer of a form makes no draft. No case holds text of the form.
public enum ChatAnswerDraftError: Error, Equatable, Sendable {
    case badTitle, badFields, badLabel, badValue, controlCharacter, valueTooLarge, namesAgent
    case namesFile
    case empty, tooLarge

    /// The notice for the user.
    public var message: String {
        let advice = " Type your answer in the message field."
        return switch self {
        case .badTitle: "The title of the view is not permitted in an answer." + advice
        case .badFields: "The form names no field, or too many." + advice
        case .badLabel: "The form has a label that is not permitted." + advice
        case .badValue: "A value is not text, a number, or yes or no." + advice
        case .controlCharacter: "A value has a control character." + advice
        case .valueTooLarge:
            "A value is longer than \(ChatAnswerDraft.valueBytes) bytes." + advice
        case .namesAgent:
            "This answer has an @name. An answer from a view never names an agent." + advice
        case .namesFile:
            "This answer has an @ before a path. An answer from a view never attaches a file."
                + advice
        case .empty: "The form is empty."
        case .tooLarge: "The answer is too long for one message." + advice
        }
    }
}

/// Makes the text that an answer in a view puts in the message field: a choice,
/// a form of a rich view, or the number of a sound. Rafu makes it, never the agent. It starts with a
/// word of Rafu, so it is no command of a program. It names no agent and no
/// file, so it goes to the agent that asked, and it attaches nothing.
public enum ChatAnswerDraft {
    public static let fieldCount = 1...8
    public static let labelBytes = 60
    public static let valueBytes = 200
    public static let draftBytes = 1_024

    public enum Value: Equatable, Sendable {
        case text(String)
        case number(Double)
        case yesNo(Bool)
    }

    public struct Field: Equatable, Sendable {
        public let label: String
        /// Nil when the user gave no value. The answer leaves the field out.
        public let value: Value?

        public init(label: String, value: Value?) {
            self.label = label
            self.value = value
        }
    }

    /// The rule for a label. The tool call must use it too.
    public static func isValidLabel(_ label: String) -> Bool {
        !label.unicodeScalars.allSatisfy(\.properties.isWhitespace)
            && label.utf8.count <= labelBytes && !ChatViewText.hasForbiddenCharacter(label)
            && !ChatMentionNames.hasName(in: label)
            && !ChatMentionNames.hasFilePath(in: label)
    }

    /// `For "Which look?" I choose b: Quiet card.`
    public static func text(question: String, answer: ChatViewBlock.Answer)
        throws(ChatAnswerDraftError) -> String
    {
        let label = ChatViewText.trimmed(answer.label)
        let end = label.last == "." ? "" : "."
        let text =
            "For \"\(ChatViewText.trimmed(question))\" I choose \(answer.id): \(label)\(end)"
        try check(text)
        return text
    }

    /// `Number 3 (cedar.wav)`. Only `Number 3` when the name of the file breaks a rule:
    /// an agent chose that name, and it must not name another agent or a file.
    public static func soundText(number: Int, name: String) -> String {
        let short = "Number \(max(number, 1))"
        let text = "\(short) (\(ChatViewText.trimmed(name)))"
        return (try? check(text)) == nil ? short : text
    }

    /// The rules for the whole text. The message field uses them too, so no
    /// other text can get there as an answer.
    public static func check(_ text: String) throws(ChatAnswerDraftError) {
        guard
            ["For \"", "My answer to \""].contains(where: text.hasPrefix)
                || text.wholeMatch(of: /Number [1-9][0-9]{0,3}( \(.+\))?/) != nil
        else {
            throw .badTitle
        }
        guard !ChatViewText.hasForbiddenCharacter(text) else { throw .controlCharacter }
        // The whole text decides, because the whole text is what the chat reads.
        guard !ChatMentionNames.hasName(in: text) else { throw .namesAgent }
        guard !ChatMentionNames.hasFilePath(in: text) else { throw .namesFile }
        guard text.utf8.count <= draftBytes else { throw .tooLarge }
    }

    /// The answer of `block` that a message of the user has: the id of the first
    /// one whose text is in `message`. The user can write more around it. Nil
    /// when the user changed the text of the answer.
    ///
    /// The white space does not count: Rafu types a message as one line.
    public static func answer(in message: String, to block: ChatViewBlock) -> String? {
        guard case .choice(let answers) = block.content, let question = block.title else {
            return nil
        }
        let message = ChatPendingReconciler.normalized(message)
        return answers.first {
            guard let text = try? text(question: question, answer: $0) else { return false }
            return message.contains(ChatPendingReconciler.normalized(text))
        }?.id
    }

    /// The fixed start of the answer to a form: `My answer to "Release":`.
    static func formStart(_ title: String) -> String {
        "My answer to \"\(ChatViewText.trimmed(title))\":"
    }

    /// The views whose form a message of the user answers. Rafu does not save the
    /// values of a form, so the fixed start with the title is the proof, also
    /// after a restart.
    ///
    /// The title is all that a message has, so for each title only the last view
    /// with it gets the answer.
    ///
    /// - Parameter views: The titles of the views in the replies before the
    ///   message, the oldest first.
    public static func answeredViews(
        in message: String, among views: [(name: ChatViewName, title: String)]
    ) -> Set<ChatViewName> {
        // One search is all that a message costs which answers no form.
        guard !views.isEmpty, message.contains("answer") else { return [] }
        let message = ChatPendingReconciler.normalized(message)
        var titles: Set<String> = []
        var answered: Set<ChatViewName> = []
        for (name, title) in views.reversed() {
            let start = ChatPendingReconciler.normalized(formStart(title))
            guard titles.insert(start).inserted, message.contains(start) else { continue }
            answered.insert(name)
        }
        return answered
    }

    /// `My answer to "Release": Channel: Beta; Notify: yes.`
    public static func text(title: String, fields: [Field]) throws(ChatAnswerDraftError)
        -> String
    {
        guard ChatViewEnvelope.titleProblem(title) == nil else { throw .badTitle }
        guard fieldCount.contains(fields.count) else { throw .badFields }
        guard fields.allSatisfy({ isValidLabel($0.label) }) else { throw .badLabel }
        var parts: [String] = []
        for field in fields {
            guard let value = try field.value.map(line) ?? nil else { continue }
            parts.append("\(ChatViewText.trimmed(field.label)): \(value)")
        }
        guard !parts.isEmpty else { throw .empty }
        let text = "\(formStart(title)) \(parts.joined(separator: "; "))."
        try check(text)
        return text
    }

    /// The value as one line. Nil when it is empty.
    private static func line(_ value: Value) throws(ChatAnswerDraftError) -> String? {
        switch value {
        case .yesNo(let isYes): return isYes ? "yes" : "no"
        case .number(let number):
            guard number.isFinite else { throw .badValue }
            // 3 and not 3.0. A `Double` holds each integer below 2^53 exactly.
            return abs(number) < 9_007_199_254_740_992 && number == number.rounded()
                ? String(Int64(number)) : String(number)
        case .text(let raw):
            let breaks: Set<Unicode.Scalar> = ["\n", "\r", "\t"]
            let text = raw.unicodeScalars.split(whereSeparator: breaks.contains)
                .map { ChatViewText.trimmed(String(Substring($0))) }
                .filter { !$0.isEmpty }.joined(separator: " ")
            guard !text.isEmpty else { return nil }
            guard !ChatViewText.hasForbiddenCharacter(text) else { throw .controlCharacter }
            guard text.utf8.count <= valueBytes else { throw .valueTooLarge }
            guard !ChatMentionNames.hasName(in: text) else { throw .namesAgent }
            guard !ChatMentionNames.hasFilePath(in: text) else { throw .namesFile }
            // Rafu ends each value itself.
            let end = text.lastIndex { $0 != "." && $0 != ";" }
            return end.map { ChatViewText.trimmed(String(text[...$0])) } ?? text
        }
    }
}
