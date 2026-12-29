import CryptoKit
import Foundation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

// Exact usage for each profile account (the amendments to the decision
// records about usage network consent, ADR 0017, and connected usage
// refresh, ADR 0027). No real Keychain, no real network, and no file below
// the real home folder: every reader, transport and suite is injected.

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func claudeCredentials(token: String, expiresAt: Date = now.addingTimeInterval(3_600))
    -> String
{
    let milliseconds = Int64(expiresAt.timeIntervalSince1970 * 1_000)
    return
        #"{"claudeAiOauth":{"accessToken":"\#(token)","refreshToken":"never","expiresAt":\#(milliseconds)}}"#
}

private func codexAuth(token: String) -> String {
    #"{"tokens":{"access_token":"\#(token)","refresh_token":"never","account_id":"acct"}}"#
}

private func envelope(_ token: String, expiresAt: Date = now.addingTimeInterval(3_600)) -> String {
    UsageExternalCredentialEnvelope(accessToken: token, accountID: nil, expiresAt: expiresAt)
        .encoded()!
}

private let claudeUsageJSON =
    #"{"five_hour":{"utilization":40,"resets_at":"2027-01-15T12:00:00.000Z"},"seven_day":{"utilization":10,"resets_at":"2027-01-20T00:00:00.000Z"}}"#

private let codexUsageJSON =
    #"{"rate_limit":{"primary_window":{"used_percent":22,"reset_at":1800001800,"limit_window_seconds":18000}}}"#

/// Records each request's host and Authorization header, and answers from
/// `status` (by token) with the right JSON for the host.
private final class RecordingTransport: Sendable {
    struct Seen: Equatable, Sendable {
        let host: String?
        let authorization: String?
    }

    private let seen = Mutex<[Seen]>([])
    private let statusByToken: [String: Int]
    /// When set, every request gets this status.
    let forcedStatus = Mutex<Int?>(nil)
    /// When set, every answer has this body.
    let forcedBody = Mutex<String?>(nil)

    init(statusByToken: [String: Int] = [:]) {
        self.statusByToken = statusByToken
    }

    var requests: [Seen] { seen.withLock { $0 } }

    func client() -> UsageHTTPClient {
        UsageHTTPClient(transport: { [self] request in
            let authorization = request.value(forHTTPHeaderField: "Authorization")
            seen.withLock {
                $0.append(Seen(host: request.url?.host, authorization: authorization))
            }
            let token = authorization?.replacingOccurrences(of: "Bearer ", with: "") ?? ""
            let status = forcedStatus.withLock { $0 } ?? statusByToken[token] ?? 200
            let body =
                forcedBody.withLock { $0 }
                ?? (request.url?.host == "chatgpt.com" ? codexUsageJSON : claudeUsageJSON)
            // The gate holds only with a Retry-After value.
            let response = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: nil,
                headerFields: status == 429 ? ["Retry-After": "600"] : nil)!
            return (Data(body.utf8), response)
        })
    }
}

private final class Counter: Sendable {
    private let storage = Mutex(0)
    var value: Int { storage.withLock { $0 } }
    func increment() { storage.withLock { $0 += 1 } }
}

/// A Keychain reader double that records each service name it was asked.
private final class KeychainDouble: Sendable {
    private let names = Mutex<[String]>([])
    private let answer: @Sendable (String) -> UsageClaudeKeychainReadResult

    init(answer: @escaping @Sendable (String) -> UsageClaudeKeychainReadResult) {
        self.answer = answer
    }

    var queried: [String] { names.withLock { $0 } }

    func read(_ service: String) -> UsageClaudeKeychainReadResult {
        names.withLock { $0.append(service) }
        return answer(service)
    }
}

private func profile(_ kind: AgentProfileKind, folder: String = "/tmp/rafu-test-profile")
    -> UsageAccountProfile
{
    UsageAccountProfile(id: UUID(), kind: kind, folder: folder + "-" + UUID().uuidString)
}

// MARK: - Service name

@Suite struct UsageProfileKeychainServiceTests {
    @Test func aFolderGivesTheExpectedServiceName() {
        let folder = "/Users/test/.claude-personal"
        // Pinned vector, from `printf %s <folder> | shasum -a 256`.
        #expect(
            UsageOAuthConnector.claudeKeychainService(forProfileFolder: folder)
                == "Claude Code-credentials-b7eb89f8")
        let digest = SHA256.hash(data: Data(folder.utf8))
        let hex = digest.prefix(4).map { String(format: "%02x", $0) }.joined()
        #expect(
            UsageOAuthConnector.claudeKeychainService(forProfileFolder: folder)
                == "Claude Code-credentials-\(hex)")
    }

    @Test func anEndSlashGivesADifferentName() {
        let plain = UsageOAuthConnector.claudeKeychainService(
            forProfileFolder: "/Users/test/.claude-personal")
        let slashed = UsageOAuthConnector.claudeKeychainService(
            forProfileFolder: "/Users/test/.claude-personal/")
        #expect(slashed == "Claude Code-credentials-b7f93940")
        #expect(plain != slashed)
    }

    @Test func decomposedAndPrecomposedSpellingsGiveTheSameName() {
        let precomposed = "/Users/test/.claude-caf\u{E9}"
        let decomposed = "/Users/test/.claude-cafe\u{301}"
        #expect(Array(precomposed.utf8) != Array(decomposed.utf8))
        let name = UsageOAuthConnector.claudeKeychainService(forProfileFolder: decomposed)
        #expect(name == UsageOAuthConnector.claudeKeychainService(forProfileFolder: precomposed))
        #expect(name == "Claude Code-credentials-a792507d")
    }
}

// MARK: - Consent

