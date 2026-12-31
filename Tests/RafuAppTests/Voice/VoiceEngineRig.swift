import Foundation
import RafuCore

@testable import RafuApp

extension VoiceSession.Dependencies {
    /// GPT-Live over a scripted socket: the real `VoiceLiveClient` with a fake
    /// transport. The session gives the client the close timeout.
    init(
        makeTransport: @escaping (_ apiKey: String) -> any VoiceLiveTransport,
        openAIKey: @escaping () async throws -> String,
        requestMicrophone: @escaping () async -> Bool,
        makeAudio: @escaping () -> (any VoiceAudioCapturing, any VoiceAudioPlaying),
        preferences: VoicePreferences, costSuiteName: String?
    ) {
        self.init(
            makeEngine: { VoiceLiveClient(transport: makeTransport($0.apiKey)) },
            openAIKey: openAIKey, requestMicrophone: requestMicrophone, makeAudio: makeAudio,
            preferences: preferences, costSuiteName: costSuiteName)
    }
}

/// An engine that records what the session asks and emits what the test says.
actor FakeVoiceEngine: VoiceEngine {
    enum Ask: Equatable {
        case start
        case send(String)
        case note(VoiceEngineNote)
        case interrupt
        case close
        case cancel
    }

    nonisolated let events: AsyncStream<VoiceLiveServerEvent>
    private nonisolated let continuation: AsyncStream<VoiceLiveServerEvent>.Continuation
    private let startError: VoiceError?
    private(set) var asks: [Ask] = []
    private(set) var start: VoiceSessionConfig?

    init(startError: VoiceError? = nil) {
        self.startError = startError
        (events, continuation) = AsyncStream.makeStream(of: VoiceLiveServerEvent.self)
    }

    nonisolated func emit(_ event: VoiceLiveServerEvent) { continuation.yield(event) }

    func start() async throws {
        asks.append(.start)
        if let startError { throw startError }
    }

    func send(_ event: VoiceLiveClientEvent) async throws {
        asks.append(.send(event.type))
        if case .sessionStart(let config) = event {
            start = config
            emit(.sessionStarted(id: "local_1", expiresAt: nil, model: nil))
        }
    }

    func note(_ note: VoiceEngineNote) async { asks.append(.note(note)) }
    func interrupt() async { asks.append(.interrupt) }

    func close(timeout: Duration?) async {
        asks.append(.close)
        continuation.finish()
    }

    func cancel() async {
        asks.append(.cancel)
        continuation.finish()
    }

    nonisolated func cancelNow() { continuation.finish() }
}
