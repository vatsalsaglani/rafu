import Foundation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

@Suite("Voice text requests")
struct VoiceResponsesClientTests {
    private static let key = "sk-FAKEKEY-1234"

    private struct Server {
        let url: URL
        let client: VoiceResponsesClient

        init(_ answer: ResponsesStub.Answer) {
            let host = "\(UUID().uuidString.lowercased()).example"
            url = URL(string: "https://\(host)/v1/responses")!
            ResponsesStub.answers.withLock { $0[host] = answer }
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [ResponsesStub.self]
            client = VoiceResponsesClient(apiKey: key, url: url, configuration: configuration)
        }

        var requests: [URLRequest] {
            ResponsesStub.requests.withLock { $0[url.host()!] } ?? []
        }

        func events(_ body: Data = Data("{}".utf8)) async -> [VoiceResponsesEvent] {
            let events = Mutex<[VoiceResponsesEvent]>([])
            await client.stream(body) { event in events.withLock { $0.append(event) } }
            return events.withLock { $0 }
        }
    }

    private static let stream = [
        #"data: {"type":"response.created","response":{"model":"gpt-6.1-terra"}}"#,
        #"data: {"type":"response.output_text.delta","item_id":"msg_1","delta":"Four"}"#,
        #"data: {"type":"response.output_text.delta","item_id":"msg_1","delta":" agénts."}"#,
        #"data: {"type":"response.completed","response":{"model":"gpt-6.1-terra","usage":{"input_tokens":9,"input_tokens_details":{"cached_tokens":4},"output_tokens":2}}}"#,
    ].map { $0 + "\n\n" }.joined()
    private static let firstWord = Data(
        (#"data: {"type":"response.output_text.delta","item_id":"msg_1","delta":"Four"}"#
            + "\n\n").utf8)

