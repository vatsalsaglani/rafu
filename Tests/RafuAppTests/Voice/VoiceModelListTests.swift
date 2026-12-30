import Foundation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

/// The list of live models from OpenAI. No test makes a real request or reads
/// a key.
@Suite("Voice: the list of live models")
@MainActor
struct VoiceModelListTests {
    private typealias Words = VoiceSettingsPresentation
    private static let key = "sk-test-FAKEKEY0123456789abcdef"

    private static func model(_ id: String) -> VoiceLiveModel { VoiceLiveModel(rawValue: id)! }

    /// One list with its own defaults, an invented OpenAI and a clock by hand.
    @MainActor
    private final class Rig {
        let suite = TestDefaultsSuite.name("dev.rafu.voice-models")
        let client = InventedModelClient()
        var date = Date(timeIntervalSince1970: 1_798_000_000)
        var key: String? = VoiceModelListTests.key

        func list() -> VoiceModelList {
            VoiceModelList(
                suiteName: suite, client: client,
                key: { [self] in
                    guard let key else { throw VoiceError.noOpenAIKey }
                    return key
                }, now: { [self] in date })
        }

        func clean() { TestDefaultsSuite.remove(suite) }
    }

    @Test("The three known models until OpenAI gives a list, and then exactly the list")
    func answers() async throws {
        let rig = Rig()
        defer { rig.clean() }
        let list = rig.list()
        #expect(list.models == VoiceLiveModel.known && !list.isFromOpenAI)
        // To make the list asks nobody.
        #expect(rig.client.keys.isEmpty)
        #expect(Words.liveModelList(list).contains("models that Rafu knows"))

        rig.client.answer = .success([Self.model("gpt-live-1.3"), .live12])
        await list.check()?.value
        #expect(list.models == [Self.model("gpt-live-1.3"), .live12] && list.isFromOpenAI)
        #expect(rig.client.keys == [Self.key])
        #expect(Words.liveModelList(list).hasPrefix("OpenAI's list from "))
        // The next start of Rafu has the list, and asks nobody.
        #expect(rig.list().models == list.models)
        #expect(rig.client.keys.count == 1)

        // An answer with no live model gives the known ones again.
        rig.client.answer = .success([])
        await list.check()?.value
        #expect(list.models == VoiceLiveModel.known && !list.isFromOpenAI)
        #expect(
            Words.liveModelList(list)
                == "OpenAI's list has no live models. Rafu shows the ones it knows.")
        // The default is one constant and does not follow the list.
        #expect(VoicePreferences(suiteName: rig.suite).liveModel == .default)
    }

    @Test(
        "A failure keeps the last list and says why",
        arguments: [
            (URLError(.notConnectedToInternet) as any Error, "there is no connection to OpenAI"),
            (URLError(.timedOut), "OpenAI did not answer in time"),
            (VoiceModelListFailure.refused(status: 401), "OpenAI refused the request (401)"),
            (
                DecodingError.valueNotFound(
                    String.self, .init(codingPath: [], debugDescription: "")),
                "Rafu cannot read the answer"
            ),
        ])
    func failures(error: any Error, reason: String) async {
        let rig = Rig()
        defer { rig.clean() }
        let list = rig.list()
        rig.client.answer = .failure(error)
        await list.check()?.value
        #expect(
            Words.liveModelList(list)
                == "Rafu could not check the list: \(reason). It shows the models that it knows.")
        #expect(list.models == VoiceLiveModel.known)

        rig.client.answer = .success([Self.model("gpt-live-1.3")])
        await list.check()?.value
        rig.client.answer = .failure(error)
        await list.check()?.value
        #expect(list.models == [Self.model("gpt-live-1.3")])
        #expect(Words.liveModelList(list).contains("\(reason). It shows the list from "))
        #expect(rig.list().models == [Self.model("gpt-live-1.3")])
    }

    @Test("A voice session gets the list at most once a day, and a failure is quiet")
    func session() async {
        let rig = Rig()
        defer { rig.clean() }
        // The key comes from the session: the list never reads it.
        rig.key = nil
        let list = rig.list()
        rig.client.answer = .failure(URLError(.notConnectedToInternet))
        await list.refreshIfOld(apiKey: Self.key)?.value
        #expect(list.failure == nil && list.record == nil && !list.isChecking)

        rig.client.answer = .success([Self.model("gpt-live-1.3")])
        await list.refreshIfOld(apiKey: Self.key)?.value
        #expect(list.models == [Self.model("gpt-live-1.3")])
        #expect(rig.client.keys == [Self.key, Self.key])
        #expect(list.refreshIfOld(apiKey: Self.key) == nil)
        rig.date += VoiceModelList.staleAfter
        #expect(list.refreshIfOld(apiKey: Self.key) != nil)
        list.cancel()
    }

    @Test("With no key, Rafu sends nothing")
    func noKey() async {
        let rig = Rig()
        defer { rig.clean() }
        rig.key = nil
        let list = rig.list()
        await list.check()?.value
        #expect(list.failure == .noKey && rig.client.keys.isEmpty)
        #expect(Words.liveModelList(list).contains("no OpenAI key that Rafu can read"))
    }

    @Test("After 24 hours, the line asks for a new check, and Rafu does not check by itself")
    func age() async {
        let rig = Rig()
        defer { rig.clean() }
        let list = rig.list()
        #expect(!list.isOld)
        rig.client.answer = .success([.live12])
        await list.check()?.value
        rig.date += 24 * 60 * 60 - 1
        #expect(!list.isOld && !Words.liveModelList(list).contains("Check for new models."))
        rig.date += 1
        #expect(list.isOld && Words.liveModelList(list).hasSuffix("Check for new models."))
        #expect(rig.client.keys.count == 1)
        // A clock that went back.
        rig.date -= 7 * 24 * 60 * 60
        #expect(list.isOld)
    }

    @Test("One check at a time, and a cancelled one changes nothing")
    func cancel() async throws {
        let rig = Rig()
        defer { rig.clean() }
        rig.client.answer = nil
        let list = rig.list()
        let first = try #require(list.check())
        #expect(list.isChecking && list.check() == nil)
        #expect(Words.liveModelList(list) == "Rafu asks OpenAI for its list…")
        list.cancel()
        #expect(!list.isChecking)
        rig.client.answer = .success([.live12])
        await list.check()?.value
        await first.value
        #expect(list.models == [.live12] && list.failure == nil && !list.isChecking)
    }

    @Test("Defaults hold the IDs and the date only, and a bad value is no list")
    func stored() async throws {
        let rig = Rig()
        defer { rig.clean() }
        rig.client.answer = .success([.live12])
        await rig.list().check()?.value
        let defaults = try #require(UserDefaults(suiteName: rig.suite))
        #expect(
            Set((defaults.persistentDomain(forName: rig.suite) ?? [:]).keys) == [
                VoiceModelList.recordKey
            ])
        let data = try #require(defaults.data(forKey: VoiceModelList.recordKey))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["ids", "date"])
        #expect(!String(decoding: data, as: UTF8.self).contains("FAKEKEY"))
        defaults.set(Data("text".utf8), forKey: VoiceModelList.recordKey)
        #expect(rig.list().models == VoiceLiveModel.known)
        let bad = VoiceModelListRecord(ids: ["other", "gpt-live-transcribe"], date: rig.date)
        #expect(bad.models.isEmpty)
    }

    @Test("A model that Rafu does not know has its ID and no invented quality")
    func newModel() {
        let model = Self.model("gpt-live-1.3")
        #expect(
            Words.liveModel(model, isNew: true)
                == "gpt-live-1.3. New from OpenAI. Rafu has not tried it.")
        #expect(Words.liveModel(model) == "gpt-live-1.3. Rafu has not tried it.")
        #expect(!Words.liveModel(.live12, isNew: true).contains("New from OpenAI"))
    }

    // MARK: The request

    private static func client(_ stub: ModelListStub.Answer) -> VoiceModelListClient {
        let url = URL(string: "https://\(UUID().uuidString.lowercased()).example/v1/models")!
        ModelListStub.answers.withLock { $0[url.host()!] = stub }
        return VoiceModelListClient(url: url) {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [ModelListStub.self]
            return configuration
        }
    }

    @Test("One GET with the key in one header")
    func request() async throws {
        #expect(
            VoiceModelListClient().url.absoluteString == "https://api.openai.com/v1/models")
        #expect(VoiceModelListClient.timeout == 10)
        let client = Self.client(.body(200, Data(#"{"data":[{"id":"gpt-live-1.2"}]}"#.utf8)))
        #expect(try await client.liveModels(apiKey: Self.key) == [.live12])
        let sent = ModelListStub.requests.withLock { $0[client.url.host()!] } ?? []
        #expect(sent.count == 1)
        let request = try #require(sent.first)
        #expect(request.httpMethod == "GET" && request.url == client.url)
        #expect(request.httpBody == nil && request.httpBodyStream == nil)
        let holders = (request.allHTTPHeaderFields ?? [:]).filter { $0.value.contains(Self.key) }
        #expect(holders == ["Authorization": "Bearer \(Self.key)"])
    }

    @Test("A refusal has its status and no text of the server")
    func refusal() async {
        for status in [401, 403, 429, 500] {
            let client = Self.client(.body(status, Data("bad key \(Self.key)".utf8)))
            await #expect(throws: VoiceModelListFailure.refused(status: status)) {
                try await client.liveModels(apiKey: Self.key)
            }
            #expect(!VoiceModelListFailure.refused(status: status).reason.contains("FAKEKEY"))
        }
    }

    @Test("The key never follows a redirect")
    func redirect() async {
        let other = "\(UUID().uuidString.lowercased()).example"
        let client = Self.client(.redirect(URL(string: "https://\(other)/v1/models")!))
        await #expect(throws: (any Error).self) {
            try await client.liveModels(apiKey: Self.key)
        }
        #expect(ModelListStub.requests.withLock { $0[other] } == nil)
    }

    @Test("A body that is too large is not read to its end")
    func largeBody() async {
        let client = Self.client(
            .body(200, Data(count: VoiceModelListClient.maximumBytes + 1)))
        await #expect(throws: VoiceModelListFailure.unreadable) {
            try await client.liveModels(apiKey: Self.key)
        }
    }

    @Test("Each error has one reason in words")
    func reasons() {
        #expect(VoiceModelListFailure(URLError(.timedOut)) == .timedOut)
        #expect(VoiceModelListFailure(URLError(.cannotFindHost)) == .noNetwork)
        #expect(VoiceModelListFailure(CocoaError(.coderReadCorrupt)) == .unreadable)
        #expect(VoiceModelListFailure(VoiceModelListFailure.noKey) == .noKey)
    }
}

