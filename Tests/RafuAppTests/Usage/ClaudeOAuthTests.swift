import Foundation
import RafuCore
import Synchronization
import Testing

@testable import RafuApp

private func claudeOAuthContext(
    now: Date = Date(timeIntervalSince1970: 1_800_000_000),
    http: UsageHTTPClient = .noop,
    credential: String? = nil,
    reads: ClaudeSynchronousCounter? = nil
) -> UsageFetchContext {
    UsageFetchContext(
        now: now,
        readFile: { _ in
            reads?.increment()
            return nil
        },
        http: http,
        credential: { id in id == .claude ? credential : nil },
        cookieHeader: { _ in nil })
}

private func claudeEnvelope(token: String, expiresAt: Date) -> String {
    guard
        let encoded = UsageExternalCredentialEnvelope(
            accessToken: token, accountID: nil, expiresAt: expiresAt
        ).encoded()
    else { fatalError("test envelope must encode") }
    return encoded
}

private func claudeCredentials(token: String, expiresAt: Date) -> String {
    let milliseconds = Int64(expiresAt.timeIntervalSince1970 * 1_000)
    return """
        {
          "claudeAiOauth": {
            "accessToken": "\(token)",
            "refreshToken": "must-not-cross-the-bridge",
            "expiresAt": \(milliseconds),
            "scopes": ["user:profile"]
          }
        }
        """
}

private actor ClaudeRequestRecorder {
    private(set) var request: URLRequest?

    func record(_ request: URLRequest) {
        self.request = request
    }
}

private actor ClaudeAttemptCounter {
    private(set) var count = 0

    func increment() {
        count += 1
    }
}

private final class ClaudeSynchronousCounter: Sendable {
    private let countStorage = Mutex(0)

    var count: Int { countStorage.withLock { $0 } }

    func increment() {
        countStorage.withLock { $0 += 1 }
    }
}

private struct ClaudeFixtureLocalStrategy: UsageFetchStrategy {
    let id = "claude.fixture-local"
    let attempts: ClaudeAttemptCounter

    func isAvailable(_ context: UsageFetchContext) async -> Bool { true }

    func fetch(_ context: UsageFetchContext) async throws -> UsageSnapshot {
        await attempts.increment()
        return UsageSnapshot(
            providerID: .claude,
            windows: [UsageWindow(label: "local", percent: nil, tokens: 123, resetsAt: nil)],
            costLine: nil,
            identity: nil)
    }

    func shouldFallback(on error: Error) -> Bool { false }
}

private struct ClaudeHostileTransportError: Error, CustomStringConvertible, Sendable {
    let description: String
}

enum ClaudeInvalidFile: CaseIterable, Sendable {
    case absent
    case malformed
    case expired

    func contents(now: Date) -> String? {
        switch self {
        case .absent:
            nil
        case .malformed:
            #"{"claudeAiOauth":{"accessToken":42}}"#
        case .expired:
            claudeCredentials(token: "expired-file-token", expiresAt: now.addingTimeInterval(-1))
        }
    }
}

private let claudeUsageFixture = """
    {
      "five_hour": {
        "utilization": 12.5,
        "resets_at": "2026-07-23T12:00:00.000Z"
      },
      "seven_day": {
        "utilization": 30,
        "resets_at": "2026-07-29T00:00:00.000Z"
      },
      "limits": [
        {
          "kind": "weekly_scoped", "group": "weekly", "percent": 9,
          "resets_at": "2026-07-29T00:00:00.000Z",
          "scope": { "model": null }
        },
        {
          "kind": "weekly_scoped", "group": "weekly", "percent": 5,
          "resets_at": "2026-07-29T00:00:00.000Z",
          "is_active": false,
          "scope": { "model": { "id": "claude-fable", "display_name": "Fable" } }
        },
        {
          "kind": "weekly_scoped", "group": "weekly", "percent": 6,
          "resets_at": "2026-07-29T00:00:00.000Z",
          "scope": { "model": { "id": "claude-fable", "display_name": "Fable" } }
        },
        {
          "kind": "weekly_scoped", "group": "weekly", "percent": 7,
          "resets_at": "2026-07-29T00:00:00.000Z",
          "scope": { "model": { "id": "claude-other", "display_name": "Other" } }
        }
      ]
    }
    """