@Suite struct UsageProfileConsentTests {
    @Test func theDefaultKeyIsUnchanged() {
        let suite = TestDefaultsSuite.name("UsageProfileConsent")
        defer { TestDefaultsSuite.remove(suite) }
        // A person connected before this update has only the old key.
        UserDefaults(suiteName: suite)!.set(true, forKey: "usageProviderNetworkConsent.claude")
        let store = UsageNetworkConsentStore(suiteName: suite)
        #expect(store.hasConsent(for: .claude))
        #expect(store.hasConsent(for: UsageAccountID(provider: .claude)))
        #expect(
            UsageNetworkConsentStore.key(for: UsageAccountID(provider: .codex))
                == "usageProviderNetworkConsent.codex")
    }

    @Test func twoProfileAccountsAreIndependent() {
        let suite = TestDefaultsSuite.name("UsageProfileConsent")
        defer { TestDefaultsSuite.remove(suite) }
        let store = UsageNetworkConsentStore(suiteName: suite)
        let a = UsageAccountID(provider: .claude, profileID: UUID())
        let b = UsageAccountID(provider: .claude, profileID: UUID())
        store.setConsent(true, for: a)
        #expect(store.hasConsent(for: a))
        #expect(!store.hasConsent(for: b))
        #expect(!store.hasConsent(for: .claude))
        #expect(
            UsageNetworkConsentStore.key(for: a)
                == "usageProviderNetworkConsent.claude.\(a.profileID!.uuidString)")
        #expect(store.connectedProfileAccounts() == [a])
    }

    @Test func aRemovedProfileLeavesNoKey() async {
        let suite = TestDefaultsSuite.name("UsageProfileConsent")
        defer { TestDefaultsSuite.remove(suite) }
        let consent = UsageNetworkConsentStore(suiteName: suite)
        let credentials = UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)")
        let kept = UsageAccountID(provider: .codex, profileID: UUID())
        let removed = UsageAccountID(provider: .claude, profileID: UUID())
        consent.setConsent(true, for: kept)
        consent.setConsent(true, for: removed)
        consent.setConsent(true, for: .claude)
        await credentials.setTransientExternalCredential(envelope("gone"), for: removed)
        let connector = UsageOAuthConnector(
            credentialLoader: { _, _ in .failed(.credentialsUnavailable) },
            credentialStore: credentials, consentStore: consent)

        await connector.disconnectRemovedProfiles(existing: [kept.profileID!])

        let key = UsageNetworkConsentStore.key(for: removed)
        #expect(UserDefaults(suiteName: suite)!.object(forKey: key) == nil)
        #expect(consent.hasConsent(for: kept))
        #expect(consent.hasConsent(for: .claude))
        #expect(await credentials.transientExternalCredential(for: removed) == nil)
    }
}

// MARK: - Connect, Disconnect and the limit

@Suite struct UsageProfileConnectTests {
    @Test func claudeProfileConnectQueriesExactlyItsOneServiceName() async {
        let suite = TestDefaultsSuite.name("UsageProfileConnect")
        defer { TestDefaultsSuite.remove(suite) }
        let consent = UsageNetworkConsentStore(suiteName: suite)
        let credentials = UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)")
        let keychain = KeychainDouble { _ in .credential(claudeCredentials(token: "profile-a")) }
        let account = profile(.claude)
        let connector = UsageOAuthConnector(
            credentialFileReader: { _ in nil },
            claudeKeychainReader: { .unavailable },
            profileCredentialFileReader: { _ in nil },
            profileKeychainReader: { keychain.read($0) },
            credentialStore: credentials, consentStore: consent)

        #expect(await connector.connect(profile: account, now: now) == .connected)

