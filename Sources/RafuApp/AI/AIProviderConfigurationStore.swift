import Foundation

nonisolated protocol AIProviderConfigurationStoring: Sendable {
    func load() async throws -> [AIProviderConfiguration]
    func save(_ configurations: [AIProviderConfiguration]) async throws
    func selectedConfigurationID() async -> UUID?
    func setSelectedConfigurationID(_ id: UUID?) async
}

/// Which provider a feature uses. The features and Settings both ask here.
nonisolated enum AIProviderSelection {
    /// For commit messages, ignore files and themes: the selected provider,
    /// else the first one.
    static func inUse(_ all: [AIProviderConfiguration], selectedID: UUID?)
        -> AIProviderConfiguration?
    {
        all.first { $0.id == selectedID } ?? all.first
    }

    /// For voice: the same, and only an OpenAI provider.
    static func forVoice(_ all: [AIProviderConfiguration], selectedID: UUID?)
        -> AIProviderConfiguration?
    {
        inUse(all.filter { $0.kind == .openAI }, selectedID: selectedID)
    }
}

nonisolated extension AIProviderConfigurationStoring {
    func configurationInUse() async throws -> AIProviderConfiguration? {
        AIProviderSelection.inUse(try await load(), selectedID: await selectedConfigurationID())
    }
}

actor UserDefaultsAIProviderConfigurationStore: AIProviderConfigurationStoring {
    private let defaults: UserDefaults
    private let key: String
    private let selectedKey: String

    init(
        defaults: UserDefaults = .standard,
        key: String = "aiProviderConfigurations.v1",
        selectedKey: String = "aiSelectedProviderID.v1"
    ) {
        self.defaults = defaults
        self.key = key
        self.selectedKey = selectedKey
    }

    init(
        suiteName: String,
        key: String = "aiProviderConfigurations.v1",
        selectedKey: String = "aiSelectedProviderID.v1"
    ) {
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            preconditionFailure("Unable to create the requested UserDefaults suite.")
        }
        self.defaults = defaults
        self.key = key
        self.selectedKey = selectedKey
    }

    func load() throws -> [AIProviderConfiguration] {
        guard let data = defaults.data(forKey: key) else { return [] }
        return try JSONDecoder().decode([AIProviderConfiguration].self, from: data)
    }

    func save(_ configurations: [AIProviderConfiguration]) throws {
        let data = try JSONEncoder().encode(configurations)
        defaults.set(data, forKey: key)
    }

    func selectedConfigurationID() -> UUID? {
        defaults.string(forKey: selectedKey).flatMap(UUID.init(uuidString:))
    }

    func setSelectedConfigurationID(_ id: UUID?) {
        defaults.set(id?.uuidString, forKey: selectedKey)
    }
}