@Test("Claude CLI parser copies only the access token and millisecond expiry into an envelope")
func claudeCredentialParserProducesMinimalEnvelope() throws {
    let expiry = Date(timeIntervalSince1970: 1_800_000_123)
    let envelope = try #require(
        UsageExternalCredentialParser.claude(
            contents: claudeCredentials(token: "file-token", expiresAt: expiry)))

    #expect(envelope.accessToken == "file-token")
    #expect(envelope.accountID == nil)
    #expect(envelope.expiresAt == expiry)
    let encoded = try #require(envelope.encoded())
    #expect(!encoded.contains("refresh"))
    #expect(!encoded.contains("scopes"))
}

@Test("Claude Connect accepts a valid CLI file without reading Claude Code Keychain")
func claudeConnectorValidFileNeverReadsKeychain() async throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let suite = TestDefaultsSuite.name("ClaudeConnectorTests")
    defer { TestDefaultsSuite.remove(suite) }
    let consent = UsageNetworkConsentStore(suiteName: suite)
    let credentialStore = UsageCredentialStore(servicePrefix: "test.claude.\(UUID().uuidString)")
    let keychainReads = ClaudeSynchronousCounter()
    let connector = UsageOAuthConnector(
        credentialFileReader: { id in
            id == .claude
                ? claudeCredentials(
                    token: "file-token", expiresAt: now.addingTimeInterval(3_600))
                : nil
        },
        claudeKeychainReader: {
            keychainReads.increment()
            return .credential("must-not-be-read")
        },
        credentialStore: credentialStore,
        consentStore: consent)

    #expect(await connector.connect(.claude, now: now) == .connected)
    #expect(keychainReads.count == 0)
    #expect(consent.hasConsent(for: .claude))
    #expect(await credentialStore.transientExternalCredential(for: .claude) == nil)
}

@Test(
    "Claude Connect reads Claude Code Keychain exactly once after an absent, malformed, or expired file",
    arguments: ClaudeInvalidFile.allCases)
func claudeConnectorFallsBackToKeychainExactlyOnce(condition: ClaudeInvalidFile) async throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let suite = TestDefaultsSuite.name("ClaudeConnectorTests")
    defer { TestDefaultsSuite.remove(suite) }
    let consent = UsageNetworkConsentStore(suiteName: suite)
    let credentialStore = UsageCredentialStore(servicePrefix: "test.claude.\(UUID().uuidString)")
    let keychainReads = ClaudeSynchronousCounter()
    let connector = UsageOAuthConnector(
        credentialFileReader: { id in id == .claude ? condition.contents(now: now) : nil },
        claudeKeychainReader: {
            keychainReads.increment()
            return .credential(
                claudeCredentials(
                    token: "keychain-token", expiresAt: now.addingTimeInterval(3_600)))
        },
        credentialStore: credentialStore,
        consentStore: consent)

    #expect(await connector.connect(.claude, now: now) == .connected)
    #expect(keychainReads.count == 1)
    #expect(consent.hasConsent(for: .claude))
    let cached = try #require(
        await credentialStore.transientExternalCredential(for: .claude))
    #expect(UsageExternalCredentialEnvelope.parse(cached)?.accessToken == "keychain-token")
}

@Test("A failed Claude Connect leaves neither network consent nor transient credentials")
func claudeConnectorFailureLeavesNoAuthority() async {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let suite = TestDefaultsSuite.name("ClaudeConnectorTests")
    defer { TestDefaultsSuite.remove(suite) }
    let consent = UsageNetworkConsentStore(suiteName: suite)
    let credentialStore = UsageCredentialStore(servicePrefix: "test.claude.\(UUID().uuidString)")
    let preexisting = claudeEnvelope(
        token: "old-token", expiresAt: now.addingTimeInterval(3_600))
    _ = await credentialStore.setTransientExternalCredential(preexisting, for: .claude)
    consent.setConsent(true, for: .claude)
    let connector = UsageOAuthConnector(
        credentialFileReader: { _ in nil },
        claudeKeychainReader: { .unavailable },
        credentialStore: credentialStore,
        consentStore: consent)

    #expect(
        await connector.connect(.claude, now: now) == .failed(.credentialsUnavailable))
    #expect(!consent.hasConsent(for: .claude))
    #expect(await credentialStore.transientExternalCredential(for: .claude) == nil)
}