        #expect(
            keychain.queried == [
                UsageOAuthConnector.claudeKeychainService(forProfileFolder: account.folder)
            ])
        #expect(consent.hasConsent(for: account.accountID))
        #expect(!consent.hasConsent(for: .claude))
        #expect(await credentials.transientExternalCredential(for: account.accountID) != nil)
        #expect(await credentials.transientExternalCredential(for: .claude) == nil)
    }

    @Test func notFoundGivesConnectAgainAndNoSecondQuery() async {
        let suite = TestDefaultsSuite.name("UsageProfileConnect")
        defer { TestDefaultsSuite.remove(suite) }
        let consent = UsageNetworkConsentStore(suiteName: suite)
        let keychain = KeychainDouble { _ in .unavailable }
        let account = profile(.claude)
        let connector = UsageOAuthConnector(
            profileCredentialFileReader: { _ in nil },
            profileKeychainReader: { keychain.read($0) },
            credentialStore: UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)"),
            consentStore: consent)

        #expect(
            await connector.connect(profile: account, now: now)
                == .failed(.credentialsUnavailable))
        #expect(keychain.queried.count == 1)
        #expect(!consent.hasConsent(for: account.accountID))
        #expect(UsageAccountConnectText.failure(.credentialsUnavailable).hasPrefix("Connect again"))
    }

    @Test func aProfileFileIsReadBeforeTheKeychain() async {
        let suite = TestDefaultsSuite.name("UsageProfileConnect")
        defer { TestDefaultsSuite.remove(suite) }
        let keychain = KeychainDouble { _ in .credential(claudeCredentials(token: "keychain")) }
        let account = profile(.claude)
        let connector = UsageOAuthConnector(
            profileCredentialFileReader: { $0 == account ? claudeCredentials(token: "file") : nil },
            profileKeychainReader: { keychain.read($0) },
            credentialStore: UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)"),
            consentStore: UsageNetworkConsentStore(suiteName: suite))

        #expect(await connector.connect(profile: account, now: now) == .connected)
        #expect(keychain.queried.isEmpty)
    }

    @Test func codexProfileReadsOnlyItsAuthFileAndNeverTheKeychain() async {
        let suite = TestDefaultsSuite.name("UsageProfileConnect")
        defer { TestDefaultsSuite.remove(suite) }
        let keychain = KeychainDouble { _ in .unavailable }
        let account = profile(.codex)
        #expect(
            UsageOAuthConnector.profileCredentialFileURL(for: account)?.path
                == account.folder + "/auth.json")
        let connector = UsageOAuthConnector(
            profileCredentialFileReader: { $0 == account ? codexAuth(token: "codex") : nil },
            profileKeychainReader: { keychain.read($0) },
            credentialStore: UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)"),
            consentStore: UsageNetworkConsentStore(suiteName: suite))

        #expect(await connector.connect(profile: account, now: now) == .connected)
        #expect(keychain.queried.isEmpty)
        let claude = profile(.claude)
        #expect(
            UsageOAuthConnector.profileCredentialFileURL(for: claude)?.path
                == claude.folder + "/.credentials.json")
    }

    @Test func theSeventhAccountIsRefused() async {
        let suite = TestDefaultsSuite.name("UsageProfileConnect")
        defer { TestDefaultsSuite.remove(suite) }
        let consent = UsageNetworkConsentStore(suiteName: suite)
        consent.setConsent(true, for: .claude)
        consent.setConsent(true, for: .codex)
        let connector = UsageOAuthConnector(
            credentialLoader: { _, _ in .failed(.credentialsUnavailable) },
            credentialStore: UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)"),
            consentStore: consent,
            profileCredentialLoader: { profile, _ in
                .credential(
                    UsageExternalCredentialEnvelope.parse(envelope("t-\(profile.id)"))!,
                    cacheTransiently: false)
            })
        var connected: [UsageAccountProfile] = []
        for _ in 0..<4 {
            let account = profile(.claude)
            #expect(await connector.connect(profile: account, now: now) == .connected)
            connected.append(account)
        }
        let seventh = profile(.codex)
        #expect(
            await connector.connect(profile: seventh, now: now) == .failed(.accountLimitReached))
        #expect(!consent.hasConsent(for: seventh.accountID))
        #expect(
            UsageAccountConnectText.failure(.accountLimitReached)
                == "Rafu connects at most 6 accounts.")
        // Connect again for a connected account is not a seventh account.
        #expect(await connector.connect(profile: connected[0], now: now) == .connected)
        // After one Disconnect there is room again.
        await connector.disconnect(account: connected[1].accountID)
        #expect(await connector.connect(profile: seventh, now: now) == .connected)
    }

    @Test func disconnectOfOneAccountKeepsTheOther() async {
        let suite = TestDefaultsSuite.name("UsageProfileConnect")
        defer { TestDefaultsSuite.remove(suite) }
        let consent = UsageNetworkConsentStore(suiteName: suite)
        let credentials = UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)")
        let a = profile(.claude)
        let b = profile(.claude)
        let connector = UsageOAuthConnector(
            profileCredentialFileReader: { _ in nil },
            profileKeychainReader: { _ in .credential(claudeCredentials(token: "t")) },
            credentialStore: credentials, consentStore: consent)
        #expect(await connector.connect(profile: a, now: now) == .connected)
        #expect(await connector.connect(profile: b, now: now) == .connected)

        await connector.disconnect(account: a.accountID)

        #expect(!consent.hasConsent(for: a.accountID))
        #expect(consent.hasConsent(for: b.accountID))
        #expect(await credentials.transientExternalCredential(for: a.accountID) == nil)
        #expect(await credentials.transientExternalCredential(for: b.accountID) != nil)
    }
}

// MARK: - Keychain gates for each account

@Suite struct UsageProfileKeychainGateTests {
    @Test func theFifteenMinuteGateIsForEachAccount() async {
        let store = UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)")
        let a = profile(.claude)
        let b = profile(.claude)
        let keychain = KeychainDouble { _ in .unavailable }
        func resolve(_ account: UsageAccountProfile, at date: Date) async -> UsageProfileCredential
        {
            await UsageRegistryReader.profileCredential(
                account, now: date, store: store, hasConsent: { _ in true },
                fileReader: { _ in nil },
                keychainReader: { keychain.read($0) })
        }

        #expect(await resolve(a, at: now) == .missing)
        #expect(await resolve(b, at: now) == .missing)
        // Both accounts were read once: the gate of A does not block B.
        #expect(keychain.queried.count == 2)
        #expect(await resolve(a, at: now.addingTimeInterval(60)) == .missing)
        #expect(keychain.queried.count == 2)
        #expect(await resolve(a, at: now.addingTimeInterval(15 * 60)) == .missing)
        #expect(keychain.queried.count == 3)
        #expect(
            Set(keychain.queried) == [
                UsageOAuthConnector.claudeKeychainService(forProfileFolder: a.folder),
                UsageOAuthConnector.claudeKeychainService(forProfileFolder: b.folder),
            ])
    }

    @Test func aDenialStopsLaterReadsForThatAccountOnly() async {
        let store = UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)")
        let a = profile(.claude)
        let b = profile(.claude)
        let deniedService = UsageOAuthConnector.claudeKeychainService(forProfileFolder: a.folder)
        let keychain = KeychainDouble { $0 == deniedService ? .denied : .unavailable }
        func resolve(_ account: UsageAccountProfile, at date: Date) async -> UsageProfileCredential
        {
            await UsageRegistryReader.profileCredential(
                account, now: date, store: store, hasConsent: { _ in true },
                fileReader: { _ in nil },
                keychainReader: { keychain.read($0) })
        }

        _ = await resolve(a, at: now)
        _ = await resolve(a, at: now.addingTimeInterval(3_600))
        #expect(keychain.queried == [deniedService])
        _ = await resolve(b, at: now)
        _ = await resolve(b, at: now.addingTimeInterval(3_600))
        #expect(keychain.queried.count == 3)
        // Disconnect of A clears its denial.
        await store.removeTransientExternalCredential(for: a.accountID)
        _ = await resolve(a, at: now.addingTimeInterval(7_200))
        #expect(keychain.queried.count == 4)
    }

    @Test func theDefaultAccountGateIsUnchanged() async {
        let store = UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)")
        let reads = Counter()
        let first = await store.refreshClaudeKeychainCredential(
            now: now,
            keychainReader: {
                reads.increment()
                return .credential(claudeCredentials(token: "default"))
            })
        #expect(first != nil)
        #expect(await store.transientExternalCredential(for: .claude) == first)
        #expect(
            await store.transientExternalCredential(for: UsageAccountID(provider: .claude))
                == first)
        #expect(!(await store.claimKeychainRefresh(for: .claude, now: now.addingTimeInterval(60))))
        #expect(reads.value == 1)
    }
}

