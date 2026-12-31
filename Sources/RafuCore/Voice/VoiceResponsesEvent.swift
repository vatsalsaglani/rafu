import Foundation

/// The tokens of one response. `input` includes `cached` and `written`.
public nonisolated struct VoiceResponsesUsage: Equatable, Sendable {
    public var input: Int
    public var cached: Int
    /// OpenAI wrote these tokens to its cache for 30 minutes.
    public var written: Int
    public var output: Int
    public var model: String

    public init(input: Int, cached: Int, written: Int = 0, output: Int, model: String) {
        self.input = input
        self.cached = cached
        self.written = written
        self.output = output
        self.model = model
    }
}

/// One event of the streamed Responses API, reduced to what Rafu uses. The
/// HTTP client of the local engine gives each one to
/// `VoiceTextTurnMachine.Event.response`.
public nonisolated enum VoiceResponsesEvent: Equatable, Sendable {
    case textDelta(String)
    case callStarted(itemID: String, callID: String?, name: String)
    case callArgumentsDelta(itemID: String, delta: String)
    case call(callID: String, name: String, argumentsJSON: String)
    /// The last event of a response that ended by itself.
    case completed(VoiceResponsesUsage?)
    /// The last event of a response that stopped at a limit.
    case incomplete(VoiceResponsesUsage?)
    /// The last event when the request failed. The client also makes it, from
    /// an HTTP status or a `URLError`.
    case failed(VoiceEngineProblem)
    /// An event that Rafu does not use, by its type.
    case ignored(String)

    /// Nothing follows it.
    public var isLast: Bool {
        switch self {
        case .completed, .incomplete, .failed: true
        default: false
        }
    }
}

/// Decodes the bytes of a streamed response. The HTTP client makes one for each
/// request, calls `push` for each block of bytes, and `finish` when the stream
/// ends with no error. `response.incomplete`, `response.failed` and `error`
/// were never recorded from a real answer: only their type counts, and
/// `incomplete` reads the usage at the place that `completed` has it.
public nonisolated struct VoiceResponsesStreamDecoder: Sendable {
    static let maximumLineBytes = 1_024 * 1_024
    static let maximumBytes = 4 * 1_024 * 1_024

    private var line = Data()
    private var total = 0
    private var isOver = false

    public init() {}

    /// The events in the bytes. After the last event of a response it gives
    /// nothing more.
    public mutating func push(_ bytes: Data) -> [VoiceResponsesEvent] {
        var events: [VoiceResponsesEvent] = []
        var rest = bytes[...]
        while !isOver, !rest.isEmpty {
            let end = rest.firstIndex(of: 0x0A)
            let part = rest[..<(end ?? rest.endIndex)]
            total += part.count + 1
            guard line.count + part.count <= Self.maximumLineBytes, total <= Self.maximumBytes
            else { return events + [fail()] }
            line.append(part)
            guard let end else { break }
            rest = rest[rest.index(after: end)...]
            let event = Self.event(line: line)
            line.removeAll(keepingCapacity: true)
            guard let event else { continue }
            events.append(event)
            if event.isLast { isOver = true }
        }
        return events
    }

    /// The end of the bytes. An answer that broke off is a failure.
    public mutating func finish() -> VoiceResponsesEvent? {
        guard !isOver else { return nil }
        // A last line with no line end.
        if let event = push(Data([0x0A])).first(where: \.isLast) { return event }
        return fail()
    }

    private mutating func fail() -> VoiceResponsesEvent {
        isOver = true
        line = Data()
        return .failed(.serverError)
    }

    /// OpenAI puts one whole JSON object with its `type` in each `data:` line,
    /// so the `event:` lines and the empty lines say nothing new.
    private static func event(line: Data) -> VoiceResponsesEvent? {
        let prefix = Data("data:".utf8)
        guard line.starts(with: prefix) else { return nil }
        guard let wire = try? JSONDecoder().decode(Wire.self, from: line.dropFirst(prefix.count))
        else { return nil }
        return wire.event
    }

    private struct Wire: Decodable {
        let type: String
        let delta: String?
        let itemID: String?
        let item: Item?
        let response: Response?

        private enum CodingKeys: String, CodingKey {
            case type, delta, item, response
            case itemID = "item_id"
        }

        struct Item: Decodable {
            let id: String?
            let type: String?
            let name: String?
            let callID: String?
            let arguments: String?

            private enum CodingKeys: String, CodingKey {
                case id, type, name, arguments
                case callID = "call_id"
            }
        }

        struct Response: Decodable {
            let model: String?
            let usage: Usage?
        }

        struct Usage: Decodable {
            let inputTokens: Int?
            let outputTokens: Int?
            let details: Details?

            private enum CodingKeys: String, CodingKey {
                case inputTokens = "input_tokens"
                case outputTokens = "output_tokens"
                case details = "input_tokens_details"
            }

            struct Details: Decodable {
                let cachedTokens: Int?
                let writtenTokens: Int?
                private enum CodingKeys: String, CodingKey {
                    case cachedTokens = "cached_tokens"
                    case writtenTokens = "cache_write_tokens"
                }
            }
        }

        private var usage: VoiceResponsesUsage? {
            guard let usage = response?.usage else { return nil }
            return VoiceResponsesUsage(
                input: usage.inputTokens ?? 0, cached: usage.details?.cachedTokens ?? 0,
                written: usage.details?.writtenTokens ?? 0,
                output: usage.outputTokens ?? 0, model: response?.model ?? "")
        }

        var event: VoiceResponsesEvent {
            switch type {
            case "response.output_text.delta":
                return .textDelta(delta ?? "")
            case "response.output_item.added":
                guard let item, item.type == "function_call", let id = item.id, let name = item.name
                else { return .ignored(type) }
                return .callStarted(itemID: id, callID: item.callID, name: name)
            case "response.function_call_arguments.delta":
                guard let itemID, let delta else { return .ignored(type) }
                return .callArgumentsDelta(itemID: itemID, delta: delta)
            case "response.output_item.done":
                guard let item, item.type == "function_call", let callID = item.callID,
                    let name = item.name
                else { return .ignored(type) }
                return .call(callID: callID, name: name, argumentsJSON: item.arguments ?? "{}")
            case "response.completed": return .completed(usage)
            case "response.incomplete": return .incomplete(usage)
            case "response.failed", "error": return .failed(.serverError)
            default: return .ignored(type)
            }
        }
    }
}