@Test("Claude Connect reports Keychain denial as a fixed redacted issue")
func claudeConnectorRedactsKeychainDenial() async {
    let suite = TestDefaultsSuite.name("ClaudeConnectorTests")
    defer { TestDefaultsSuite.remove(suite) }
    let consent = UsageNetworkConsentStore(suiteName: suite)
    let connector = UsageOAuthConnector(
        credentialFileReader: { _ in nil },
        claudeKeychainReader: { .denied },
        credentialStore: UsageCredentialStore(
            servicePrefix: "test.claude.\(UUID().uuidString)"),
        consentStore: consent)

    #expect(
        await connector.connect(.claude) == .failed(.credentialAccessDenied))
    #expect(!consent.hasConsent(for: .claude))
}

@Test("Claude Disconnect clears transient authority without disabling local usage")
func claudeDisconnectPreservesEnablement() async {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let suite = TestDefaultsSuite.name("ClaudeConnectorTests")
    defer { TestDefaultsSuite.remove(suite) }
    let consent = UsageNetworkConsentStore(suiteName: suite)
    let enable = UsageEnableStore(suiteName: suite)
    let credentialStore = UsageCredentialStore(servicePrefix: "test.claude.\(UUID().uuidString)")
    let connector = UsageOAuthConnector(
        credentialFileReader: { _ in nil },
        claudeKeychainReader: {
            .credential(
                claudeCredentials(
                    token: "keychain-token", expiresAt: now.addingTimeInterval(3_600)))
        },
        credentialStore: credentialStore,
        consentStore: consent)

    #expect(await connector.connect(.claude, now: now) == .connected)
    await connector.disconnect(.claude)

    #expect(!consent.hasConsent(for: .claude))
    #expect(await credentialStore.transientExternalCredential(for: .claude) == nil)
    #expect(enable.isEnabled(.claude, default: true))
}

// MARK: Keychain results of Connect and refresh

@Test("Claude Connect reports a user Keychain denial as the denied issue")
func keychainUserDenialMapsToAccessDenied() async {
    let suite = TestDefaultsSuite.name("ClaudeConnectorTests")
    defer { TestDefaultsSuite.remove(suite) }
    let consent = UsageNetworkConsentStore(suiteName: suite)
    let connector = UsageOAuthConnector(
        credentialFileReader: { _ in nil },
        claudeKeychainReader: { .denied },
        credentialStore: UsageCredentialStore(
            servicePrefix: "test.claude.\(UUID().uuidString)"),
        consentStore: consent)

    #expect(await connector.connect(.claude) == .failed(.credentialAccessDenied))
    #expect(!consent.hasConsent(for: .claude))
}

@Test("Claude Connect keeps the number of any other Keychain failure")
func keychainOtherStatusMapsToKeychainErrorWithStatus() async {
    let suite = TestDefaultsSuite.name("ClaudeConnectorTests")
    defer { TestDefaultsSuite.remove(suite) }
    let consent = UsageNetworkConsentStore(suiteName: suite)
    let connector = UsageOAuthConnector(
        credentialFileReader: { _ in nil },
        claudeKeychainReader: { .keychainError(36) },
        credentialStore: UsageCredentialStore(
            servicePrefix: "test.claude.\(UUID().uuidString)"),
        consentStore: consent)

    #expect(await connector.connect(.claude) == .failed(.keychainError(36)))
    #expect(!consent.hasConsent(for: .claude))
}

@Test("Claude Connect reports the time limit of the Keychain tool")
func keychainTimeLimitMapsToItsOwnIssue() async {
    let suite = TestDefaultsSuite.name("ClaudeConnectorTests")
    defer { TestDefaultsSuite.remove(suite) }
    let consent = UsageNetworkConsentStore(suiteName: suite)
    let connector = UsageOAuthConnector(
        credentialFileReader: { _ in nil },
        claudeKeychainReader: { .timedOut },
        credentialStore: UsageCredentialStore(
            servicePrefix: "test.claude.\(UUID().uuidString)"),
        consentStore: consent)

    #expect(await connector.connect(.claude) == .failed(.keychainTimedOut))
    #expect(!consent.hasConsent(for: .claude))
}

