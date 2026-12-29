import Foundation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

/// The Usage page with invented values. It counts each question that the page
/// asks. A test of a key, an import, a write, a read of a sign-in, or a process
/// fails the test. No Keychain, network, home folder or user default.
@MainActor
final class UsageSettingsFixture {
    final class Calls: Sendable {
        private let all = Mutex<[String]>([])
        var list: [String] { all.withLock { $0 } }
        func add(_ call: String) { all.withLock { $0.append(call) } }
    }

    static let numbers: [UsageProviderID: (Double, Double)] = [
        .claude: (29, 62), .codex: (12, 35), .antigravity: (48, 20), .grokBuild: (5, 71),
    ]

    let suite = TestDefaultsSuite.name("usage-settings")
    let calls = Calls()
    let model: UsageSettingsModel
    let companion = NotchCompanionModel()
    let profiles: AgentProfilesModel
    let preview = SettingsPreviewModel()

    init(
        enabled: [UsageProviderID]? = nil, connected: [UsageProviderID] = [],
        keys: Set<UsageProviderID> = [], sessions: Set<UsageProviderID> = [],
        connectedProfiles: Bool = false, order: [UsageProviderID]? = nil, now: Date = Date()
    ) throws {
        let calls = calls
        let suite = suite
        let enableStore = UsageEnableStore(suiteName: suite)
        if let enabled {
            for id in UsageProviderID.allCases {
                enableStore.setEnabled(enabled.contains(id), for: id)
            }
        }
        let consent = UsageNetworkConsentStore(suiteName: suite)
        for id in connected { consent.setConsent(true, for: id) }

        if let order { UsageStripOrderStore(suiteName: suite).setOrder(order) }

        let defaults = try #require(UserDefaults(suiteName: suite))
        let store = AgentProfileStore(defaults: defaults)
        for (kind, name, symbol) in [
            (AgentProfileKind.claude, "work", "briefcase"), (.claude, "side-project", "hammer"),
        ] {
            let result = store.add(
                kind: kind, name: name, folder: "/Users/example/\(name)", home: "/Users/example",
                icon: AgentProfileIcon(kind: .symbol, value: symbol, tint: "info"),
                isDirectory: { _ in true })
            guard case .success(let profile) = result else {
                Issue.record("\(result)")
                continue
            }
            if connectedProfiles, name == "work" {
                consent.setConsent(true, for: UsageAccountProfile(profile).accountID)
            }
        }
        var dependencies = AgentProfilesModel.Dependencies.live
        dependencies.checker = AgentProfileChecker(executable: { _ in
            Issue.record("The page must not start an agent")
            return nil
        })
        profiles = AgentProfilesModel(store: store, dependencies: dependencies)

        model = UsageSettingsModel(
            enableStore: enableStore,
            oauthConnector: UsageOAuthConnector(
                credentialLoader: { _, _ in
                    Issue.record("The page must not read a sign-in")
                    return .failed(.credentialsUnavailable)
                },
                credentialStore: UsageCredentialStore(servicePrefix: "rafu.tests.usage-settings"),
                consentStore: consent,
                localSessionProbe: { _, _ in
                    Issue.record("The page must not look for a session")
                    return false
                },
                profileCredentialLoader: { _, _ in
                    Issue.record("The page must not read the sign-in of a profile")
                    return .failed(.credentialsUnavailable)
                }),
            inputClient: UsageProviderInputClient(
                loadCredential: { id in
                    calls.add("key \(id.rawValue)")
                    return keys.contains(id) ? "invented" : nil
                },
                writeCredential: { _, _ in Issue.record("The page must not write a key") },
                removeCredential: { _ in Issue.record("The page must not remove a key") },
                testAPIKey: { _, _, _ in
                    Issue.record("The page must not test a key")
                    return .failed
                },
                hasImportedCookie: { id in
                    calls.add("session \(id.rawValue)")
                    return sessions.contains(id)
                },
                importCookies: { _, _ in
                    Issue.record("The page must not import a session")
                    return .cancelled
                },
                removeCookies: { _ in Issue.record("The page must not remove a session") }),
            stripOrderStore: UsageStripOrderStore(suiteName: suite))

        let profileList = store.profiles
        companion.usageProfiles = { profileList }
        companion.usageDisplayModeStore = UsageDisplayModeStore(suiteName: suite)
        companion.usageRingPaletteStore = UsageRingPaletteStore(suiteName: suite)
        companion.usageAccountReader = UsageAccountReader(
            readCodex: { _ in nil }, readClaude: { _, _ in [] }, hasConsent: { _ in false },
            resolveCredential: { _, _ in
                Issue.record("The page must not read the sign-in of a profile")
                return .missing
            })
        companion.usageReader = UsageRegistryReader(
            descriptors: Self.numbers.map { id, numbers in
                UsageProviderDescriptor(
                    id: id, displayName: UsageRingsDescription.name(id),
                    authPattern: .piggybackNetwork, disclosure: "fixture", defaultEnabled: true,
                    makeStrategies: { _ in
                        [Numbers(id: id.rawValue, provider: id, numbers: numbers, now: now)]
                    })
            },
            makeContext: { now in
                calls.add("usage")
                return UsageFetchContext(
                    now: now, readFile: { _ in nil }, http: .noop, credential: { _ in nil },
                    cookieHeader: { _ in nil })
            },
            // As in the app: these two have numbers only after Connect.
            isEnabled: { ![.antigravity, .grokBuild].contains($0) || connected.contains($0) },
            resolveCredentials: { _, _ in [:] },
            hasNetworkConsent: { _ in true })
    }

    deinit { TestDefaultsSuite.remove(suite) }

    func page(open: UsageSettingsPage.Open = .init()) -> UsageSettingsPage {
        UsageSettingsPage(
            model: model, preview: preview, companion: companion, profiles: profiles, open: open)
    }
}

private nonisolated struct Numbers: UsageFetchStrategy {
    let id: String
    let provider: UsageProviderID
    let numbers: (Double, Double)
    let now: Date

    func isAvailable(_ context: UsageFetchContext) async -> Bool { true }
    func shouldFallback(on error: Error) -> Bool { false }
    func fetch(_ context: UsageFetchContext) async throws -> UsageSnapshot {
        UsageSnapshot(
            providerID: provider,
            windows: [
                UsageWindow(
                    label: "5h", percent: numbers.0, tokens: nil,
                    resetsAt: now.addingTimeInterval(3 * 3_600), windowMinutes: 300),
                UsageWindow(
                    label: "7d", percent: numbers.1, tokens: nil,
                    resetsAt: now.addingTimeInterval(3 * 86_400), windowMinutes: 10_080),
            ], costLine: nil, identity: nil, source: .providerAPI)
    }
}
