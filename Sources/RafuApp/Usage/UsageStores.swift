import CryptoKit
import Foundation
import RafuCore
import Security
import Synchronization

/// Per-provider enable state (usage-providers/W0-shim.md `UsageStores`).
/// Mirrors `NotchCompanionPreferenceStore`/`TerminalAttentionSurfaceStore`'s
/// suite-name idiom exactly: the SUITE NAME is stored, not a `UserDefaults`
/// instance (`UserDefaults` is not `Sendable` on this toolchain), so tests
/// inject an isolated suite instead of polluting the developer's real
/// defaults.
nonisolated struct UsageEnableStore: Sendable {
    private let suiteName: String?

    init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    private static func key(for id: UsageProviderID) -> String {
        "usageProviderEnabled.\(id.rawValue)"
    }

    /// `defaultValue` is the provider's `UsageProviderDescriptor
    /// .defaultEnabled` — callers always pass it explicitly rather than
    /// this store hardcoding a value, so the store stays provider-agnostic.
    func isEnabled(_ id: UsageProviderID, default defaultValue: Bool) -> Bool {
        let key = Self.key(for: id)
        return defaults.object(forKey: key) == nil ? defaultValue : defaults.bool(forKey: key)
    }

    func setEnabled(_ value: Bool, for id: UsageProviderID) {
        defaults.set(value, forKey: Self.key(for: id))
    }
}

/// Per-provider permission for credential-bearing usage requests. This is
/// deliberately separate from `UsageEnableStore`: local usage stays enabled
/// when the user disconnects a provider, while network access defaults to
/// denied until an explicit successful Connect action.
nonisolated struct UsageNetworkConsentStore: Sendable {
    private let suiteName: String?

    init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    private static let keyPrefix = "usageProviderNetworkConsent."

    /// The default account keeps the key it always had, so a person who is
    /// connected today stays connected. A profile account adds the profile
    /// id: `usageProviderNetworkConsent.<provider>.<profile id>`.
    static func key(for account: UsageAccountID) -> String {
        let base = keyPrefix + account.provider.rawValue
        guard let profileID = account.profileID else { return base }
        return "\(base).\(profileID.uuidString)"
    }

    func hasConsent(for id: UsageProviderID) -> Bool {
        hasConsent(for: UsageAccountID(provider: id))
    }

    func setConsent(_ value: Bool, for id: UsageProviderID) {
        setConsent(value, for: UsageAccountID(provider: id))
    }

    /// Consent for one account. Consent for the default account gives no
    /// consent for a profile, and the reverse.
    func hasConsent(for account: UsageAccountID) -> Bool {
        defaults.bool(forKey: Self.key(for: account))
    }

    /// A profile account's key is removed (not set to false) when consent
    /// ends, so a disconnected or removed profile leaves no key behind.
    func setConsent(_ value: Bool, for account: UsageAccountID) {
        let key = Self.key(for: account)
        if account.profileID != nil, !value {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(value, forKey: key)
        }
    }

    /// Every profile account of Claude Code and Codex that has consent. Reads
    /// key names only; used for the limit of connected accounts and to
    /// remove the consent of a profile that is gone.
    func connectedProfileAccounts() -> Set<UsageAccountID> {
        var accounts: Set<UsageAccountID> = []
        let dictionary = defaults.dictionaryRepresentation()
        for provider in [UsageProviderID.claude, .codex] {
            let prefix = Self.keyPrefix + provider.rawValue + "."
            for (key, value) in dictionary where key.hasPrefix(prefix) {
                guard let id = UUID(uuidString: String(key.dropFirst(prefix.count))),
                    (value as? Bool) == true
                else { continue }
                accounts.insert(UsageAccountID(provider: provider, profileID: id))
            }
        }
        return accounts
    }
}

/// The user's front-line ordering for the companion peek panel's usage
/// strip (agent-usage-providers.md, "Multi-provider display in the notch":
/// "up to 4 tiles the user picks and orders in Settings"). Defaults to the
/// shipped local providers in detection order — Claude, then Codex — so a
/// fresh install renders exactly what the pre-W0 strip always showed.
nonisolated struct UsageStripOrderStore: Sendable {
    static let defaultsKey = "usageStripOrder"
    static let defaultOrder: [UsageProviderID] = [.claude, .codex]

    private let suiteName: String?

    init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    /// An unset value, or one that decodes to no known provider IDs, falls
    /// back to `defaultOrder` — never an empty front line by accident.
    func order() -> [UsageProviderID] {
        guard let rawValues = defaults.array(forKey: Self.defaultsKey) as? [String] else {
            return Self.defaultOrder
        }
        let ids = rawValues.compactMap(UsageProviderID.init(rawValue:))
        return ids.isEmpty ? Self.defaultOrder : ids
    }

    func setOrder(_ order: [UsageProviderID]) {
        defaults.set(order.map(\.rawValue), forKey: Self.defaultsKey)
    }
}