@Test(
    "A refresh read stops after a denial and after any Keychain error, and Connect clears the stop",
    arguments: [UsageClaudeKeychainReadResult.denied, .keychainError(36)])
func refreshStopsAfterAFailure(failure: UsageClaudeKeychainReadResult) async {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let later = now.addingTimeInterval(UsageCredentialStore.keychainRefreshInterval + 1)
    let suite = TestDefaultsSuite.name("ClaudeConnectorTests")
    defer { TestDefaultsSuite.remove(suite) }
    let store = UsageCredentialStore(servicePrefix: "test.claude.\(UUID().uuidString)")
    let reads = ClaudeSynchronousCounter()
    let failing: @Sendable () async -> UsageClaudeKeychainReadResult = {
        reads.increment()
        return failure
    }
    #expect(await store.refreshClaudeKeychainCredential(now: now, keychainReader: failing) == nil)
    #expect(await store.refreshClaudeKeychainCredential(now: later, keychainReader: failing) == nil)
    #expect(reads.count == 1)

    let connector = UsageOAuthConnector(
        credentialFileReader: { _ in nil },
        claudeKeychainReader: {
            .credential(claudeCredentials(token: "t", expiresAt: now.addingTimeInterval(3_600)))
        },
        credentialStore: store,
        consentStore: UsageNetworkConsentStore(suiteName: suite))
    #expect(await connector.connect(.claude, now: now) == .connected)
    #expect(await store.refreshClaudeKeychainCredential(now: later, keychainReader: failing) == nil)
    #expect(reads.count == 2)
}

@Test("One time limit retries after the gate; the second in a row stops; a good read clears it")
func refreshStopsAfterTwoTimeLimits() async {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let step = UsageCredentialStore.keychainRefreshInterval + 1
    let store = UsageCredentialStore(servicePrefix: "test.claude.\(UUID().uuidString)")
    let good = UsageClaudeKeychainReadResult.credential(
        claudeCredentials(token: "t", expiresAt: start.addingTimeInterval(1_000_000)))
    let script: [UsageClaudeKeychainReadResult] = [.timedOut, good, .timedOut, .timedOut, good]
    let reads = ClaudeSynchronousCounter()
    var found: [Bool] = []
    for (index, result) in script.enumerated() {
        let token = await store.refreshClaudeKeychainCredential(
            now: start.addingTimeInterval(Double(index) * step),
            keychainReader: {
                reads.increment()
                return result
            })
        found.append(token != nil)
    }
    // The last read never ran: two time limits in a row came before it.
    #expect(found == [false, true, false, false, false])
    #expect(reads.count == 4)

    // The gate still holds after one time limit, and Disconnect clears the count.
    await store.removeTransientExternalCredential(for: .claude)
    _ = await store.refreshClaudeKeychainCredential(now: start, keychainReader: { .timedOut })
    #expect(!(await store.claimKeychainRefresh(for: .claude, now: start.addingTimeInterval(60))))
    #expect(await store.claimKeychainRefresh(for: .claude, now: start.addingTimeInterval(step)))
}

@Test("Claude OAuth accepts inactive-shaped limits and keeps one window per scoped model")
func claudeOAuthMapsUsageFixture() throws {
    let snapshot = try ClaudeOAuthStrategy.parseUsage(Data(claudeUsageFixture.utf8))

    #expect(snapshot.providerID == .claude)
    #expect(snapshot.source == .providerAPI)
    #expect(snapshot.windows.count == 4)
    #expect(snapshot.windows.map(\.label) == ["5h", "7d", "Fable 7d", "Other 7d"])
    #expect(snapshot.windows.map(\.percent) == [12.5, 30, 5, 7])
    #expect(snapshot.windows.map(\.windowMinutes) == [300, 10_080, 10_080, 10_080])
    #expect(snapshot.windows.allSatisfy { $0.tokens == nil })
    #expect(snapshot.windows[0].resetsAt == Date(timeIntervalSince1970: 1_784_808_000))
    #expect(snapshot.windows[1].resetsAt == Date(timeIntervalSince1970: 1_785_283_200))
    #expect(snapshot.windows[2].resetsAt == Date(timeIntervalSince1970: 1_785_283_200))
    #expect(snapshot.windows[3].resetsAt == Date(timeIntervalSince1970: 1_785_283_200))
}