/// Gives `answer`. With no answer, it waits until the check is cancelled.
private nonisolated final class InventedModelClient: VoiceModelListFetching {
    private struct State {
        var answer: Result<[VoiceLiveModel], any Error>? = .success([])
        var keys: [String] = []
    }
    private let state = Mutex(State())

    var answer: Result<[VoiceLiveModel], any Error>? {
        get { state.withLock { $0.answer } }
        set { state.withLock { $0.answer = newValue } }
    }
    var keys: [String] { state.withLock { $0.keys } }

    func liveModels(apiKey: String) async throws -> [VoiceLiveModel] {
        let answer = state.withLock {
            $0.keys.append(apiKey)
            return $0.answer
        }
        if let answer { return try answer.get() }
        try await Task.sleep(for: .seconds(3_600))
        return []
    }
}

/// Answers in place of the network. Each test has its own host.
private nonisolated final class ModelListStub: URLProtocol {
    enum Answer: Sendable {
        case body(Int, Data)
        case redirect(URL)
    }
    static let answers = Mutex<[String: Answer]>([:])
    static let requests = Mutex<[String: [URLRequest]]>([:])

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host() else { return }
        let request = request
        Self.requests.withLock { $0[host, default: []].append(request) }
        switch Self.answers.withLock({ $0[host] }) {
        case .body(let status, let data):
            client?.urlProtocol(
                self,
                didReceive: HTTPURLResponse(
                    url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!,
                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        case .redirect(let target):
            let response = HTTPURLResponse(
                url: url, statusCode: 302, httpVersion: "HTTP/1.1",
                headerFields: ["Location": target.absoluteString])!
            client?.urlProtocol(
                self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case nil:
            client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable))
        }
    }

    override func stopLoading() {}
}
