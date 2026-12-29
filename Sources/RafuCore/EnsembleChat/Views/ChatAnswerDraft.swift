import Foundation

/// Why the answer of a form makes no draft. No case holds text of the form.
public enum ChatAnswerDraftError: Error, Equatable, Sendable {
    case badTitle, badFields, badLabel, badValue, controlCharacter, valueTooLarge, namesAgent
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
            "A value has an @name. An answer from a view never names an agent." + advice
        case .empty: "The form is empty."
        case .tooLarge: "The answer is too long for one message." + advice
        }
    }
}

/// Makes the text that a form of a rich view puts in the message field. Rafu
/// makes it, never the agent. It starts with a word of Rafu, so it is no
/// command of a program, and it names no agent, so it goes to the open agent.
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
            && label.utf8.count <= labelBytes && !ChatViewParser.hasForbiddenCharacter(label)
            && !ChatMentionNames.hasName(in: label)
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
            parts.append("\(ChatViewParser.trimmed(field.label)): \(value)")
        }
        guard !parts.isEmpty else { throw .empty }
        let text =
            "My answer to \"\(ChatViewParser.trimmed(title))\": \(parts.joined(separator: "; "))."
        // The whole text decides, because the whole text is what the chat reads.
        guard !ChatMentionNames.hasName(in: text) else { throw .namesAgent }
        guard text.utf8.count <= draftBytes else { throw .tooLarge }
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
                .map { ChatViewParser.trimmed(String(Substring($0))) }
                .filter { !$0.isEmpty }.joined(separator: " ")
            guard !text.isEmpty else { return nil }
            guard !ChatViewParser.hasForbiddenCharacter(text) else { throw .controlCharacter }
            guard text.utf8.count <= valueBytes else { throw .valueTooLarge }
            guard !ChatMentionNames.hasName(in: text) else { throw .namesAgent }
            // Rafu ends each value itself.
            let end = text.lastIndex { $0 != "." && $0 != ";" }
            return end.map { ChatViewParser.trimmed(String(text[...$0])) } ?? text
        }
    }
}