private let claudeEnterpriseCapture = """
    {"five_hour":null,"seven_day":null,"seven_day_opus":null,"seven_day_sonnet":null,"limits":[],
     "extra_usage":{"credits_ever_enabled":true,"currency":"USD","decimal_places":2,
       "is_enabled":true,"monthly_limit":15000,"spend_limit_reached":false,"used_credits":0,
       "user_disabled":false,"utilization":null,"daily":null,"weekly":null,
       "disabled_reason":null,"credits_can_pay":"x"},
     "spend":{"enabled":true,"percent":0,"severity":"x","disclaimer":"x",
       "limit":{"amount_minor":15000,"currency":"USD","exponent":2},
       "used":{"amount_minor":0,"currency":"USD","exponent":2},
       "cap":{"credits":{"amount_minor":15000,"exponent":2},"money":null},
       "balance":null,"auto_reload":null,"can_purchase_credits":false,"can_toggle":false,
       "disabled_reason":null}}
    """

private func claudeCreditLine(_ json: String) throws -> String? {
    try ClaudeOAuthStrategy.parseUsage(
        Data(json.utf8), locale: Locale(identifier: "en_US")
    ).costLine
}

@Test("A Claude organisation answer with no lane shows the monthly usage credits")
func claudeOrganisationCreditLine() throws {
    let snapshot = try ClaudeOAuthStrategy.parseUsage(
        Data(claudeEnterpriseCapture.utf8), locale: Locale(identifier: "en_US"))

    #expect(snapshot.windows.isEmpty)
    #expect(snapshot.costLine == "Usage credits $0.00 / $150.00")
    #expect(snapshot.source == .providerAPI)
    #expect(snapshot.renderable)
}