// MARK: - Connected reads

@Suite struct UsageProfileConnectedReadTests {
    @Test func eachRequestCarriesOnlyItsOwnTokenToTheFixedHost() async {
        let transport = RecordingTransport()
        let claude = profile(.claude)
        let codex = profile(.codex)
        let tokens = [claude.id: "claude-token", codex.id: "codex-token"]
        let reader = UsageAccountReader(
            readCodex: { _ in nil }, readClaude: { _, _ in [] },
            hasConsent: { _ in true },
            resolveCredential: { profile, _ in .token(envelope(tokens[profile.id]!)) },
            httpClients: UsageAccountHTTPClients(make: { transport.client() }))

        let result = await reader.read(
            [claude, codex], enabled: [.claude, .codex],
            connected: [claude.accountID, codex.accountID], now: now)

        #expect(
            transport.requests.sorted { ($0.host ?? "") < ($1.host ?? "") } == [
                .init(host: "api.anthropic.com", authorization: "Bearer claude-token"),
                .init(host: "chatgpt.com", authorization: "Bearer codex-token"),
            ])
        #expect(result.readings.count == 2)
        #expect(result.readings.allSatisfy { $0.snapshot.source == .providerAPI })
        #expect(
            Set(result.readings.map(\.snapshot.account)) == [claude.accountID, codex.accountID])
    }

    @Test func twoClaudeAccountsSendTwoDifferentTokens() async {
        let transport = RecordingTransport()
        let a = profile(.claude)
        let b = profile(.claude)
        let tokens = [a.id: "token-a", b.id: "token-b"]
        let reader = UsageAccountReader(
            readCodex: { _ in nil }, readClaude: { _, _ in [] },
            hasConsent: { _ in true },
            resolveCredential: { profile, _ in .token(envelope(tokens[profile.id]!)) },
            httpClients: UsageAccountHTTPClients(make: { transport.client() }))

        _ = await reader.read(
            [a, b], enabled: [.claude], connected: [a.accountID, b.accountID], now: now)

        #expect(
            transport.requests.map(\.authorization) == ["Bearer token-a", "Bearer token-b"])
        #expect(transport.requests.allSatisfy { $0.host == "api.anthropic.com" })
    }

    @Test func aContextForOneAccountGivesNilForAnyOtherProvider() {
        let context = UsageAccountReader.connectedContext(
            for: UsageAccountID(provider: .claude, profileID: UUID()), credential: "secret",
            http: .noop, now: now)
        #expect(context.credential(.claude) == "secret")
        #expect(context.credential(.codex) == nil)
        #expect(context.credential(.cursor) == nil)
        #expect(context.readFile(".claude/settings.json") == nil)
        #expect(context.cookieHeader(.claude) == nil)
    }

    @Test func anAccountWithoutConsentSendsNoRequest() async {
        let transport = RecordingTransport()
        let account = profile(.codex)
        let reader = UsageAccountReader(
            readCodex: { _ in nil }, readClaude: { _, _ in [] },
            hasConsent: { _ in false },
            resolveCredential: { _, _ in
                Issue.record("resolved a credential without consent")
                return .token(envelope("x"))
            },
            httpClients: UsageAccountHTTPClients(make: { transport.client() }))

        let result = await reader.read(
            [account], enabled: [.codex], connected: [account.accountID], now: now)

        #expect(transport.requests.isEmpty)
        #expect(result.readings.isEmpty)
    }

    @Test func a429ForAccountADoesNotGateAccountB() async {
        let transport = RecordingTransport(statusByToken: ["token-a": 429])
        let a = profile(.claude)
        let b = profile(.claude)
        let tokens = [a.id: "token-a", b.id: "token-b"]
        let reader = UsageAccountReader(
            readCodex: { _ in nil }, readClaude: { _, _ in [] },
            hasConsent: { _ in true },
            resolveCredential: { profile, _ in .token(envelope(tokens[profile.id]!)) },
            httpClients: UsageAccountHTTPClients(make: { transport.client() }))
        let both: Set<UsageAccountID> = [a.accountID, b.accountID]

        let first = await reader.read([a, b], enabled: [.claude], connected: both, now: now)
        #expect(first.failedConnected == [a.accountID])
        #expect(first.readings.map(\.snapshot.account) == [b.accountID])

        let second = await reader.read([a, b], enabled: [.claude], connected: both, now: now)
        // A is gated in its own client (no second request); B asks again.
        #expect(
            transport.requests.map(\.authorization) == [
                "Bearer token-a", "Bearer token-b", "Bearer token-b",
            ])
        #expect(second.failedConnected == [a.accountID])
        #expect(second.readings.map(\.snapshot.account) == [b.accountID])
    }

    @Test func anAuthenticationRejectionFallsBackToTheLocalFiles() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "rafu-profile-connected-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: folder.appending(path: "sessions"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let account = UsageAccountProfile(id: UUID(), kind: .codex, folder: folder.path)
        let transport = RecordingTransport(statusByToken: ["bad": 401])
        let rollout =
            #"{"payload":{"rate_limits":{"primary":{"used_percent":12,"window_minutes":300}}}}"#
        let reader = UsageAccountReader(
            readCodex: { _ in (rollout, now) }, readClaude: { _, _ in [] },
            hasConsent: { _ in true },
            resolveCredential: { _, _ in .token(envelope("bad")) },
            httpClients: UsageAccountHTTPClients(make: { transport.client() }))

        let result = await reader.read(
            [account], enabled: [.codex], connected: [account.accountID], now: now)

        let reading = try #require(result.readings.first)
        #expect(reading.snapshot.source == .localReport)
        #expect(result.failedConnected.isEmpty)
    }

    @Test func atMostSixConnectedAccountsAreReadWithTheNetwork() async {
        let transport = RecordingTransport()
        let accounts = (0..<8).map { _ in profile(.claude) }
        let reader = UsageAccountReader(
            readCodex: { _ in nil }, readClaude: { _, _ in [] },
            hasConsent: { _ in true },
            resolveCredential: { _, _ in .token(envelope("t")) },
            httpClients: UsageAccountHTTPClients(make: { transport.client() }))

        _ = await reader.read(
            accounts, enabled: [.claude], connected: Set(accounts.map(\.accountID)), now: now)

        #expect(transport.requests.count == 6)
    }

    @Test func anAnswerWithNoLimitWindowsShowsTheLocalNumbersAndSaysSo() async throws {
        // An answer with no lane and no credit block at all.
        let transport = RecordingTransport()
        transport.forcedBody.withLock { $0 = "{}" }
        #expect(throws: ClaudeOAuthStrategyError.noLimitWindows) {
            try ClaudeOAuthStrategy.parseUsage(Data("{}".utf8))
        }
        let account = profile(.claude)
        let reader = UsageAccountReader(
            readCodex: { _ in nil }, readClaude: { _, _ in [] },
            hasConsent: { _ in true },
            resolveCredential: { _, _ in .token(envelope("t")) },
            httpClients: UsageAccountHTTPClients(make: { transport.client() }))

        let result = await reader.read(
            [account], enabled: [.claude], connected: [account.accountID], now: now)

        #expect(result.noLimitAccounts == [account.accountID])
        #expect(result.failedConnected.isEmpty)
        #expect(result.readings.allSatisfy { $0.snapshot.source != .providerAPI })
        #expect(UsageAccountConnectText.noLimitWindows.contains("no 5-hour or weekly limit"))
        // The default account keeps its rule: no fallback on this answer.
        #expect(!ClaudeOAuthStrategy().shouldFallback(on: ClaudeOAuthStrategyError.noLimitWindows))
    }

    private static let creditOnlyJSON =
        #"{"five_hour":null,"seven_day":null,"limits":[],"spend":{"enabled":true,"limit":{"amount_minor":15000,"currency":"USD","exponent":2},"used":{"amount_minor":0,"currency":"USD","exponent":2}}}"#

    private func creditReader(
        transport: RecordingTransport, localLines: [String] = []
    ) -> UsageAccountReader {
        UsageAccountReader(
            readCodex: { _ in nil }, readClaude: { _, _ in localLines },
            hasConsent: { _ in true },
            resolveCredential: { _, _ in .token(envelope("t")) },
            httpClients: UsageAccountHTTPClients(make: { transport.client() }))
    }

    @Test func aCreditOnlyAnswerGivesAReadingWithTheCreditLineAndNoLocalFiles() async throws {
        let transport = RecordingTransport()
        transport.forcedBody.withLock { $0 = Self.creditOnlyJSON }
        let account = profile(.claude)

        let result = await creditReader(transport: transport).read(
            [account], enabled: [.claude], connected: [account.accountID], now: now)

        #expect(result.noLimitAccounts == [account.accountID])
        #expect(result.failedConnected.isEmpty)
        let reading = try #require(result.readings.first)
        #expect(result.readings.count == 1)
        #expect(reading.snapshot.account == account.accountID)
        #expect(reading.snapshot.windows.isEmpty)
        #expect(reading.snapshot.costLine?.hasPrefix("Usage credits ") == true)
        #expect(reading.snapshot.costLine?.contains("150") == true)
        #expect(reading.observedAt == now)
    }

    @Test func aCreditOnlyAnswerPutsTheCreditLineOnTheLocalReading() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "rafu-profile-credit-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(
            at: folder.appending(path: "projects"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let account = UsageAccountProfile(id: UUID(), kind: .claude, folder: folder.path)
        let transport = RecordingTransport()
        transport.forcedBody.withLock { $0 = Self.creditOnlyJSON }
        let line =
            #"{"timestamp":"2027-01-15T07:00:00.000Z","message":{"usage":{"input_tokens":5,"output_tokens":7}}}"#

        let result = await creditReader(transport: transport, localLines: [line]).read(
            [account], enabled: [.claude], connected: [account.accountID], now: now)

        #expect(result.noLimitAccounts == [account.accountID])
        let reading = try #require(result.readings.first)
        #expect(result.readings.count == 1)
        #expect(reading.snapshot.source == .localEstimate)
        #expect(reading.snapshot.windows.count == 2)
        #expect(reading.snapshot.account == account.accountID)
        #expect(reading.snapshot.costLine?.hasPrefix("Usage credits ") == true)
    }
}

