import Foundation

/// The voice tools for the message field of an Ensemble. A spoken message for an
/// agent goes into the field, where the user reads it; a second tool sends it
/// after the user said so. No reply holds a text of the user. The runner is
/// `VoiceToolExecutor.runChatTool`.
public nonisolated enum VoiceChatTools {
    public static let writeName = "chat_draft_write"
    public static let clearName = "chat_draft_clear"
    public static let sendName = "chat_draft_send"

    public static let textLimit = 2_000
    /// The field holds one message, and the others wait above it.
    public static let positions = 1...3

    public static let area = VoiceToolArea(
        id: "chat",
        tools: [
            VoiceToolSchema.tool(
                writeName,
                "Write a message for an agent in the message field of the Ensemble. The user "
                    + "reads it there; it is not sent. Use it each time the user wants to tell an "
                    + "agent something, and again to change a message that you wrote. Write the "
                    + "clean request, not the spoken words. It never changes text of the user: "
                    + "the message then waits above the field (placed: waiting).",
                [
                    "text": VoiceToolSchema.property(
                        "string", "The whole message as one line, at most 2,000 characters."),
                    "to": VoiceToolSchema.property(
                        "string",
                        "The agent: its name, or its node id. Leave it out for the agent that the "
                            + "field shows."),
                    "mode": VoiceToolSchema.property(
                        "string", "replace (the default) or append to the message you wrote.",
                        ["enum": ["replace", "append"]]),
                    "position": VoiceToolSchema.property(
                        "integer",
                        "1 for the message in the field. For one sentence with messages for more "
                            + "agents, 2 and 3 wait above it.",
                        ["minimum": 1, "maximum": 3]),
                ], required: ["text"]),
            VoiceToolSchema.tool(
                clearName,
                "Remove the messages that you wrote and that are not sent. It never removes text "
                    + "that the user typed."),
            VoiceToolSchema.tool(
                sendName,
                "Send the message that you wrote and that is in the field. Call it only when the "
                    + "user said to send after the message was there, never in the turn that "
                    + "wrote it. The user has 1.5 seconds to stop it.",
                [
                    "all": VoiceToolSchema.property(
                        "boolean", "Also send the messages at position 2 and 3, one by one.")
                ]),
        ],
        risks: [writeName: .edit, clearName: .edit, sendName: .sensitive],
        personaRules: """
            Messages for agents: "tell Claude to …" and "ask Codex …" mean chat_draft_write, not \
            terminal_send. The message goes to the message field, and the user reads it there. \
            Never call chat_draft_send in the same turn as chat_draft_write; wait until the user \
            says to send. After a write, say in one short sentence which agent gets it and that \
            it waits. On "ambiguous", say the names and ask which one, then write again with that \
            node_id. When placed is "waiting", say that the message waits above the text of the \
            user. On "user_edited", ask before you do anything. You cannot read text that the \
            user typed: say so when the user asks you to change it.
            """)
}

/// One checked `chat_draft_write` call.
public nonisolated struct VoiceChatDraftRequest: Equatable, Sendable {
    public enum Mode: String, Sendable { case replace, append }

    public let text: String
    /// Nil for the agent that the field shows.
    public let to: String?
    public let mode: Mode
    public let position: Int

    public struct Refusal: Error, Equatable, Sendable {
        public let code: String
        public let message: String
    }

    public init(arguments: [String: Any]) throws(Refusal) {
        guard let raw = arguments["text"] as? String else {
            throw Self.invalid("text must be a string.")
        }
        text = try Self.clean(raw)
        let to = (arguments["to"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.to = to?.isEmpty == false ? to : nil
        switch arguments["mode"] {
        case nil, is NSNull: mode = .replace
        case let word as String:
            guard let mode = word.isEmpty ? .replace : Mode(rawValue: word) else {
                throw Self.invalid("mode must be replace or append.")
            }
            self.mode = mode
        default: throw Self.invalid("mode must be replace or append.")
        }
        switch arguments["position"] {
        case nil, is NSNull: position = 1
        case let number as NSNumber:
            guard VoiceChatTools.positions.contains(number.intValue),
                number.doubleValue == Double(number.intValue)
            else { throw Self.invalid("position must be 1, 2 or 3.") }
            position = number.intValue
        default: throw Self.invalid("position must be 1, 2 or 3.")
        }
    }

    /// One line, with nothing in it that the user cannot see in the field.
    static func clean(_ raw: String) throws(Refusal) -> String {
        let text = raw.split(whereSeparator: { $0.isNewline || $0 == "\t" })
            .joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { throw invalid("text is empty.") }
        guard text.count <= VoiceChatTools.textLimit,
            text.unicodeScalars.count <= VoiceChatTools.textLimit * 4
        else {
            throw Refusal(
                code: "too_long",
                message: "The message is longer than 2,000 characters. Make it shorter.")
        }
        guard !text.unicodeScalars.contains(where: isHidden) else {
            throw invalid("text has control characters.")
        }
        // At the prompt of Claude Code this starts a shell command.
        guard !text.hasPrefix("!") else { throw invalid("text may not start with \"!\".") }
        guard text.range(of: #"\[(Image|File) \d+\]"#, options: .regularExpression) == nil else {
            throw invalid("text may not name a picture or a file by its tag. Say it in words.")
        }
        return text
    }

    /// Control characters, and the marks that change the order of a text or do
    /// not show: the user would send something else than what he reads.
    private static func isHidden(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x200B, 0x200E, 0x200F, 0x202A...0x202E, 0x2060...0x206F, 0xFEFF, 0xE0000...0xE007F:
            true
        default: scalar.properties.generalCategory == .control
        }
    }

    private static func invalid(_ message: String) -> Refusal {
        Refusal(code: "invalid_arguments", message: message)
    }
}