@Test("Claude credits fall back to extra_usage, and no credit block still throws")
func claudeCreditFallbackAndNone() throws {
    let extraOnly =
        #"{"five_hour":null,"extra_usage":{"is_enabled":true,"monthly_limit":15000,"used_credits":2550,"currency":"USD","decimal_places":2}}"#
    #expect(try claudeCreditLine(extraOnly) == "Usage credits $25.50 / $150.00")
    // A disabled `spend` block hands over to `extra_usage`.
    let spendDisabled =
        #"{"spend":{"enabled":false,"limit":{"amount_minor":1,"currency":"USD","exponent":2},"used":{"amount_minor":0,"currency":"USD","exponent":2}},"extra_usage":{"is_enabled":true,"monthly_limit":15000,"used_credits":0,"currency":"USD","decimal_places":2}}"#
    #expect(try claudeCreditLine(spendDisabled) == "Usage credits $0.00 / $150.00")
    #expect(throws: ClaudeOAuthStrategyError.noLimitWindows) {
        try ClaudeOAuthStrategy.parseUsage(Data(#"{"five_hour":null,"limits":[]}"#.utf8))
    }
}

@Test("Claude credits with mismatched currencies, a bad exponent or bad amounts give no line")
func claudeCreditRejectsBadShapes() {
    func spend(limit: String, used: String) -> String {
        #"{"spend":{"enabled":true,"limit":\#(limit),"used":\#(used)}}"#
    }
    let usd2 = #"{"amount_minor":15000,"currency":"USD","exponent":2}"#
    let cases = [
        spend(limit: usd2, used: #"{"amount_minor":0,"currency":"EUR","exponent":2}"#),
        spend(limit: usd2, used: #"{"amount_minor":0,"currency":"USD","exponent":3}"#),
        spend(
            limit: #"{"amount_minor":15000,"currency":"USD","exponent":9}"#,
            used: #"{"amount_minor":0,"currency":"USD","exponent":9}"#),
        spend(limit: usd2, used: #"{"amount_minor":-1,"currency":"USD","exponent":2}"#),
        spend(
            limit: #"{"amount_minor":1000000000000,"currency":"USD","exponent":2}"#,
            used: #"{"amount_minor":0,"currency":"USD","exponent":2}"#),
        spend(limit: usd2, used: #"{"amount_minor":"zero","currency":"USD","exponent":2}"#),
        #"{"extra_usage":{"is_enabled":true,"monthly_limit":15000,"used_credits":0,"currency":"USD"}}"#,
    ]
    for json in cases {
        #expect(throws: ClaudeOAuthStrategyError.noLimitWindows) {
            try ClaudeOAuthStrategy.parseUsage(Data(json.utf8))
        }
    }
}

@Test("A malformed credit block never breaks the lanes of a normal answer")
func claudeMalformedCreditKeepsLanes() throws {
    let json =
        #"{"five_hour":{"utilization":40,"resets_at":"2027-01-15T12:00:00.000Z"},"spend":"oops","extra_usage":{"monthly_limit":"x"}}"#
    let snapshot = try ClaudeOAuthStrategy.parseUsage(Data(json.utf8))
    #expect(snapshot.windows.map(\.label) == ["5h"])
    #expect(snapshot.costLine == nil)
}

@Test("Claude descriptor strategy order and count are context-independent")
func claudeOAuthStrategyOrderIsStable() {
    let empty = claudeOAuthContext()
    let connected = claudeOAuthContext(
        credential: claudeEnvelope(
            token: "token", expiresAt: empty.now.addingTimeInterval(3_600)))

    #expect(
        ClaudeProvider.descriptor.makeStrategies(empty).map(\.id) == [
            "claude.oauth", "claude.local-transcripts",
        ])
    #expect(
        ClaudeProvider.descriptor.makeStrategies(connected).map(\.id) == [
            "claude.oauth", "claude.local-transcripts",
        ])
}

@Test("Claude OAuth strategy never reads files and a missing envelope uses local fallback")
func claudeOAuthMissingEnvelopeFallsBackWithoutFileRead() async {
    let reads = ClaudeSynchronousCounter()
    let attempts = ClaudeAttemptCounter()
    let result = await resolveUsageSnapshot(
        strategies: [ClaudeOAuthStrategy(), ClaudeFixtureLocalStrategy(attempts: attempts)],
        context: claudeOAuthContext(reads: reads))

    #expect(result?.windows.first?.tokens == 123)
    #expect(reads.count == 0)
    #expect(await attempts.count == 1)
}

@Test("An expired Claude envelope falls back locally without a network request")
func claudeOAuthExpiredEnvelopeFallsBackWithoutNetwork() async {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let network = ClaudeSynchronousCounter()
    let http = UsageHTTPClient(transport: { _ in
        network.increment()
        throw ClaudeHostileTransportError(description: "must not run")
    })
    let attempts = ClaudeAttemptCounter()
    let result = await resolveUsageSnapshot(
        strategies: [ClaudeOAuthStrategy(), ClaudeFixtureLocalStrategy(attempts: attempts)],
        context: claudeOAuthContext(
            now: now, http: http,
            credential: claudeEnvelope(token: "expired", expiresAt: now.addingTimeInterval(-1))))

    #expect(result?.windows.first?.tokens == 123)
    #expect(network.count == 0)
    #expect(await attempts.count == 1)
}

@Test("Claude OAuth sends its envelope token only to the exact endpoint with bounded headers")
func claudeOAuthRequestUsesEnvelopeAndExactHeaders() async throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let recorder = ClaudeRequestRecorder()
    let url = try #require(URL(string: "https://api.anthropic.com/api/oauth/usage"))
    let http = UsageHTTPClient(transport: { request in
        await recorder.record(request)
        let response = try #require(
            HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        return (Data(claudeUsageFixture.utf8), response)
    })

    let snapshot = try await ClaudeOAuthStrategy().fetch(
        claudeOAuthContext(
            now: now, http: http,
            credential: claudeEnvelope(
                token: "envelope-token", expiresAt: now.addingTimeInterval(3_600))))
    let request = try #require(await recorder.request)

    #expect(snapshot.windows.first?.percent == 12.5)
    #expect(request.url?.absoluteString == "https://api.anthropic.com/api/oauth/usage")
    #expect(request.httpMethod == "GET")
    #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
    #expect(request.timeoutInterval == 15)
    #expect(request.httpShouldHandleCookies == false)
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer envelope-token")
    #expect(request.value(forHTTPHeaderField: "anthropic-beta") == "oauth-2025-04-20")
    #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
    #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(
        request.value(forHTTPHeaderField: "User-Agent") == "Rafu/\(RafuBuildInformation.version)")
}

@Test("Claude OAuth falls back locally only for authentication rejection", arguments: [401, 403])
func claudeOAuthAuthenticationRejectionFallsBack(status: Int) async throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let url = try #require(URL(string: "https://api.anthropic.com/api/oauth/usage"))
    let http = UsageHTTPClient(transport: { _ in
        let response = try #require(
            HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        return (Data(), response)
    })
    let attempts = ClaudeAttemptCounter()
    let result = await resolveUsageSnapshot(
        strategies: [ClaudeOAuthStrategy(), ClaudeFixtureLocalStrategy(attempts: attempts)],
        context: claudeOAuthContext(
            now: now, http: http,
            credential: claudeEnvelope(
                token: "token", expiresAt: now.addingTimeInterval(3_600))))

    #expect(result?.windows.first?.tokens == 123)
    #expect(await attempts.count == 1)
}

@Test("Claude malformed usage hides the tile instead of fabricating a local result")
func claudeOAuthMalformedResponseHidesTile() async throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let url = try #require(URL(string: "https://api.anthropic.com/api/oauth/usage"))
    let http = UsageHTTPClient(transport: { _ in
        let response = try #require(
            HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        return (Data(#"{"five_hour":{"utilization":"bad"}}"#.utf8), response)
    })
    let attempts = ClaudeAttemptCounter()
    let result = await resolveUsageSnapshot(
        strategies: [ClaudeOAuthStrategy(), ClaudeFixtureLocalStrategy(attempts: attempts)],
        context: claudeOAuthContext(
            now: now, http: http,
            credential: claudeEnvelope(
                token: "token", expiresAt: now.addingTimeInterval(3_600))))

    #expect(result == nil)
    #expect(await attempts.count == 0)
}

@Test("Claude hostile transport diagnostics are redacted and never use local fallback")
func claudeOAuthTransportErrorIsRedacted() async {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let secret = "claude-super-secret"
    let http = UsageHTTPClient(transport: { _ in
        throw ClaudeHostileTransportError(
            description: "Authorization: Bearer \(secret); anthropic-beta: oauth-2025-04-20")
    })
    let strategy = ClaudeOAuthStrategy()
    let credential = claudeEnvelope(
        token: secret, expiresAt: now.addingTimeInterval(3_600))
    let attempts = ClaudeAttemptCounter()
    let result = await resolveUsageSnapshot(
        strategies: [strategy, ClaudeFixtureLocalStrategy(attempts: attempts)],
        context: claudeOAuthContext(now: now, http: http, credential: credential))

    #expect(result == nil)
    #expect(await attempts.count == 0)
    do {
        _ = try await strategy.fetch(
            claudeOAuthContext(now: now, http: http, credential: credential))
        Issue.record("expected a redacted transport failure")
    } catch {
        let description = String(describing: error)
        #expect(!description.contains(secret))
        #expect(!description.lowercased().contains("bearer"))
        #expect(error as? UsageHTTPError == .transportFailure)
    }
}

@Test("Claude 429 and server errors hide the tile without local fallback", arguments: [429, 500])
func claudeOAuthNonAuthenticationFailuresHideTile(status: Int) async throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let url = try #require(URL(string: "https://api.anthropic.com/api/oauth/usage"))
    let http = UsageHTTPClient(transport: { _ in
        let response = try #require(
            HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        return (Data(), response)
    })
    let attempts = ClaudeAttemptCounter()
    let result = await resolveUsageSnapshot(
        strategies: [ClaudeOAuthStrategy(), ClaudeFixtureLocalStrategy(attempts: attempts)],
        context: claudeOAuthContext(
            now: now, http: http,
            credential: claudeEnvelope(
                token: "token", expiresAt: now.addingTimeInterval(3_600))))

    #expect(result == nil)
    #expect(await attempts.count == 0)
}