// MARK: - Eligibility and the words of Settings

@Suite struct UsageProfileConnectRuleTests {
    @Test func onlyASubscriptionOrChatGPTSignInMayConnect() {
        typealias Rule = UsageAccountConnectRule
        #expect(
            Rule.isEligible(
                kind: .claude,
                status: AgentProfileStatus(state: .signedIn, kindWord: "Subscription")))
        #expect(
            Rule.isEligible(
                kind: .codex, status: AgentProfileStatus(state: .signedIn, kindWord: "ChatGPT")))
        // A gateway, Console or API key sign-in has no kind word.
        #expect(!Rule.isEligible(kind: .claude, status: AgentProfileStatus(state: .signedIn)))
        #expect(!Rule.isEligible(kind: .codex, status: AgentProfileStatus(state: .signedIn)))
        #expect(
            !Rule.isEligible(
                kind: .codex, status: AgentProfileStatus(state: .signedIn, kindWord: "Subscription")
            ))
        #expect(
            !Rule.isEligible(
                kind: .claude, status: AgentProfileStatus(state: .expired, kindWord: "Subscription")
            ))
        #expect(!Rule.isEligible(kind: .claude, status: nil))
        #expect(
            UsageAccountConnectText.notEligible == "Exact percent is for a subscription sign-in.")
    }

    @MainActor
    @Test func settingsDoesNotConnectAProfileThatIsNotASubscription() async {
        let suite = TestDefaultsSuite.name("UsageProfileConnectRule")
        defer { TestDefaultsSuite.remove(suite) }
        let consent = UsageNetworkConsentStore(suiteName: suite)
        let loads = Counter()
        let connector = UsageOAuthConnector(
            credentialLoader: { _, _ in .failed(.credentialsUnavailable) },
            credentialStore: UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)"),
            consentStore: consent,
            profileCredentialLoader: { _, _ in
                loads.increment()
                return .credential(
                    UsageExternalCredentialEnvelope.parse(envelope("t"))!, cacheTransiently: false)
            })
        let model = UsageSettingsModel(
            descriptors: [], enableStore: UsageEnableStore(suiteName: suite),
            oauthConnector: connector, stripOrderStore: UsageStripOrderStore(suiteName: suite))
        let account = profile(.claude)

        await model.connect(profile: account, status: AgentProfileStatus(state: .signedIn))
        #expect(loads.value == 0)
        #expect(model.accountConnectionState(for: account.accountID) == .disconnected)

        await model.connect(
            profile: account,
            status: AgentProfileStatus(state: .signedIn, kindWord: "Subscription"))
        #expect(loads.value == 1)
        #expect(model.accountConnectionState(for: account.accountID) == .connected)

        await model.disconnect(account: account.accountID)
        #expect(model.accountConnectionState(for: account.accountID) == .disconnected)
        #expect(!consent.hasConsent(for: account.accountID))
    }

    @Test func theDisclosureNamesTheProfileAndTheKeychainTool() {
        let claude = UsageAccountConnectText.disclosure(kind: .claude, profileName: "Personal")
        #expect(claude.contains("Personal"))
        #expect(
            claude.contains(
                "Rafu reads the item with the macOS program /usr/bin/security, as Claude Code does, so macOS does not ask you."
            ))
        #expect(claude.contains("at most once in 15 minutes"))
        #expect(claude.contains("Disconnect stops this."))
        #expect(claude.contains("api.anthropic.com"))
        let codex = UsageAccountConnectText.disclosure(kind: .codex, profileName: "Work")
        #expect(codex.contains("Work"))
        #expect(codex.contains("chatgpt.com"))
        #expect(!codex.contains("Keychain"))
    }
}

