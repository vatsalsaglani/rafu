import Foundation
import RafuCore
import Synchronization

/// `POST /v1/responses` with a streamed answer, for the engine of this Mac. One
/// connection pool for each voice session. The key goes into the one header of
/// `VoiceKeyHeader`, to one address, and never to a redirect. Nothing here
/// writes a log, and the text of a refusal is not kept: only its code counts.
nonisolated final class VoiceResponsesClient: VoiceResponsesStreaming {
    static let endpoint = URL(string: VoiceResponsesRequest.endpoint)!
    static let maximumRefusalBytes = 64 * 1_024
    /// `VoiceTextTurnMachine` has shorter limits; these only end a leftover.
    static let idleTimeout: TimeInterval = 30
    static let timeout: TimeInterval = 60

    private let url: URL
    private let apiKey: String
    /// `nil` after `close`. A task made in a closed `URLSession` raises an
    /// exception, so making one and closing are both behind this lock.
    private let session: Mutex<URLSession?>

    /// Tests give a configuration that answers in place of the network.
    init(
        apiKey: String, url: URL = VoiceResponsesClient.endpoint,
        configuration: URLSessionConfiguration = .ephemeral
    ) {
        self.apiKey = apiKey
        self.url = url
        configuration.timeoutIntervalForRequest = Self.idleTimeout
        configuration.timeoutIntervalForResource = Self.timeout
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        session = Mutex(URLSession(configuration: configuration))
    }

    func close() {
        session.withLock {
            $0?.invalidateAndCancel()
            $0 = nil
        }
    }

    @concurrent
    func stream(
        _ body: Data, onEvent: @escaping @Sendable (VoiceResponsesEvent) async -> Void
    ) async {
        let (parts, continuation) = AsyncThrowingStream.makeStream(of: Part.self)
        guard let task = makeTask(body, continuation) else { return }
        // Also when the task of the caller is cancelled, or the answer is over.
        continuation.onTermination = { _ in task.cancel() }
        task.resume()
        var status = 0
        var refusal = Data()
        var decoder = VoiceResponsesStreamDecoder()
        do {
            for try await part in parts {
                switch part {
                case .status(let code):
                    status = code
                case .bytes(let bytes) where status == 200:
                    for event in decoder.push(bytes) {
                        await onEvent(event)
                        if event.isLast { return }
                    }
                case .bytes(let bytes):
                    refusal.append(bytes.prefix(Self.maximumRefusalBytes - refusal.count))
                }
                if refusal.count >= Self.maximumRefusalBytes { break }
            }
        } catch {
            guard !Task.isCancelled else { return }
            let code = (error as? URLError)?.code ?? .unknown
            return await onEvent(.failed(VoiceEngineProblem(transport: code)))
        }
        guard !Task.isCancelled else { return }
        if status == 200 {
            if let event = decoder.finish() { await onEvent(event) }
        } else {
            await onEvent(.failed(VoiceEngineProblem(status: status, body: refusal)))
        }
    }

    private func makeTask(
        _ body: Data, _ continuation: AsyncThrowingStream<Part, any Error>.Continuation
    ) -> URLSessionDataTask? {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        VoiceKeyHeader.add(apiKey, to: &request)
        let task = session.withLock { $0?.dataTask(with: request) }
        task?.delegate = Receiver(continuation)
        return task
    }

    private enum Part: Sendable {
        case status(Int)
        case bytes(Data)
    }

    /// Gives the parts of one answer to the loop in `stream`.
    private final class Receiver: NSObject, URLSessionDataDelegate {
        private let continuation: AsyncThrowingStream<Part, any Error>.Continuation

        init(_ continuation: AsyncThrowingStream<Part, any Error>.Continuation) {
            self.continuation = continuation
        }

        /// The request carries the key, so it goes to one address only.
        func urlSession(
            _ session: URLSession, task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) { completionHandler(nil) }

        func urlSession(
            _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            continuation.yield(.status((response as? HTTPURLResponse)?.statusCode ?? 0))
            completionHandler(.allow)
        }

        func urlSession(
            _ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data
        ) { continuation.yield(.bytes(data)) }

        func urlSession(
            _ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?
        ) { continuation.finish(throwing: error) }
    }
}