/// Whether usage rings show the used or the remaining share. Same suite-name
/// idiom as `UsageStripOrderStore`; an unset or unknown value is `.used`.
nonisolated struct UsageDisplayModeStore: Sendable {
    static let defaultsKey = "usageDisplayMode"

    private let suiteName: String?

    init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    func mode() -> UsageDisplayMode {
        defaults.string(forKey: Self.defaultsKey).flatMap(UsageDisplayMode.init(rawValue:))
            ?? .used
    }

    func setMode(_ mode: UsageDisplayMode) {
        defaults.set(mode.rawValue, forKey: Self.defaultsKey)
    }
}

/// Whether usage rings use one hue per ring or one neutral ink. Same
/// suite-name idiom as `UsageDisplayModeStore`; an unset or unknown value is
/// `.color`.
nonisolated struct UsageRingPaletteStore: Sendable {
    static let defaultsKey = "usageRingPalette"

    private let suiteName: String?

    init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    func palette() -> UsageRingPalette {
        defaults.string(forKey: Self.defaultsKey).flatMap(UsageRingPalette.init(rawValue:))
            ?? .color
    }

    func setPalette(_ palette: UsageRingPalette) {
        defaults.set(palette.rawValue, forKey: Self.defaultsKey)
    }
}

/// Failure modes for `UsageCredentialStore`, deliberately as bare as
/// `AIProviderError.keychainFailure`'s shape but scoped to this store (the
/// AI domain's error type is not reused here — usage credentials are a
/// separate concern with their own service namespace).
nonisolated enum UsageCredentialStoreError: Error, Sendable {
    case keychainFailure(status: OSStatus)
    case invalidStoredValue
    case emptySecret
}

/// Shared validation for user-entered usage secrets. HTTP header values may
/// not contain control characters, and keeping the bound identical to the
/// Keychain store prevents Settings from accepting a value persistence will
/// later reject.
nonisolated enum UsageCredentialValidation {
    static let maximumSecretBytes = 16 * 1_024

    static func normalized(_ rawValue: String) -> String? {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty,
            value.utf8.count <= maximumSecretBytes,
            value.unicodeScalars.allSatisfy({ scalar in
                scalar.value >= 0x20 && scalar.value != 0x7F
                    && scalar != "\r" && scalar != "\n" && scalar != "\0"
            })
        else { return nil }
        return value
    }
}

/// The complete external-credential value that may cross the async registry
/// bridge into `UsageFetchContext.credential`. Unknown keys are rejected so a
/// refresh token, ID token, scopes, or provider metadata cannot accidentally
/// hitch a ride with the access token.
nonisolated struct UsageExternalCredentialEnvelope: Codable, Equatable, Sendable {
    static let maximumEncodedBytes = 16 * 1_024

    let accessToken: String
    let accountID: String?
    let expiresAt: Date?

    func encoded() -> String? {
        guard let normalized = normalized() else { return nil }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(normalized),
            data.count <= Self.maximumEncodedBytes
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func parse(_ value: String) -> UsageExternalCredentialEnvelope? {
        let data = Data(value.utf8)
        guard !data.isEmpty, data.count <= Self.maximumEncodedBytes,
            let object = try? JSONSerialization.jsonObject(with: data),
            let dictionary = object as? [String: Any],
            Set(dictionary.keys).isSubset(of: ["accessToken", "accountID", "expiresAt"])
        else { return nil }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .millisecondsSince1970
        guard let decoded = try? decoder.decode(Self.self, from: data) else { return nil }
        return decoded.normalized()
    }

    func isUsable(for id: UsageProviderID, at now: Date) -> Bool {
        switch id {
        case .claude:
            guard let expiresAt else { return false }
            return expiresAt > now
        case .codex:
            return expiresAt.map { $0 > now } ?? true
        default:
            return false
        }
    }

    private func normalized() -> UsageExternalCredentialEnvelope? {
        let token = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return nil }
        let account = accountID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedAccount = account.flatMap { $0.isEmpty ? nil : $0 }
        guard expiresAt?.timeIntervalSinceReferenceDate.isFinite != false else { return nil }

        return UsageExternalCredentialEnvelope(
            accessToken: token, accountID: normalizedAccount, expiresAt: expiresAt)
    }
}