// MARK: - The notch model: turn ends, stale numbers and Disconnect

/// One enabled Claude descriptor with no strategy, so the profile accounts
/// of Claude are read and the default account shows nothing.
@MainActor
private func enabledRegistry() -> UsageRegistryReader {
    UsageRegistryReader(
        descriptors: [
            UsageProviderDescriptor(
                id: .claude, displayName: "Claude", authPattern: .localZeroConfig,
                disclosure: "fixture", defaultEnabled: true, makeStrategies: { _ in [] })
        ],
        makeContext: { now in
            UsageFetchContext(
                now: now, readFile: { _ in nil }, http: .noop, credential: { _ in nil },
                cookieHeader: { _ in nil })
        },
        isEnabled: { _ in true },
        resolveCredentials: { _, _ in [:] },
        hasNetworkConsent: { _ in false })
}

@MainActor
@Suite struct UsageProfileNotchModelTests {
    private static func connectedModel(
        _ profiles: [AgentProfile], transport: RecordingTransport,
        connected: Set<UUID>? = nil
    ) -> NotchCompanionModel {
        let tokens = Dictionary(
            uniqueKeysWithValues: profiles.map { ($0.id, "token-\($0.name)") })
        let connectedIDs = connected ?? Set(profiles.map(\.id))
        let model = NotchCompanionModel()
        model.usageProfiles = { profiles }
        model.usageReader = enabledRegistry()
        model.usageAccountReader = UsageAccountReader(
            readCodex: { _ in nil }, readClaude: { _, _ in [] },
            hasConsent: { account in account.profileID.map(connectedIDs.contains) ?? false },
            resolveCredential: { profile, _ in .token(envelope(tokens[profile.id]!)) },
            httpClients: UsageAccountHTTPClients(make: { transport.client() }))
        return model
    }

