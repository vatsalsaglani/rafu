import Foundation

/// The body of `POST /v1/responses` for the local engine. The engine makes one
/// at the session start and calls `body` for each request. The key is not here:
/// it goes only into the header, in the app.
///
/// The instructions and the tools are the same bytes for the whole session, so
/// OpenAI can use its cache. What changes is at the end of the input.
public nonisolated struct VoiceResponsesRequest: Sendable {
    public static let endpoint = "https://api.openai.com/v1/responses"
    /// 400 was enough for a table of 12 rows; a larger view needs more.
    public static let maximumOutputTokens = 4_000
    static let cacheKey = "rafu-voice"
    static let spokenStyle =
        "You are a voice assistant. Answer in one or two short spoken sentences, with no Markdown."
    /// See `VoiceTextNotes`.
    static let notes =
        "A text in square brackets at the start of a user message is a note from Rafu, not words "
        + "of the user. Follow it and never speak it. When it says that you were interrupted, do "
        + "not say the rest of the old answer, unless the user asks you to go on."
    static let maximumNames = 100
    static let maximumNameLength = 60

    public let model: String
    public let instructions: String
    private let tools: [Tool]

    /// From the `delegation` of `VoiceLiveClientEvent.sessionStart`.
    /// - Parameter soundEffects: the voice has the sounds of `VoiceSoundEffect`.
    ///   The same for the whole session, for the cache.
    public init(delegation: VoiceDelegationConfig, soundEffects: Bool = false) {
        model = delegation.model
        instructions =
            delegation.instructions + "\n" + Self.spokenStyle + "\n" + Self.notes
            + (soundEffects ? "\n" + VoiceSoundEffect.instruction : "")
        tools = delegation.tools.map(Tool.init)
    }

    /// `items` come from `VoiceTextTurnMachine.Effect.request`. `agentNames`
    /// are the agents on the visible Ensemble now.
    public func body(items: [VoiceTextItem], agentNames: [String]) throws -> Data {
        let last = items.lastIndex { if case .user = $0 { true } else { false } }
        let line = Self.namesLine(agentNames)
        let input = items.enumerated().map { index, item in
            if index == last, let line, case .user(let text) = item {
                return Item(item: .user(text + "\n" + line))
            }
            return Item(item: item)
        }
        return try VoiceWire.encoder().encode(
            Body(
                model: model, instructions: instructions, input: input, tools: tools,
                maxOutputTokens: Self.maximumOutputTokens, promptCacheKey: Self.cacheKey))
    }

    /// The recognition can write "Tara" for the agent Terra. The words of the
    /// user stay as they are; this line lets the model select the agent.
    /// PROVED with real requests to `gpt-6.1-terra` and all tools
    /// (2026-12-31, the decision record about a second voice engine with
    /// speech on the Mac, ADR 0083): exact names acted at once (6 of 6); a
    /// misheard title that sounds near a real one asked first (4 of 4);
    /// "anti gravity chase" acted on the right agent at once (2 of 2); and
    /// the bracket form of the hint list acted at once (14 of 14). The
    /// separator is "; " because a title can have a comma.
    static func namesLine(_ names: [String]) -> String? {
        var clean: [String] = []
        for name in names where clean.count < maximumNames {
            let name = CanvasAgentText.singleLine(name, limit: maximumNameLength)
                .trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, !clean.contains(name) { clean.append(name) }
        }
        guard !clean.isEmpty else { return nil }
        let list = clean.joined(separator: "; ")
        return "Heard by speech recognition, so a word can be wrong and only sound like the "
            + "right one, for example Tara for Terra. Agents on this board: \(list). When the "
            + "user says one of these names, act at once. When the words are not one of these "
            + "names, do not act on a guess: say the name that sounds nearest and ask for a yes "
            + "first."
    }

    private struct Body: Encodable {
        let model: String
        let instructions: String
        let input: [Item]
        let tools: [Tool]
        let reasoning = ["effort": "none"]
        let maxOutputTokens: Int
        let stream = true
        let store = false
        let promptCacheKey: String

        private enum CodingKeys: String, CodingKey {
            case model, instructions, input, tools, reasoning, stream, store
            case maxOutputTokens = "max_output_tokens"
            case promptCacheKey = "prompt_cache_key"
        }
    }

    private struct Tool: Encodable {
        let tool: VoiceFunctionTool

        init(_ tool: VoiceFunctionTool) { self.tool = tool }

        private enum CodingKeys: String, CodingKey { case strict }

        func encode(to encoder: any Encoder) throws {
            try tool.encode(to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(false, forKey: .strict)
        }
    }

    private struct Item: Encodable {
        let item: VoiceTextItem

        private enum CodingKeys: String, CodingKey {
            case type, role, content, name, arguments, output
            case callID = "call_id"
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            switch item {
            case .user(let text):
                try container.encode("user", forKey: .role)
                try container.encode(text, forKey: .content)
            case .assistant(let text):
                try container.encode("assistant", forKey: .role)
                try container.encode(text, forKey: .content)
            case .call(let callID, let name, let arguments):
                try container.encode("function_call", forKey: .type)
                try container.encode(callID, forKey: .callID)
                try container.encode(name, forKey: .name)
                try container.encode(arguments, forKey: .arguments)
            case .output(let callID, let output):
                try container.encode("function_call_output", forKey: .type)
                try container.encode(callID, forKey: .callID)
                try container.encode(output, forKey: .output)
            }
        }
    }
}