/// Bounded parsers for the two CLI-owned credential files. Only the fields
/// needed by the read-only usage endpoints are copied into the minimal
/// envelope; refresh/ID tokens and all other metadata are discarded.
nonisolated enum UsageExternalCredentialParser {
    static let maximumSourceBytes = 16 * 1_024

    static func claude(contents: String) -> UsageExternalCredentialEnvelope? {
        guard let data = boundedData(contents),
            let root = try? JSONDecoder().decode(ClaudeRoot.self, from: data),
            let oauth = root.claudeAiOauth,
            let token = oauth.accessToken,
            let expiresAtMilliseconds = oauth.expiresAt,
            expiresAtMilliseconds.isFinite
        else { return nil }

        let envelope = UsageExternalCredentialEnvelope(
            accessToken: token,
            accountID: nil,
            expiresAt: Date(timeIntervalSince1970: expiresAtMilliseconds / 1_000))
        return envelope.encoded().flatMap(UsageExternalCredentialEnvelope.parse)
    }

    static func codex(contents: String) -> UsageExternalCredentialEnvelope? {
        guard let data = boundedData(contents),
            let root = try? JSONDecoder().decode(CodexRoot.self, from: data),
            let tokens = root.tokens,
            let accessToken = tokens.accessToken
        else { return nil }

        let envelope = UsageExternalCredentialEnvelope(
            accessToken: accessToken,
            accountID: tokens.accountID,
            expiresAt: jwtExpiration(accessToken: accessToken))
        return envelope.encoded().flatMap(UsageExternalCredentialEnvelope.parse)
    }

    private static func boundedData(_ contents: String) -> Data? {
        let data = Data(contents.utf8)
        return if !data.isEmpty, data.count <= maximumSourceBytes { data } else { nil }
    }

    private static func jwtExpiration(accessToken: String) -> Date? {
        let segments = accessToken.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count == 3, segments[1].utf8.count <= maximumSourceBytes else { return nil }

        var payload = String(segments[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = payload.utf8.count % 4
        if remainder != 0 {
            payload.append(String(repeating: "=", count: 4 - remainder))
        }
        guard let data = Data(base64Encoded: payload), data.count <= maximumSourceBytes,
            let claims = try? JSONDecoder().decode(JWTClaims.self, from: data),
            let expiration = claims.exp, expiration.isFinite
        else { return nil }
        return Date(timeIntervalSince1970: expiration)
    }

    private struct ClaudeRoot: Decodable {
        let claudeAiOauth: ClaudeOAuth?
    }

    private struct ClaudeOAuth: Decodable {
        let accessToken: String?
        let expiresAt: Double?
    }

    private struct CodexRoot: Decodable {
        let tokens: CodexTokens?
    }

    private struct CodexTokens: Decodable {
        let accessToken: String?
        let accountID: String?

        enum CodingKeys: String, CodingKey {
            case accessTokenSnake = "access_token"
            case accessTokenCamel = "accessToken"
            case accountIDSnake = "account_id"
            case accountIDCamel = "accountId"
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            accessToken =
                try container.decodeIfPresent(String.self, forKey: .accessTokenSnake)
                ?? container.decodeIfPresent(String.self, forKey: .accessTokenCamel)
            accountID =
                try container.decodeIfPresent(String.self, forKey: .accountIDSnake)
                ?? container.decodeIfPresent(String.self, forKey: .accountIDCamel)
        }
    }

    private struct JWTClaims: Decodable {
        let exp: Double?
    }
}

nonisolated enum UsageOAuthConnectionIssue: Equatable, Sendable {
    case credentialsUnavailable
    case credentialsInvalid
    case credentialsExpired
    case credentialAccessDenied
    /// The Keychain read failed for a reason other than the person's denial.
    /// Carries the number of the Keychain tool so Settings can show it.
    case keychainError(Int32)
    /// The Keychain tool did not answer in its time limit (for example it
    /// waits for the login keychain to be unlocked).
    case keychainTimedOut
    case unsupportedProvider
    case cancelled
    /// A profile account was refused: the limit of connected accounts
    /// (`UsageOAuthConnector.maximumConnectedAccounts`) is reached.
    case accountLimitReached
}

nonisolated enum UsageOAuthConnectionOutcome: Equatable, Sendable {
    case connected
    case failed(UsageOAuthConnectionIssue)
}

nonisolated enum UsageOAuthCredentialLoadResult: Equatable, Sendable {
    case credential(UsageExternalCredentialEnvelope, cacheTransiently: Bool)
    case failed(UsageOAuthConnectionIssue)
}

/// What one read of a Claude Code Keychain item gave
/// (`UsageClaudeKeychainTool`).
nonisolated enum UsageClaudeKeychainReadResult: Equatable, Sendable {
    case credential(String)
    /// No such item.
    case unavailable
    /// The person denied (or cancelled) a macOS Keychain question.
    case denied
    /// The tool did not end in the time limit; Rafu stopped it.
    case timedOut
    /// The task of the caller was cancelled; the output was dropped.
    case cancelled
    /// Any other failure: the exit code of the tool, or a negative number
    /// of Rafu (`startFailureCode`, `unusableOutputCode`).
    case keychainError(Int32)
}

/// The persistent methods store only user-entered API keys/imported cookies
/// in Rafu's OWN Keychain (AGENTS: "Store secrets in Keychain, never
/// `UserDefaults`"). External agent tokens never enter those methods; the
/// separate bounded cache below may hold a Claude Code token only in process
/// memory after explicit Connect. Persistent items use one generic-password
/// item per provider, `service = "rafu.usage.<id>"`, mirroring
/// `KeychainAISecretStore` (`AISecretStore.swift`) exactly.
///
/// Focused tests may inject this actor to exercise the transient in-memory
/// cache, but never invoke its persistent Keychain methods.
actor UsageCredentialStore {
    static let maximumSecretBytes = UsageCredentialValidation.maximumSecretBytes
    static let shared = UsageCredentialStore()

    private let servicePrefix: String
    /// One memory copy for each account. A request for account A can only
    /// get the copy of account A.
    private var transientExternalCredentials: [UsageAccountID: String] = [:]
    /// Rises at each Connect and Disconnect of an account, so a Keychain read
    /// that was in flight cannot save its token afterwards.
    private var credentialGenerations: [UsageAccountID: Int] = [:]

    init(servicePrefix: String = "rafu.usage") {
        self.servicePrefix = servicePrefix
    }

    func credential(for id: UsageProviderID) throws -> String? {
        var query = baseQuery(for: id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw UsageCredentialStoreError.keychainFailure(status: status)
        }
        guard let data = result as? Data, data.count <= Self.maximumSecretBytes,
            let value = String(data: data, encoding: .utf8),
            let normalized = UsageCredentialValidation.normalized(value)
        else {
            throw UsageCredentialStoreError.invalidStoredValue
        }
        return normalized
    }

    func setCredential(_ value: String, for id: UsageProviderID) throws {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw UsageCredentialStoreError.emptySecret }
        guard let normalized = UsageCredentialValidation.normalized(trimmed) else {
            throw UsageCredentialStoreError.invalidStoredValue
        }
        let data = Data(normalized.utf8)

        let query = baseQuery(for: id)
        let update: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw UsageCredentialStoreError.keychainFailure(status: updateStatus)
        }

        var insert = query
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let insertStatus = SecItemAdd(insert as CFDictionary, nil)
        guard insertStatus == errSecSuccess else {
            throw UsageCredentialStoreError.keychainFailure(status: insertStatus)
        }
    }

    func removeCredential(for id: UsageProviderID) throws {
        let status = SecItemDelete(baseQuery(for: id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw UsageCredentialStoreError.keychainFailure(status: status)
        }
    }

    /// External Claude/Codex tokens never enter Rafu's Keychain. This cache
    /// exists only for a Claude credential explicitly read from Claude Code's
    /// Keychain during Connect, and disappears with this process.
    func transientExternalCredential(for id: UsageProviderID) -> String? {
        transientExternalCredential(for: UsageAccountID(provider: id))
    }

    @discardableResult
    func setTransientExternalCredential(_ value: String, for id: UsageProviderID) -> Bool {
        setTransientExternalCredential(value, for: UsageAccountID(provider: id))
    }

    func removeTransientExternalCredential(for id: UsageProviderID) {
        removeTransientExternalCredential(for: UsageAccountID(provider: id))
    }

    func transientExternalCredential(for account: UsageAccountID) -> String? {
        transientExternalCredentials[account]
    }

    @discardableResult
    func setTransientExternalCredential(_ value: String, for account: UsageAccountID) -> Bool {
        guard account.provider == .claude || account.provider == .codex,
            UsageExternalCredentialEnvelope.parse(value) != nil
        else { return false }
        transientExternalCredentials[account] = value
        return true
    }

    /// Clears the memory copy, the Keychain read time, the stop and the count
    /// of time limits of one account, and makes a read in flight for it
    /// worthless. No other account changes.
    func removeTransientExternalCredential(for account: UsageAccountID) {
        credentialGenerations[account, default: 0] += 1
        transientExternalCredentials[account] = nil
        keychainRefreshAttempts[account] = nil
        keychainRefreshStopped.remove(account)
        keychainRefreshTimeouts[account] = nil
        keychainItemMissing.remove(account)
    }

    /// `true` after a refresh found no Keychain item for this account, until
    /// a later read finds one or its next Connect or Disconnect. Settings
    /// then says "Connect again".
    func isKeychainItemMissing(for account: UsageAccountID) -> Bool {
        keychainItemMissing.contains(account)
    }

    // MARK: Claude Code Keychain re-read after Connect

    /// The shortest interval between two refresh-time reads of Claude
    /// Code's Keychain item.
    static let keychainRefreshInterval: TimeInterval = 15 * 60
    /// This many time limits with no good read between them stop the reads.
    /// One is permitted: a Mac under load can start the tool slowly.
    static let maximumKeychainRefreshTimeouts = 2

    private var keychainRefreshAttempts: [UsageAccountID: Date] = [:]
    private var keychainRefreshStopped: Set<UsageAccountID> = []
    private var keychainRefreshTimeouts: [UsageAccountID: Int] = [:]
    private var keychainItemMissing: Set<UsageAccountID> = []

    func claimKeychainRefresh(for id: UsageProviderID, now: Date) -> Bool {
        claimKeychainRefresh(for: UsageAccountID(provider: id), now: now)
    }

    /// `true` when a refresh may read the Claude Code Keychain item of this
    /// account now, and records the attempt. Only Claude qualifies. A stop
    /// ends every later attempt for this account until its next Connect or
    /// Disconnect (`removeTransientExternalCredential(for:)` clears it). The
    /// gate and the stop are for one account: a failure for one profile does
    /// not stop another. The caller must also hold network consent: this
    /// gate does not check it.
    func claimKeychainRefresh(for account: UsageAccountID, now: Date) -> Bool {
        guard account.provider == .claude, !keychainRefreshStopped.contains(account) else {
            return false
        }
        if let last = keychainRefreshAttempts[account],
            now.timeIntervalSince(last) < Self.keychainRefreshInterval,
            now >= last
        {
            return false
        }
        keychainRefreshAttempts[account] = now
        return true
    }

    /// After Connect, Claude Code keeps its OAuth token in its own Keychain
    /// item and replaces it when the token expires; Rafu's copy lives only
    /// in process memory. Without a re-read, every relaunch and every token
    /// expiry silently returned the Claude card to the local estimate while
    /// Settings still said "Connected". This re-reads the item ONLY when the
    /// person already connected (the caller checks consent), no usable file
    /// or memory credential exists, and the gate above allows it. A usable
    /// credential is cached in memory exactly like the Connect path; nothing
    /// is logged and nothing is written to Rafu's Keychain.
    ///
    /// The actor is free while the reader runs. The gate is claimed before
    /// the read, so a second refresh gets `nil` at once.
    func refreshClaudeKeychainCredential(
        now: Date,
        keychainReader: @Sendable () async -> UsageClaudeKeychainReadResult
    ) async -> String? {
        await refreshClaudeKeychainCredential(
            for: UsageAccountID(provider: .claude), now: now, keychainReader: keychainReader)
    }

    /// The account form. For a profile account the reader queries the one
    /// service name of that profile's folder; this store never chooses a
    /// name. "Not found" returns `nil` and nothing else is tried.
    func refreshClaudeKeychainCredential(
        for account: UsageAccountID,
        now: Date,
        keychainReader: @Sendable () async -> UsageClaudeKeychainReadResult
    ) async -> String? {
        guard claimKeychainRefresh(for: account, now: now) else { return nil }
        let generation = credentialGenerations[account, default: 0]
        let result = await keychainReader()
        // A Connect or Disconnect during the read: its state wins, and this
        // result changes nothing.
        guard credentialGenerations[account, default: 0] == generation else { return nil }
        switch result {
        case .credential(let contents):
            keychainItemMissing.remove(account)
            keychainRefreshTimeouts[account] = nil
            guard let envelope = UsageExternalCredentialParser.claude(contents: contents),
                envelope.isUsable(for: .claude, at: now),
                let encoded = envelope.encoded(),
                setTransientExternalCredential(encoded, for: account)
            else { return nil }
            return encoded
        case .denied, .keychainError:
            // The tool can show a macOS question in a case that Rafu does
            // not know, so a failure is never tried again by itself.
            keychainRefreshStopped.insert(account)
            return nil
        case .timedOut:
            let count = keychainRefreshTimeouts[account, default: 0] + 1
            keychainRefreshTimeouts[account] = count
            if count >= Self.maximumKeychainRefreshTimeouts {
                keychainRefreshStopped.insert(account)
            }
            return nil
        case .unavailable:
            keychainItemMissing.insert(account)
            return nil
        case .cancelled:
            return nil
        }
    }

    private func service(for id: UsageProviderID) -> String {
        "\(servicePrefix).\(id.rawValue)"
    }

    private func baseQuery(for id: UsageProviderID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service(for: id),
            kSecAttrAccount as String: id.rawValue,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
        ]
    }
}