    @Test func aTurnEndOfANodeOnProfileARefreshesOnlyA() async throws {
        let a = AgentProfile(kind: .claude, name: "A", configDirectory: "/tmp/rafu-test-a")
        let b = AgentProfile(kind: .claude, name: "B", configDirectory: "/tmp/rafu-test-b")
        let transport = RecordingTransport()
        let model = Self.connectedModel([a, b], transport: transport)
        let start = Date(timeIntervalSince1970: 5_000)
        var clock = start
        model.usageNow = { clock }
        model.usageSurfaceOverrideForTesting = true
        let accountA = UsageAccountID(provider: .claude, profileID: a.id)
        let accountB = UsageAccountID(provider: .claude, profileID: b.id)
        let session = UsageTurnEndSession(provider: .claude, sessionID: "session-a")
        model.usageTurnEndAccountsOverride = { sessions in
            sessions.contains(session) ? [accountA] : []
        }

        await model.refreshUsage(force: true)?.value
        #expect(transport.requests.count == 2)
        #expect(Set(model.usageAccountSnapshots.map(\.account)) == [accountA, accountB])

        clock = start.addingTimeInterval(100)
        model.agentTurnsEnded([.claude], sessions: [session])
        #expect(model.usageSchedule.turnEndAccounts == [accountA])
        clock = start.addingTimeInterval(120)
        model.usageWakeFired()
        #expect(model.isUsageRefreshing)
        await model.refreshUsage(force: true)?.value

        #expect(
            transport.requests.map(\.authorization) == [
                "Bearer token-A", "Bearer token-B", "Bearer token-A",
            ])
        // B was not read and keeps its numbers.
        #expect(Set(model.usageAccountSnapshots.map(\.account)) == [accountA, accountB])
        #expect(model.usageSchedule.turnEndAccounts.isEmpty)
    }

    @Test func aFailedExactReadKeepsTheLastNumbersAsStale() async throws {
        let a = AgentProfile(kind: .claude, name: "A", configDirectory: "/tmp/rafu-test-a")
        let transport = RecordingTransport()
        let model = Self.connectedModel([a], transport: transport)
        let start = Date(timeIntervalSince1970: 5_000)
        var clock = start
        model.usageNow = { clock }
        let account = UsageAccountID(provider: .claude, profileID: a.id)

        await model.refreshUsage(force: true)?.value
        #expect(model.usageAccountCard(for: account)?.isStale == false)
        #expect(model.usageAccountCard(for: account)?.hasNetworkConsent == true)

        transport.forcedStatus.withLock { $0 = 500 }
        clock = start.addingTimeInterval(600)
        await model.refreshUsage(force: true)?.value
        let card = try #require(model.usageAccountCard(for: account))
        #expect(card.isStale)
        #expect(card.snapshot.source == .providerAPI)
        #expect(card.observedAt == start)

        // After six hours the stale numbers go.
        clock = start.addingTimeInterval(6 * 60 * 60 + 60)
        await model.refreshUsage(force: true)?.value
        #expect(model.usageAccountCard(for: account) == nil)
    }

    @Test func disconnectOfOneAccountKeepsTheOtherSnapshot() async {
        let a = AgentProfile(kind: .claude, name: "A", configDirectory: "/tmp/rafu-test-a")
        let b = AgentProfile(kind: .claude, name: "B", configDirectory: "/tmp/rafu-test-b")
        let transport = RecordingTransport()
        let model = Self.connectedModel([a, b], transport: transport)
        let accountA = UsageAccountID(provider: .claude, profileID: a.id)
        let accountB = UsageAccountID(provider: .claude, profileID: b.id)
        await model.refreshUsage(force: true)?.value

        model.usageAccountDisconnected(accountA)

        #expect(model.usageAccountCard(for: accountA) == nil)
        #expect(model.usageAccountCard(for: accountB)?.snapshot.source == .providerAPI)
        #expect(model.usageAccountConsentIDs == [accountB])
    }

    @Test func anAccountWithoutConsentSendsNoRequestFromTheModel() async {
        let a = AgentProfile(kind: .claude, name: "A", configDirectory: "/tmp/rafu-test-a")
        let transport = RecordingTransport()
        let model = Self.connectedModel([a], transport: transport, connected: [])
        await model.refreshUsage(force: true)?.value

        #expect(transport.requests.isEmpty)
        #expect(model.usageAccountSnapshots.isEmpty)
    }

    @Test func aMissingSignInSaysConnectAgainAndDisconnectDropsTheClient() async {
        let a = AgentProfile(kind: .claude, name: "A", configDirectory: "/tmp/rafu-test-a")
        let made = Counter()
        let model = NotchCompanionModel()
        model.usageProfiles = { [a] }
        model.usageReader = enabledRegistry()
        let clients = UsageAccountHTTPClients(make: {
            made.increment()
            // A new instance each time (`.noop` is one shared instance).
            return UsageHTTPClient(transport: { _ in throw UsageHTTPError.transportFailure })
        })
        model.usageAccountReader = UsageAccountReader(
            readCodex: { _ in nil }, readClaude: { _, _ in [] },
            hasConsent: { _ in true },
            resolveCredential: { _, _ in .missing },
            httpClients: clients)
        let account = UsageAccountID(provider: .claude, profileID: a.id)

        await model.refreshUsage(force: true)?.value

        #expect(model.usageAccountMissingIDs == [account])
        #expect(
            UsageAccountConnectText.connectedState(missing: true, noLimit: false)
                == UsageAccountConnectText.notFound)
        #expect(UsageAccountConnectText.notFound.hasPrefix("Connect again"))
        #expect(
            UsageAccountConnectText.connectedState(missing: false, noLimit: false)
                == UsageAccountConnectText.connected)

        let first = clients.client(for: account)
        #expect(clients.client(for: account) === first)
        model.usageAccountDisconnected(account)
        #expect(model.usageAccountMissingIDs.isEmpty)
        // Disconnect drops the client, and with it the 429 gate.
        #expect(clients.client(for: account) !== first)
        #expect(made.value == 2)
    }
}

// MARK: - Consent checks around the Keychain read, and Connects at once

/// Holds each caller until `count` callers wait, then lets them all go.
private actor Barrier {
    private let count: Int
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(count: Int) { self.count = count }

    func arrive() async {
        if waiting.count + 1 >= count {
            for continuation in waiting { continuation.resume() }
            waiting = []
            return
        }
        await withCheckedContinuation { waiting.append($0) }
    }
}

private final class Flag: Sendable {
    private let storage: Mutex<Bool>
    init(_ value: Bool) { storage = Mutex(value) }
    var value: Bool {
        get { storage.withLock { $0 } }
        set { storage.withLock { $0 = newValue } }
    }
}

