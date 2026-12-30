import Foundation
import RafuCore

/// Why Rafu has no new list. No case holds the key or text of the server.
nonisolated enum VoiceModelListFailure: Error, Equatable, Sendable {
    case noKey
    case noNetwork
    case timedOut
    case refused(status: Int)
    case unreadable

    /// The reason in words, for the line below the row.
    var reason: String {
        switch self {
        case .noKey: "there is no OpenAI key that Rafu can read"
        case .noNetwork: "there is no connection to OpenAI"
        case .timedOut: "OpenAI did not answer in time"
        case .refused(let status): "OpenAI refused the request (\(status))"
        case .unreadable: "Rafu cannot read the answer"
        }
    }

    init(_ error: any Error) {
        switch error {
        case let failure as VoiceModelListFailure: self = failure
        case let error as URLError where error.code == .timedOut: self = .timedOut
        case is URLError: self = .noNetwork
        default: self = .unreadable
        }
    }
}

/// Asks OpenAI for its models. Tests give an invented answer.
nonisolated protocol VoiceModelListFetching: Sendable {
    func liveModels(apiKey: String) async throws -> [VoiceLiveModel]
}

/// One `GET /v1/models`. It sends the key and no data of the user.
nonisolated struct VoiceModelListClient: VoiceModelListFetching {
    static let endpoint = URL(string: "https://api.openai.com/v1/models")!
    static let timeout: TimeInterval = 10
    static let maximumBytes = 2 * 1_024 * 1_024

    var url = Self.endpoint
    /// Tests give a configuration that answers in place of the network.
    var makeConfiguration: @Sendable () -> URLSessionConfiguration = { .ephemeral }

    @concurrent
    func liveModels(apiKey: String) async throws -> [VoiceLiveModel] {
        let configuration = makeConfiguration()
        configuration.timeoutIntervalForRequest = Self.timeout
        configuration.timeoutIntervalForResource = Self.timeout
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        let session = URLSession(
            configuration: configuration, delegate: VoiceNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        VoiceKeyHeader.add(apiKey, to: &request)
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw VoiceModelListFailure.unreadable
        }
        guard http.statusCode == 200 else {
            throw VoiceModelListFailure.refused(status: http.statusCode)
        }
        guard http.expectedContentLength <= Int64(Self.maximumBytes) else {
            throw VoiceModelListFailure.unreadable
        }
        var body = Data()
        for try await byte in bytes {
            guard body.count < Self.maximumBytes else { throw VoiceModelListFailure.unreadable }
            body.append(byte)
        }
        return try VoiceLiveModelAnswer.liveModels(in: body)
    }
}

/// The request carries the key, so it goes to one address only. A redirect
/// then ends as its own status, and Rafu reports a refusal.
nonisolated final class VoiceNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}
