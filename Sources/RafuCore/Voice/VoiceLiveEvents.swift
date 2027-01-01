import Foundation

/// One message Rafu sends on the GPT-Live socket. Every message carries
/// `type` and a fresh `event_id` (Phase 0 report, section 1).
public nonisolated enum VoiceLiveClientEvent: Equatable, Sendable {
    case sessionStart(VoiceSessionConfig)
    /// 20 ms of 24 kHz mono PCM16 little-endian (960 bytes).
    case inputAudioAppend(Data)
    case inputAudioMute
    case inputAudioUnmute
    /// Replaces the whole `delegation` object; a partial patch is refused.
    case sessionUpdate(VoiceDelegationConfig)
    /// `session.instructions.append`. The server needs the key `delegation_id`
    /// also here; Rafu sends null.
    case instructionsAppend(String)
    /// `session.commentary.append`. The key `delegation_id` is required and can
    /// be null: without the key the server answers `missing_required_parameter`
    /// (2026-12-30). With Responses delegation it refuses an ID, so give nil.
    case commentaryAppend(delegationID: String?, String)
    case responseItemCreateFunctionOutput(callID: String, output: String)
    /// Mandatory after a `function_call_output` (Phase 0).
    case responseCreate
    case sessionClose

    public var type: String {
        switch self {
        case .sessionStart: "session.start"
        case .inputAudioAppend: "session.input_audio.append"
        case .inputAudioMute: "session.input_audio.mute"
        case .inputAudioUnmute: "session.input_audio.unmute"
        case .sessionUpdate: "session.update"
        case .instructionsAppend: "session.instructions.append"
        case .commentaryAppend: "session.commentary.append"
        case .responseItemCreateFunctionOutput: "response.item.create"
        case .responseCreate: "response.create"
        case .sessionClose: "session.close"
        }
    }

    /// A fresh `evt_` id, like the spike's.
    public static func newEventID() -> String {
        "evt_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
    }

    /// The JSON text for the socket: sorted keys, no escaped slashes.
    public func json(eventID: String = VoiceLiveClientEvent.newEventID()) throws -> String {
        if case .inputAudioAppend(let pcm) = self {
            // The hot path, 50 times a second: the same shape the encoder
            // produces (base64 never needs JSON escaping), without it.
            return
                "{\"audio\":\"\(pcm.base64EncodedString())\",\"event_id\":\"\(eventID)\",\"type\":\"\(type)\"}"
        }
        return try VoiceWire.string(Envelope(event: self, eventID: eventID))
    }

    private struct Envelope: Encodable {
        let event: VoiceLiveClientEvent
        let eventID: String

        private enum Keys: String, CodingKey {
            case type, session, audio, content, item
            case eventID = "event_id"
            case delegationID = "delegation_id"
        }
        private enum ItemKeys: String, CodingKey {
            case type, output
            case callID = "call_id"
        }
        private struct Delegation: Encodable {
            let delegation: VoiceDelegationConfig
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: Keys.self)
            try container.encode(event.type, forKey: .type)
            try container.encode(eventID, forKey: .eventID)
            switch event {
            case .sessionStart(let config):
                try container.encode(config, forKey: .session)
            case .inputAudioAppend(let pcm):
                try container.encode(pcm.base64EncodedString(), forKey: .audio)
            case .sessionUpdate(let delegation):
                try container.encode(Delegation(delegation: delegation), forKey: .session)
            case .instructionsAppend(let text):
                try container.encodeNil(forKey: .delegationID)
                try container.encode(text, forKey: .content)
            case .commentaryAppend(let delegationID, let text):
                // Not `encodeIfPresent`: a missing key is an error of the server.
                try container.encode(delegationID, forKey: .delegationID)
                try container.encode(text, forKey: .content)
            case .responseItemCreateFunctionOutput(let callID, let output):
                var item = container.nestedContainer(keyedBy: ItemKeys.self, forKey: .item)
                try item.encode("function_call_output", forKey: .type)
                try item.encode(callID, forKey: .callID)
                try item.encode(output, forKey: .output)
            case .inputAudioMute, .inputAudioUnmute, .responseCreate, .sessionClose:
                break
            }
        }
    }
}