    @Test("One POST to the fixed address, with the key in one header")
    func request() async throws {
        #expect(
            VoiceResponsesClient.endpoint.absoluteString == "https://api.openai.com/v1/responses")
        // Pieces of 7 bytes: a line and a character can break anywhere.
        let server = Server(.body(200, Data(Self.stream.utf8), piece: 7))
        let body = Data(#"{"stream":true}"#.utf8)
        #expect(
            await server.events(body) == [
                .ignored("response.created"), .textDelta("Four"), .textDelta(" agénts."),
                .completed(
                    VoiceResponsesUsage(input: 9, cached: 4, output: 2, model: "gpt-6.1-terra")),
            ])
        #expect(server.requests.count == 1)
        let request = try #require(server.requests.first)
        #expect(request.httpMethod == "POST" && request.url == server.url)
        let holders = (request.allHTTPHeaderFields ?? [:]).filter { $0.value.contains(Self.key) }
        #expect(holders == ["Authorization": "Bearer \(Self.key)"])
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(Self.sentBody(request) == body)
        // A second round on the same client.
        #expect(await server.events().count == 4)
    }

    private static func sentBody(_ request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var bytes = [UInt8](repeating: 0, count: 4_096)
        let count = stream.read(&bytes, maxLength: bytes.count)
        return Data(bytes.prefix(max(0, count)))
    }

    @Test("A refusal is one event with its reason, and no text of the server")
    func refusals() async {
        let body = Data(#"{"error":{"code":"invalid_api_key","message":"PART-OF-KEY"}}"#.utf8)
        for (status, problem) in [
            (401, VoiceEngineProblem.keyRefused), (404, .modelNotFound), (429, .rateLimited),
            (500, .serverError), (503, .serverError),
        ] {
            let data = status == 401 ? body : Data("<html>".utf8)
            let events = await Server(.body(status, data, piece: 4_096)).events()
            #expect(events == [.failed(problem)])
            #expect(!String(reflecting: events).contains("PART-OF-KEY"))
        }
        // A refusal with no end is not read to its end.
        let long = Server(.body(500, Data(count: 1_024 * 1_024), piece: 16_384))
        #expect(await long.events() == [.failed(.serverError)])
    }

    @Test("The key never follows a redirect")
    func redirect() async {
        let other = "\(UUID().uuidString.lowercased()).example"
        let server = Server(.redirect(URL(string: "https://\(other)/v1/responses")!))
        #expect(await server.events() == [.failed(.serverError)])
        #expect(ResponsesStub.requests.withLock { $0[other] } == nil)
    }

    @Test("No network, a time-out and an answer that breaks off are one failure each")
    func failures() async {
        #expect(
            await Server(.error(.notConnectedToInternet, after: Data())).events()
                == [.failed(.offline)])
        #expect(await Server(.error(.timedOut, after: Data())).events() == [.failed(.timeout)])
        // The system can drop the bytes that came just before the error.
        let broken = await Server(.error(.networkConnectionLost, after: Self.firstWord)).events()
        #expect(broken.last == .failed(.offline) && broken.filter(\.isLast).count == 1)
        #expect(
            await Server(.body(200, Self.firstWord, piece: 4_096)).events()
                == [.textDelta("Four"), .failed(.serverError)])
    }

    @Test("A cancelled request ends the connection and says nothing more")
    func cancel() async throws {
        let server = Server(.open(Self.firstWord))
        let events = Mutex<[VoiceResponsesEvent]>([])
        let task = Task {
            await server.client.stream(Data()) { event in events.withLock { $0.append(event) } }
        }
        try await until("first word") { events.withLock { $0 } == [.textDelta("Four")] }
        task.cancel()
        await task.value
        #expect(events.withLock { $0 } == [.textDelta("Four")])
        try await until("connection ended") {
            ResponsesStub.stopped.withLock { $0.contains(server.url.host()!) }
        }
    }

    @Test("After close, a request that runs ends and a new one gives nothing")
    func close() async throws {
        let server = Server(.open(Data()))
        async let running = server.events()
        try await until("request") { server.requests.count == 1 }
        server.client.close()
        // Its one event has no reader: the engine is closed by then.
        #expect(await running.allSatisfy(\.isLast))
        server.client.close()
        #expect(await server.events().isEmpty)
        #expect(server.requests.count == 1)
    }
}

/// Answers in place of the network. Each test has its own host.
private nonisolated final class ResponsesStub: URLProtocol {
    enum Answer: Sendable {
        case body(Int, Data, piece: Int)
        case error(URLError.Code, after: Data)
        /// Gives the bytes and then never ends.
        case open(Data)
        case redirect(URL)
    }
    static let answers = Mutex<[String: Answer]>([:])
    static let requests = Mutex<[String: [URLRequest]]>([:])
    static let stopped = Mutex<Set<String>>([])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host() else { return }
        let request = request
        Self.requests.withLock { $0[host, default: []].append(request) }
        switch Self.answers.withLock({ $0[host] }) {
        case .body(let status, let data, let piece):
            respond(url, status)
            for start in stride(from: 0, to: data.count, by: piece) {
                client?.urlProtocol(
                    self, didLoad: Data(data[start..<min(data.count, start + piece)]))
            }
            client?.urlProtocolDidFinishLoading(self)
        case .error(let code, let data):
            if !data.isEmpty {
                respond(url, 200)
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .open(let data):
            respond(url, 200)
            client?.urlProtocol(self, didLoad: data)
        case .redirect(let target):
            let response = HTTPURLResponse(
                url: url, statusCode: 307, httpVersion: "HTTP/1.1",
                headerFields: ["Location": target.absoluteString])!
            client?.urlProtocol(
                self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case nil:
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
        }
    }

    private func respond(_ url: URL, _ status: Int) {
        let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    }

    override func stopLoading() {
        if let host = request.url?.host() { _ = Self.stopped.withLock { $0.insert(host) } }
    }
}
