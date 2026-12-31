import Foundation

/// What went wrong in the local engine. The raw value is the `code` of
/// `VoiceLiveServerEvent.error`, and `words` is the text that the user reads.
/// `VoiceSession` shows it. It never holds a text of the server: the answer to
/// a wrong key repeats a part of the key.
public nonisolated enum VoiceEngineProblem: String, CaseIterable, Error, Equatable, Sendable {
    case offline
    case timeout
    case keyRefused = "key_refused"
    case modelNotFound = "model_not_found"
    case rateLimited = "rate_limited"
    case serverError = "server_error"
    /// The answer stopped at a limit of its length.
    case answerCut = "answer_cut"
    /// The key was held, and the recognition gave no word.
    case noWords = "no_words"
    /// A Confirm card waits, and the words were neither yes nor no.
    case answerCard = "answer_card"

    public var words: String {
        switch self {
        case .offline: "No connection to OpenAI. Try again when the Mac is online."
        case .timeout: "OpenAI did not answer in time. Say it again."
        case .keyRefused: "OpenAI refused the key. See Settings ▸ Providers & keys."
        case .modelNotFound: "Your OpenAI key cannot use the voice model."
        case .rateLimited: "OpenAI accepts no more requests now. Wait, then say it again."
        case .serverError: "OpenAI had an error. Say it again."
        case .answerCut: "The answer was too long, so OpenAI cut it."
        case .noWords: "Rafu heard no words. Hold ⌃⌥Space while you talk."
        case .answerCard: "Say yes or no, or click the card."
        }
    }

    /// Another request cannot work until the user changes something.
    public var closesSession: Bool { self == .keyRefused }

    /// False for a tip: nothing failed.
    public var isFailure: Bool { self != .noWords && self != .answerCard }

    /// From the HTTP status and the `error.code` of the body. HTTP 401 and 404
    /// are from real answers (2026-12-31). For 429 and 5xx only the status
    /// counts, because no real body was recorded.
    public init(status: Int, body: Data) {
        let code = (try? JSONDecoder().decode(Body.self, from: body))?.error?.code
        switch (status, code) {
        case (_, "invalid_api_key"), (401, _), (403, _): self = .keyRefused
        case (_, "model_not_found"), (404, _): self = .modelNotFound
        case (408, _): self = .timeout
        case (429, _): self = .rateLimited
        default: self = .serverError
        }
    }

    /// From a request that got no HTTP answer.
    public init(transport code: URLError.Code) {
        switch code {
        case .timedOut: self = .timeout
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
            .cannotConnectToHost, .dnsLookupFailed, .dataNotAllowed,
            .internationalRoamingOff:
            self = .offline
        default: self = .serverError
        }
    }

    /// Only the code. The message is not read at all.
    private struct Body: Decodable {
        let error: Detail?
        struct Detail: Decodable { let code: String? }
    }
}