/// One message GPT-Live sends, reduced to what Rafu uses. Nested
/// `response.event`s other than a function call (added, argument deltas,
/// done) and a completed response are dropped, so reasoning blobs and config echoes never reach the
/// app (they decode to `.other`).
public nonisolated enum VoiceLiveServerEvent: Decodable, Equatable, Sendable {
    /// `model` is the live model that the server echoes, for the debug
    /// transcript. A missing or malformed echo is nil and never stops a start.
    case sessionStarted(id: String, expiresAt: Int?, model: String?)
    case outputAudioDelta(Data)
    /// A transcript fragment with the optional `start_ms` / `end_ms` the
    /// server sends; absent or malformed values decode to nil.
    case inputTranscriptDelta(String, startMS: Int?, endMS: Int?)
    case outputTranscriptDelta(String, startMS: Int?, endMS: Int?)
    case delegationCreated(id: String, target: String?)
    case functionCall(callID: String, name: String, argumentsJSON: String)
    /// `response.output_item.added` for a function call: the arguments follow
    /// as deltas (if the backend streams them) and then the finished call.
    /// `callID` may be absent at this point.
    case functionCallStarted(itemID: String, callID: String?, name: String)
    /// `response.function_call_arguments.delta`: a fragment of the arguments
    /// JSON text of the output item `itemID`. Unverified for GPT-Live.
    case functionCallArgumentsDelta(itemID: String, delta: String)
    case responseCompleted(inputTokens: Int?, outputTokens: Int?)
    case sessionUpdated
    case commentaryAppended
    case usageUpdated(seconds: Double, contextRatio: Double?)
    case sessionClosed(reason: String?, seconds: Int?)
    case error(code: String?, message: String?)
    /// The tokens of one text request. Only the local engine makes it; a
    /// message of GPT-Live never decodes to it. `input` includes `cached`.
    case tokenUsage(input: Int, cached: Int, written: Int = 0, output: Int, model: String)
    /// The local engine stopped its voice: sound that did not play yet goes.
    /// Never decoded from GPT-Live.
    case outputCleared
    /// The local engine is silent while it looks who talks: sound that did not
    /// play yet goes, and the reply is not over. Never decoded from GPT-Live.
    case outputHeld
    /// A short sound of the local engine in the wait for an answer. It is no
    /// reply, so the state of the session stays. Never decoded from GPT-Live.
    case outputFill(Data)
    /// Numbers of the local engine for the debug transcript, and no words.
    /// Never decoded from GPT-Live.
    case hearingFacts(VoiceHearingFacts)
    case other(String)

    private enum Keys: String, CodingKey {
        case type, session, delta, delegation, event, usage, reason, error
        case contextWindow = "context_window"
        case startMS = "start_ms"
        case endMS = "end_ms"
    }
    private struct Session: Decodable {
        let id: String?
        let expiresAt: FlexibleNumber?
        let model: String?
        private enum CodingKeys: String, CodingKey {
            case id, model
            case expiresAt = "expires_at"
        }
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decodeIfPresent(String.self, forKey: .id)
            expiresAt = try container.decodeIfPresent(FlexibleNumber.self, forKey: .expiresAt)
            model = try? container.decodeIfPresent(String.self, forKey: .model)
        }
    }
    private struct Delegation: Decodable {
        let id: String?
        let target: String?
    }
    private struct Usage: Decodable {
        let seconds: FlexibleNumber?
    }
    private struct ContextWindow: Decodable {
        let usageRatio: FlexibleNumber?
        private enum CodingKeys: String, CodingKey { case usageRatio = "usage_ratio" }
    }
    private struct ErrorBody: Decodable {
        let code: String?
        let message: String?
    }
    /// The nested Responses event. Only the fields Rafu reads.
    private struct NestedEvent: Decodable {
        let type: String?
        let item: Item?
        let response: Response?
        /// `response.function_call_arguments.delta` only.
        let itemID: String?
        let delta: String?

        private enum CodingKeys: String, CodingKey {
            case type, item, response, delta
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
            let usage: TokenUsage?
        }
        struct TokenUsage: Decodable {
            let inputTokens: Int?
            let outputTokens: Int?
            private enum CodingKeys: String, CodingKey {
                case inputTokens = "input_tokens"
                case outputTokens = "output_tokens"
            }
        }
    }

    /// A millisecond offset, whole or fractional; missing or bad becomes nil.
    private static func milliseconds(
        _ container: KeyedDecodingContainer<Keys>, _ key: Keys
    ) -> Int? {
        guard let number = try? container.decodeIfPresent(FlexibleNumber.self, forKey: key),
            number.value.isFinite, abs(number.value) < 1e12
        else { return nil }
        return Int(number.value)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        let type = try container.decode(String.self, forKey: .type)
        switch type {
        case "session.started":
            let session = try container.decodeIfPresent(Session.self, forKey: .session)
            self = .sessionStarted(
                id: session?.id ?? "", expiresAt: session?.expiresAt.map { Int($0.value) },
                model: session?.model)
        case "session.output_audio.delta":
            let text = try container.decode(String.self, forKey: .delta)
            self = .outputAudioDelta(Data(base64Encoded: text) ?? Data())
        case "session.input_transcript.delta":
            self = .inputTranscriptDelta(
                try container.decodeIfPresent(String.self, forKey: .delta) ?? "",
                startMS: Self.milliseconds(container, .startMS),
                endMS: Self.milliseconds(container, .endMS))
        case "session.output_transcript.delta":
            self = .outputTranscriptDelta(
                try container.decodeIfPresent(String.self, forKey: .delta) ?? "",
                startMS: Self.milliseconds(container, .startMS),
                endMS: Self.milliseconds(container, .endMS))
        case "session.delegation.created":
            let delegation = try container.decodeIfPresent(Delegation.self, forKey: .delegation)
            self = .delegationCreated(id: delegation?.id ?? "", target: delegation?.target)
        case "response.event":
            self = Self.nested(try container.decodeIfPresent(NestedEvent.self, forKey: .event))
        case "session.updated":
            self = .sessionUpdated
        case "session.commentary.appended":
            self = .commentaryAppended
        case "session.usage.updated":
            let usage = try container.decodeIfPresent(Usage.self, forKey: .usage)
            let window = try? container.decodeIfPresent(ContextWindow.self, forKey: .contextWindow)
            self = .usageUpdated(
                seconds: usage?.seconds?.value ?? 0, contextRatio: window?.usageRatio?.value)
        case "session.closed":
            let usage = try? container.decodeIfPresent(Usage.self, forKey: .usage)
            self = .sessionClosed(
                reason: try container.decodeIfPresent(String.self, forKey: .reason),
                seconds: usage?.seconds.map { Int($0.value) })
        case "error":
            let body = try? container.decodeIfPresent(ErrorBody.self, forKey: .error)
            self = .error(code: body?.code, message: body?.message)
        default:
            self = .other(type)
        }
    }

    private static func nested(_ event: NestedEvent?) -> VoiceLiveServerEvent {
        guard let event, let type = event.type else { return .other("response.event") }
        switch type {
        case "response.output_item.done":
            guard let item = event.item, item.type == "function_call", let callID = item.callID,
                let name = item.name
            else { return .other("response.event/\(type)") }
            return .functionCall(callID: callID, name: name, argumentsJSON: item.arguments ?? "{}")
        case "response.output_item.added":
            guard let item = event.item, item.type == "function_call", let itemID = item.id,
                let name = item.name
            else { return .other("response.event/\(type)") }
            return .functionCallStarted(itemID: itemID, callID: item.callID, name: name)
        case "response.function_call_arguments.delta":
            guard let itemID = event.itemID, let delta = event.delta else {
                return .other("response.event/\(type)")
            }
            return .functionCallArgumentsDelta(itemID: itemID, delta: delta)
        case "response.completed":
            return .responseCompleted(
                inputTokens: event.response?.usage?.inputTokens,
                outputTokens: event.response?.usage?.outputTokens)
        default:
            return .other("response.event/\(type)")
        }
    }

    /// A short name for diagnostics and the timeline. Never a payload.
    public var kind: String {
        switch self {
        case .sessionStarted: "session.started"
        case .outputAudioDelta: "session.output_audio.delta"
        case .inputTranscriptDelta: "session.input_transcript.delta"
        case .outputTranscriptDelta: "session.output_transcript.delta"
        case .delegationCreated: "session.delegation.created"
        case .functionCall: "function_call"
        case .functionCallStarted: "function_call.started"
        case .functionCallArgumentsDelta: "function_call.delta"
        case .responseCompleted: "response.completed"
        case .sessionUpdated: "session.updated"
        case .commentaryAppended: "session.commentary.appended"
        case .usageUpdated: "session.usage.updated"
        case .sessionClosed: "session.closed"
        case .error: "error"
        case .tokenUsage: "local.token_usage"
        case .outputCleared: "local.output_cleared"
        case .outputHeld: "local.output_held"
        case .outputFill: "local.output_fill"
        case .hearingFacts: "local.hearing_facts"
        case .other(let type): type
        }
    }

    /// Decodes one socket message; `nil` when it is not JSON with a `type`.
    public static func decode(_ text: String) -> VoiceLiveServerEvent? {
        try? JSONDecoder().decode(VoiceLiveServerEvent.self, from: Data(text.utf8))
    }
}

/// A number the server sends as an integer in one event and a float in
/// another (`usage.seconds`, Phase 0 section 5).
private nonisolated struct FlexibleNumber: Decodable {
    let value: Double

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let integer = try? container.decode(Int.self) {
            value = Double(integer)
        } else if let text = try? container.decode(String.self), let number = Double(text) {
            value = number
        } else {
            value = try container.decode(Double.self)
        }
    }
}