@Suite struct UsageProfileConsentRaceTests {
    @Test func noConsentMeansNoKeychainRead() async {
        let store = UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)")
        let keychain = KeychainDouble { _ in .credential(claudeCredentials(token: "t")) }
        let result = await UsageRegistryReader.profileCredential(
            profile(.claude), now: now, store: store, hasConsent: { _ in false },
            fileReader: { _ in nil }, keychainReader: { keychain.read($0) })
        #expect(result == .unavailable)
        #expect(keychain.queried.isEmpty)
    }

    @Test func consentGoneDuringTheKeychainReadDropsTheMemoryCopy() async {
        let store = UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)")
        let consent = Flag(true)
        let account = profile(.claude)
        // The person disconnects while macOS shows its prompt.
        let keychain = KeychainDouble { _ in
            consent.value = false
            return .credential(claudeCredentials(token: "late"))
        }
        let result = await UsageRegistryReader.profileCredential(
            account, now: now, store: store, hasConsent: { _ in consent.value },
            fileReader: { _ in nil }, keychainReader: { keychain.read($0) })
        #expect(result == .unavailable)
        #expect(keychain.queried.count == 1)
        #expect(await store.transientExternalCredential(for: account.accountID) == nil)
    }

    @Test func disconnectDuringTheReadLeavesNoMemoryCopyForAProfile() async {
        let suite = TestDefaultsSuite.name("UsageProfileConsentRace")
        defer { TestDefaultsSuite.remove(suite) }
        let consent = UsageNetworkConsentStore(suiteName: suite)
        let store = UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)")
        let connector = UsageOAuthConnector(
            credentialLoader: { _, _ in .failed(.credentialsUnavailable) },
            credentialStore: store, consentStore: consent)
        let account = profile(.claude)
        consent.setConsent(true, for: account.accountID)
        let result = await UsageRegistryReader.profileCredential(
            account, now: now, store: store, hasConsent: { consent.hasConsent(for: $0) },
            fileReader: { _ in nil },
            keychainReader: { _ in
                // The store is free during the read, so this does not wait.
                await connector.disconnect(account: account.accountID)
                return .credential(claudeCredentials(token: "late"))
            })
        #expect(result == .unavailable)
        #expect(await store.transientExternalCredential(for: account.accountID) == nil)
    }

    @Test func disconnectDuringTheReadLeavesNoMemoryCopyForTheDefaultAccount() async {
        let suite = TestDefaultsSuite.name("UsageProfileConsentRace")
        defer { TestDefaultsSuite.remove(suite) }
        let consent = UsageNetworkConsentStore(suiteName: suite)
        let store = UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)")
        let connector = UsageOAuthConnector(
            credentialLoader: { _, _ in .failed(.credentialsUnavailable) },
            credentialStore: store, consentStore: consent)
        consent.setConsent(true, for: .claude)
        let result = await UsageRegistryReader.defaultAccountCredential(
            for: .claude, now: now, store: store, hasConsent: { consent.hasConsent(for: $0) },
            fileReader: { _ in nil },
            keychainReader: {
                await connector.disconnect(.claude)
                return .credential(claudeCredentials(token: "late"))
            })
        #expect(result == nil)
        #expect(await store.transientExternalCredential(for: .claude) == nil)
    }

    /// The store alone, with no consent check after the read: a Disconnect
    /// and a new Connect during the read keep the newer state.
    @Test func aReadThatANewerConnectReplacedChangesNothing() async {
        let store = UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)")
        let newer = envelope("newer")
        for late in [
            UsageClaudeKeychainReadResult.credential(claudeCredentials(token: "late")), .denied,
            .unavailable,
        ] {
            await store.removeTransientExternalCredential(for: .claude)
            let result = await store.refreshClaudeKeychainCredential(
                now: now,
                keychainReader: {
                    await store.removeTransientExternalCredential(for: .claude)
                    await store.setTransientExternalCredential(newer, for: .claude)
                    return late
                })
            #expect(result == nil)
            #expect(await store.transientExternalCredential(for: .claude) == newer)
            #expect(!(await store.isKeychainItemMissing(for: UsageAccountID(provider: .claude))))
            #expect(await store.claimKeychainRefresh(for: .claude, now: now))
        }
    }

    @Test func theDefaultAccountReadsFileThenMemoryThenKeychain() async {
        let store = UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)")
        let reads = Counter()
        func token(
            _ id: UsageProviderID, consent: Bool = true, file: String? = nil, at date: Date = now
        ) async -> String? {
            let encoded = await UsageRegistryReader.defaultAccountCredential(
                for: id, now: date, store: store, hasConsent: { _ in consent },
                fileReader: { _ in file },
                keychainReader: {
                    reads.increment()
                    return .credential(claudeCredentials(token: "keychain"))
                })
            return encoded.flatMap { UsageExternalCredentialEnvelope.parse($0)?.accessToken }
        }
        #expect(await token(.claude, consent: false, file: claudeCredentials(token: "file")) == nil)
        #expect(await token(.codex) == nil)
        #expect(await token(.claude, file: claudeCredentials(token: "file")) == "file")
        #expect(reads.value == 0)
        #expect(await token(.claude) == "keychain")
        #expect(reads.value == 1)
        // The memory copy serves the next refresh.
        #expect(await token(.claude, at: now.addingTimeInterval(1)) == "keychain")
        #expect(reads.value == 1)
    }

    @Test func twoConnectsAtOnceCannotPassTheLimit() async {
        let suite = TestDefaultsSuite.name("UsageProfileConsentRace")
        defer { TestDefaultsSuite.remove(suite) }
        let consent = UsageNetworkConsentStore(suiteName: suite)
        consent.setConsent(true, for: .claude)
        consent.setConsent(true, for: .codex)
        for _ in 0..<3 {
            consent.setConsent(true, for: UsageAccountID(provider: .claude, profileID: UUID()))
        }
        let barrier = Barrier(count: 2)
        let connector = UsageOAuthConnector(
            credentialLoader: { _, _ in .failed(.credentialsUnavailable) },
            credentialStore: UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)"),
            consentStore: consent,
            profileCredentialLoader: { _, _ in
                // Both Connects passed the first count before either records.
                await barrier.arrive()
                return .credential(
                    UsageExternalCredentialEnvelope.parse(envelope("t"))!, cacheTransiently: true)
            })
        let first = profile(.claude)
        let second = profile(.codex)

        async let a = connector.connect(profile: first, now: now)
        async let b = connector.connect(profile: second, now: now)
        let outcomes = await [a, b]

        #expect(outcomes.filter { $0 == .connected }.count == 1)
        #expect(outcomes.filter { $0 == .failed(.accountLimitReached) }.count == 1)
        #expect(consent.connectedProfileAccounts().count == 4)
    }
}
