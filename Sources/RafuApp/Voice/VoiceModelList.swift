import Foundation
import Observation
import RafuCore

/// The last answer of OpenAI: the IDs and the date, and nothing else.
nonisolated struct VoiceModelListRecord: Codable, Equatable, Sendable {
    /// Empty: OpenAI answered, and its list had no live model.
    var ids: [String]
    var date: Date

    var models: [VoiceLiveModel] {
        VoiceLiveModel.newestFirst(ids.compactMap(VoiceLiveModel.init(rawValue:)))
    }
}

/// The live models that Settings ▸ Voice offers.
///
/// Rafu asks OpenAI on a click of the button beside the menu, and at most once
/// a day when a voice session starts, with the key that the session read. It
/// never reads the key only for this: a read from the login keychain can make
/// macOS show a question when the signature of Rafu changed. Thus opening the
/// page asks nobody.
@MainActor
@Observable
final class VoiceModelList {
    static let shared = VoiceModelList()
    nonisolated static let recordKey = "voice.liveModelList"
    /// After this, the line below the row says that a new check is a good idea.
    nonisolated static let staleAfter: TimeInterval = 24 * 60 * 60

    private(set) var record: VoiceModelListRecord?
    private(set) var isChecking = false
    private(set) var failure: VoiceModelListFailure?

    @ObservationIgnored private let suiteName: String?
    @ObservationIgnored private let client: any VoiceModelListFetching
    @ObservationIgnored private let key: () async throws -> String
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var task: Task<Void, Never>?

    init(
        suiteName: String? = nil, client: any VoiceModelListFetching = VoiceModelListClient(),
        key: @escaping () async throws -> String = { try await VoiceKeyResolver.openAIKey() },
        now: @escaping () -> Date = { .now }
    ) {
        self.suiteName = suiteName
        self.client = client
        self.key = key
        self.now = now
        record = defaults.data(forKey: Self.recordKey).flatMap {
            try? JSONDecoder().decode(VoiceModelListRecord.self, from: $0)
        }
    }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    /// True when `models` is exactly the list of OpenAI.
    var isFromOpenAI: Bool { record?.models.isEmpty == false }

    /// Newest first. The models that Rafu knows, until OpenAI gives a list with
    /// at least one live model.
    var models: [VoiceLiveModel] {
        guard let models = record?.models, !models.isEmpty else { return VoiceLiveModel.known }
        return models
    }

    /// The last answer is 24 hours old, or its date is in the future.
    var isOld: Bool {
        guard let record else { return false }
        return !(0..<Self.staleAfter).contains(now().timeIntervalSince(record.date))
    }

    /// Starts one check. A click while one runs does nothing.
    @discardableResult
    func check() -> Task<Void, Never>? {
        guard task == nil else { return nil }
        isChecking = true
        failure = nil
        let task = Task { await self.run(self.key, isQuiet: false) }
        self.task = task
        return task
    }

    /// A voice session has the key now. Starts one check when there is no
    /// answer from the last 24 hours. A failure says nothing and the next
    /// session tries again.
    @discardableResult
    func refreshIfOld(apiKey: String) -> Task<Void, Never>? {
        guard task == nil, record == nil || isOld else { return nil }
        isChecking = true
        let task = Task { await self.run({ apiKey }, isQuiet: true) }
        self.task = task
        return task
    }

    /// The page went away. What arrives later is dropped.
    func cancel() {
        task?.cancel()
        task = nil
        isChecking = false
    }

    private func run(_ key: () async throws -> String, isQuiet: Bool) async {
        let result: Result<[VoiceLiveModel], VoiceModelListFailure>
        do {
            result = .success(try await client.liveModels(apiKey: await read(key)))
        } catch {
            result = .failure(VoiceModelListFailure(error))
        }
        // `cancel` already set the state, and a newer check can run now.
        guard !Task.isCancelled else { return }
        task = nil
        isChecking = false
        switch result {
        case .success(let models):
            let record = VoiceModelListRecord(ids: models.map(\.rawValue), date: now())
            self.record = record
            failure = nil
            defaults.set(try? JSONEncoder().encode(record), forKey: Self.recordKey)
        case .failure(let failure):
            if !isQuiet { self.failure = failure }
        }
    }

    private func read(_ key: () async throws -> String) async throws -> String {
        guard let key = try? await key() else { throw VoiceModelListFailure.noKey }
        try Task.checkCancellation()
        return key
    }
}