/// Explicit, no-network OAuth connection workflow. Production reads the CLI
/// credential file first; only Claude may fall back to Claude Code's
/// Keychain item, which `/usr/bin/security` reads. Injected readers/loaders keep
/// tests away from the user's home directory and Keychain.
nonisolated struct UsageOAuthConnector: Sendable {
    typealias CredentialFileReader = @Sendable (UsageProviderID) -> String?
    typealias ClaudeKeychainReader = @Sendable () async -> UsageClaudeKeychainReadResult
    typealias CredentialLoader =
        @Sendable (UsageProviderID, Date) async -> UsageOAuthCredentialLoadResult
    /// Reports whether the vendor app's OWN signed-in session exists on this
    /// Mac. Local and network-free by contract — it must never return a
    /// credential value to the connector, only a yes/no.
    typealias LocalSessionProbe = @Sendable (UsageProviderID, Date) async -> Bool
    /// Reads the credential file of one profile folder
    /// (`profileCredentialFileURL(for:)`).
    typealias ProfileCredentialFileReader = @Sendable (UsageAccountProfile) -> String?
    /// Reads exactly the one Claude Code Keychain service it is given. The
    /// connector always passes `claudeKeychainService(forProfileFolder:)`.
    typealias ProfileKeychainReader = @Sendable (String) async -> UsageClaudeKeychainReadResult
    typealias ProfileCredentialLoader =
        @Sendable (UsageAccountProfile, Date) async -> UsageOAuthCredentialLoadResult

    /// At most this many accounts may be connected for exact usage at one
    /// time, default accounts included: each one is a request at each
    /// refresh. Only a profile Connect is refused at the limit; the default
    /// account's Connect behaves as before.
    static let maximumConnectedAccounts = 6

    /// The Keychain service of Claude Code's default account.
    static let defaultClaudeKeychainService = "Claude Code-credentials"

    private let credentialStore: UsageCredentialStore
    private let consentStore: UsageNetworkConsentStore
    private let credentialLoader: CredentialLoader
    private let profileCredentialLoader: ProfileCredentialLoader
    private let localSessionProbe: LocalSessionProbe

    init(
        credentialFileReader: @escaping CredentialFileReader = Self.productionCredentialFile,
        claudeKeychainReader: @escaping ClaudeKeychainReader = {
            await Self.productionClaudeKeychainCredential(
                timeLimit: UsageClaudeKeychainTool.connectTimeLimit)
        },
        profileCredentialFileReader: @escaping ProfileCredentialFileReader = Self
            .productionProfileCredentialFile,
        profileKeychainReader: @escaping ProfileKeychainReader = {
            await Self.productionClaudeKeychainCredential(
                service: $0, timeLimit: UsageClaudeKeychainTool.connectTimeLimit)
        },
        localSessionProbe: @escaping LocalSessionProbe = Self.productionLocalSession,
        credentialStore: UsageCredentialStore = .shared,
        consentStore: UsageNetworkConsentStore = UsageNetworkConsentStore()
    ) {
        self.credentialStore = credentialStore
        self.consentStore = consentStore
        self.localSessionProbe = localSessionProbe
        credentialLoader = { id, now in
            await Self.loadCredential(
                for: id, now: now, credentialFileReader: credentialFileReader,
                claudeKeychainReader: claudeKeychainReader)
        }
        profileCredentialLoader = { profile, now in
            await Self.loadProfileCredential(
                profile, now: now, fileReader: profileCredentialFileReader,
                keychainReader: profileKeychainReader)
        }
    }

    init(
        credentialLoader: @escaping CredentialLoader,
        credentialStore: UsageCredentialStore,
        consentStore: UsageNetworkConsentStore,
        localSessionProbe: @escaping LocalSessionProbe = { _, _ in false },
        profileCredentialLoader: @escaping ProfileCredentialLoader = { _, _ in
            .failed(.credentialsUnavailable)
        }
    ) {
        self.credentialStore = credentialStore
        self.consentStore = consentStore
        self.credentialLoader = credentialLoader
        self.profileCredentialLoader = profileCredentialLoader
        self.localSessionProbe = localSessionProbe
    }

    func hasConsent(for id: UsageProviderID) -> Bool {
        consentStore.hasConsent(for: id)
    }

    func hasConsent(for account: UsageAccountID) -> Bool {
        consentStore.hasConsent(for: account)
    }

    // MARK: Profile accounts

    /// The Claude Code Keychain service of one profile folder:
    /// `Claude Code-credentials-` plus the first 8 lower-case hex characters
    /// of SHA-256 of the folder text (NFC, UTF-8). The text is used exactly
    /// as the profile stores it: no slash change and no link resolution, so
    /// an end slash gives a different name. Read from the code of Claude
    /// Code 2.1.332; checked on a real sign-in on 2026-11-29. Never logged:
    /// the name holds a hash of a path.
    static func claudeKeychainService(forProfileFolder text: String) -> String {
        let digest = SHA256.hash(data: Data(text.precomposedStringWithCanonicalMapping.utf8))
        let hex = digest.prefix(4).map { String(format: "%02x", $0) }.joined()
        return "\(defaultClaudeKeychainService)-\(hex)"
    }

    /// Connect for one profile account: reads that profile's own credential
    /// with no network, and only after a usable credential records consent
    /// for that account alone. Refused when `maximumConnectedAccounts` other
    /// accounts are connected. Eligibility (a subscription or ChatGPT sign-in)
    /// is the caller's check, because only the status check knows it.
    @concurrent
    func connect(profile: UsageAccountProfile, now: Date = Date()) async
        -> UsageOAuthConnectionOutcome
    {
        let account = profile.accountID
        consentStore.setConsent(false, for: account)
        await credentialStore.removeTransientExternalCredential(for: account)
        guard !Task.isCancelled else { return .failed(.cancelled) }
        guard connectedAccountCount(excluding: account) < Self.maximumConnectedAccounts else {
            return .failed(.accountLimitReached)
        }
        let result = await profileCredentialLoader(profile, now)
        guard !Task.isCancelled else { return .failed(.cancelled) }
        return await finishConnect(result, account: account, now: now)
    }

    /// Clears consent, the memory copy and the gates of one account.
    func disconnect(account: UsageAccountID) async {
        consentStore.setConsent(false, for: account)
        await credentialStore.removeTransientExternalCredential(for: account)
    }

    /// Disconnects each connected profile account whose profile is not in
    /// `existing`, so a removed profile leaves no consent key and no memory
    /// copy. The default accounts never change here.
    func disconnectRemovedProfiles(existing: Set<UUID>) async {
        for account in consentStore.connectedProfileAccounts() {
            guard let id = account.profileID, !existing.contains(id) else { continue }
            await disconnect(account: account)
        }
    }

    /// Connected accounts other than `account`: the two default accounts
    /// and every profile account with consent.
    func connectedAccountCount(excluding account: UsageAccountID) -> Int {
        let defaults = [UsageProviderID.claude, .codex].filter { consentStore.hasConsent(for: $0) }
        let profiles = consentStore.connectedProfileAccounts().subtracting([account])
        return defaults.count + profiles.count
    }

    /// `affordance` comes from the provider's `UsageAuthPattern`, so a
    /// provider with no connection path fails with `.unsupportedProvider`
    /// explicitly rather than falling into a credential lookup that has no
    /// entry for it. Settings never renders a button for `.none`.
    @concurrent
    func connect(
        _ id: UsageProviderID,
        affordance: UsageConnectAffordance = .externalCredential,
        now: Date = Date()
    ) async -> UsageOAuthConnectionOutcome {
        consentStore.setConsent(false, for: id)
        await credentialStore.removeTransientExternalCredential(for: id)
        guard !Task.isCancelled else { return .failed(.cancelled) }

        switch affordance {
        case .none:
            return .failed(.unsupportedProvider)
        case .localSession:
            return await connectLocalSession(id, now: now)
        case .externalCredential:
            break
        }

        let result = await credentialLoader(id, now)
        guard !Task.isCancelled else { return .failed(.cancelled) }
        return await finishConnect(result, account: UsageAccountID(provider: id), now: now)
    }

    /// The shared end of both Connect paths: validates the loaded credential
    /// with no network, keeps a Keychain copy in memory for that account
    /// only, then records consent for that account only.
    private func finishConnect(
        _ result: UsageOAuthCredentialLoadResult, account: UsageAccountID, now: Date
    ) async -> UsageOAuthConnectionOutcome {
        switch result {
        case .failed(let issue):
            return .failed(issue)
        case .credential(let envelope, let cacheTransiently):
            guard envelope.isUsable(for: account.provider, at: now) else {
                return .failed(.credentialsExpired)
            }
            guard let encoded = envelope.encoded() else { return .failed(.credentialsInvalid) }
            if cacheTransiently {
                guard await credentialStore.setTransientExternalCredential(encoded, for: account)
                else {
                    return .failed(.credentialsInvalid)
                }
                guard !Task.isCancelled else {
                    await credentialStore.removeTransientExternalCredential(for: account)
                    return .failed(.cancelled)
                }
            }
            // A profile account counts the connected accounts again right
            // before consent, under one lock, so two Connects that run at
            // the same time can never pass the limit together.
            let recorded: Bool = Self.consentGate.withLock { _ in
                if account.profileID != nil,
                    connectedAccountCount(excluding: account) >= Self.maximumConnectedAccounts
                {
                    return false
                }
                consentStore.setConsent(true, for: account)
                return true
            }
            guard recorded else {
                await credentialStore.removeTransientExternalCredential(for: account)
                return .failed(.accountLimitReached)
            }
            return .connected
        }
    }

    /// Makes "count the connected accounts, then record consent" one step.
    private static let consentGate = Mutex(())

    func disconnect(_ id: UsageProviderID) async {
        consentStore.setConsent(false, for: id)
        await credentialStore.removeTransientExternalCredential(for: id)
    }

    /// No credential ever enters Rafu here: the probe answers only "is there
    /// a signed-in session?", and a `true` answer records network consent.
    private func connectLocalSession(
        _ id: UsageProviderID, now: Date
    ) async -> UsageOAuthConnectionOutcome {
        guard await localSessionProbe(id, now) else {
            return .failed(.credentialsUnavailable)
        }
        guard !Task.isCancelled else { return .failed(.cancelled) }
        consentStore.setConsent(true, for: id)
        return .connected
    }

    /// Asks the provider's OWN strategies whether they are available, using a
    /// context whose HTTP client can only throw (`UsageHTTPClient.noop`) and
    /// whose file reader is bounded. Reusing the strategies means Connect and
    /// the refresh pipeline can never disagree about whether a session exists,
    /// and Rafu never learns a path it was not already entitled to read.
    static func productionLocalSession(
        for id: UsageProviderID, now: Date
    ) async -> Bool {
        guard let descriptor = UsageProviderRegistry.descriptor(for: id),
            descriptor.authPattern.connectAffordance == .localSession
        else { return false }

        let context = localSessionProbeContext(now: now)
        for strategy in descriptor.makeStrategies(context) {
            if await strategy.isAvailable(context) { return true }
        }
        return false
    }

    /// Deliberately NOT `UsageRegistryReader.productionContext` — that one
    /// carries a live `UsageHTTPClient` and an unbounded file read. Connect
    /// must be provably network-free and bounded.
    static func localSessionProbeContext(now: Date) -> UsageFetchContext {
        UsageFetchContext(
            now: now,
            readFile: { path in
                let url = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent(path)
                return boundedContents(of: url)
            },
            http: .noop,
            credential: { _ in nil },
            cookieHeader: { _ in nil })
    }

    static func productionCredentialFile(for id: UsageProviderID) -> String? {
        guard
            let url = credentialFileURL(
                for: id, environment: ProcessInfo.processInfo.environment)
        else { return nil }
        return boundedContents(of: url)
    }

    /// ONLY Claude Code and Codex have a documented, user-visible credential
    /// file Rafu is entitled to read. `nil` for everything else is the
    /// correct answer, not a gap to be filled by guessing a plausible path
    /// (ADR 0018: Rafu holds no inference credentials). A provider that
    /// returns `nil` here must not be given `.piggybackNetwork` — that is the
    /// exact mismatch that made Cursor's Connect button always fail.
    static func credentialFileURL(
        for id: UsageProviderID, environment: [String: String]
    ) -> URL? {
        switch id {
        case .claude:
            return FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".claude/.credentials.json", isDirectory: false)
        case .codex:
            if let configured = codexAuthURL(environment: environment) { return configured }
            return FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".codex/auth.json", isDirectory: false)
        default:
            return nil
        }
    }

    static func codexAuthURL(environment: [String: String]) -> URL? {
        guard
            let configuredHome = environment["CODEX_HOME"]?.trimmingCharacters(
                in: .whitespacesAndNewlines),
            !configuredHome.isEmpty
        else { return nil }
        return URL(
            fileURLWithPath: (configuredHome as NSString).expandingTildeInPath,
            isDirectory: true
        ).appendingPathComponent("auth.json", isDirectory: false)
    }

    /// `<folder>/.credentials.json` (Claude Code) or `<folder>/auth.json`
    /// (Codex) of one profile. `nil` for a folder text that is not absolute.
    static func profileCredentialFileURL(for profile: UsageAccountProfile) -> URL? {
        guard profile.folder.hasPrefix("/") else { return nil }
        let root = URL(fileURLWithPath: profile.folder, isDirectory: true)
        switch profile.kind {
        case .claude: return root.appendingPathComponent(".credentials.json", isDirectory: false)
        case .codex: return root.appendingPathComponent("auth.json", isDirectory: false)
        }
    }

    static func productionProfileCredentialFile(_ profile: UsageAccountProfile) -> String? {
        guard let url = profileCredentialFileURL(for: profile) else { return nil }
        return boundedContents(of: url)
    }

    /// One read of exactly `service` with `/usr/bin/security`. The read is
    /// the same for the default account and a profile; only the service name
    /// differs. It never lists or searches items.
    static func productionClaudeKeychainCredential(
        service: String = defaultClaudeKeychainService, timeLimit: Duration
    ) async -> UsageClaudeKeychainReadResult {
        await UsageClaudeKeychainTool.read(service: service, timeLimit: timeLimit)
    }

    private static func loadCredential(
        for id: UsageProviderID,
        now: Date,
        credentialFileReader: CredentialFileReader,
        claudeKeychainReader: ClaudeKeychainReader
    ) async -> UsageOAuthCredentialLoadResult {
        switch id {
        case .claude:
            let fileResult = classify(
                credentialFileReader(.claude), for: .claude, now: now,
                cacheTransiently: false)
            if case .credential = fileResult { return fileResult }
            switch await claudeKeychainReader() {
            case .credential(let contents):
                return classify(
                    contents, for: .claude, now: now, cacheTransiently: true)
            case .unavailable:
                return .failed(.credentialsUnavailable)
            case .denied:
                return .failed(.credentialAccessDenied)
            case .timedOut:
                return .failed(.keychainTimedOut)
            case .cancelled:
                return .failed(.cancelled)
            case .keychainError(let status):
                return .failed(.keychainError(status))
            }
        case .codex:
            return classify(
                credentialFileReader(.codex), for: .codex, now: now,
                cacheTransiently: false)
        default:
            return .failed(.unsupportedProvider)
        }
    }

    /// The credential of one profile: its file first, then (Claude Code
    /// only) the one Keychain service of its folder. Not found gives
    /// `.credentialsUnavailable` and no second name is tried.
    static func loadProfileCredential(
        _ profile: UsageAccountProfile,
        now: Date,
        fileReader: ProfileCredentialFileReader,
        keychainReader: ProfileKeychainReader
    ) async -> UsageOAuthCredentialLoadResult {
        guard profile.folder.hasPrefix("/") else { return .failed(.credentialsUnavailable) }
        let provider = profile.kind.usageProvider
        let fileResult = classify(
            fileReader(profile), for: provider, now: now, cacheTransiently: false)
        switch profile.kind {
        case .codex:
            return fileResult
        case .claude:
            if case .credential = fileResult { return fileResult }
            let service = claudeKeychainService(forProfileFolder: profile.folder)
            switch await keychainReader(service) {
            case .credential(let contents):
                return classify(contents, for: .claude, now: now, cacheTransiently: true)
            case .unavailable:
                return .failed(.credentialsUnavailable)
            case .denied:
                return .failed(.credentialAccessDenied)
            case .timedOut:
                return .failed(.keychainTimedOut)
            case .cancelled:
                return .failed(.cancelled)
            case .keychainError(let status):
                return .failed(.keychainError(status))
            }
        }
    }

    private static func classify(
        _ contents: String?,
        for id: UsageProviderID,
        now: Date,
        cacheTransiently: Bool
    ) -> UsageOAuthCredentialLoadResult {
        guard let contents else { return .failed(.credentialsUnavailable) }
        let envelope: UsageExternalCredentialEnvelope?
        switch id {
        case .claude:
            envelope = UsageExternalCredentialParser.claude(contents: contents)
        case .codex:
            envelope = UsageExternalCredentialParser.codex(contents: contents)
        default:
            return .failed(.unsupportedProvider)
        }
        guard let envelope else { return .failed(.credentialsInvalid) }
        guard envelope.isUsable(for: id, at: now) else {
            return .failed(.credentialsExpired)
        }
        return .credential(envelope, cacheTransiently: cacheTransiently)
    }

    private static func boundedContents(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard
            let data = try? handle.read(
                upToCount: UsageExternalCredentialParser.maximumSourceBytes + 1),
            !data.isEmpty,
            data.count <= UsageExternalCredentialParser.maximumSourceBytes
        else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
