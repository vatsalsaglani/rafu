import Foundation

/// The `NotchCompanionModel`-facing seam: resolves a `[UsageSnapshot]`
/// across every ENABLED provider in a registry, in registry order, hiding
/// disabled providers, providers with no strategies (stubs), and providers
/// whose pipeline produced nothing renderable. Injectable (mirrors
/// `AgentUsageReader`'s pre-W0 shape) so a headless test can supply fixture
/// descriptors and never touch `~`, the network, or Keychain.
///
/// NOT explicitly named in usage-providers/W0-shim.md's "Created" file
/// list, but required by its exact-signature block — lives in `Usage/` as
/// a W0-owned file alongside the rest of the shared shim; see the W0
/// handoff for this (documented, non-behavioral) addition.
nonisolated struct UsageRegistryReader: Sendable {
    typealias CredentialResolver =
        @Sendable ([UsageProviderID], Date) async -> [UsageProviderID: String]

    let descriptors: [UsageProviderDescriptor]
    let makeContext: @Sendable (Date) async -> UsageFetchContext
    let isEnabled: @Sendable (UsageProviderID) -> Bool
    let resolveCredentials: CredentialResolver
    let hasNetworkConsent: @Sendable (UsageProviderID) -> Bool

    init(
        descriptors: [UsageProviderDescriptor] = UsageProviderRegistry.all,
        makeContext: @escaping @Sendable (Date) async -> UsageFetchContext = UsageRegistryReader
            .productionContext,
        isEnabled: @escaping @Sendable (UsageProviderID) -> Bool = UsageRegistryReader
            .productionIsEnabled,
        resolveCredentials: @escaping CredentialResolver = UsageRegistryReader
            .productionCredentials,
        hasNetworkConsent: @escaping @Sendable (UsageProviderID) -> Bool = UsageRegistryReader
            .productionNetworkConsent
    ) {
        self.descriptors = descriptors
        self.makeContext = makeContext
        self.isEnabled = isEnabled
        self.resolveCredentials = resolveCredentials
        self.hasNetworkConsent = hasNetworkConsent
    }

    /// Resolves every enabled, strategy-bearing descriptor through
    /// `resolveUsageSnapshot(strategies:context:)`, in registry order,
    /// keeping only snapshots that are `renderable`. A single shared
    /// `UsageFetchContext` (built once from `now`) serves every provider —
    /// providers read whichever slice of it they need (`credential`/
    /// `cookieHeader` are keyed by `UsageProviderID`).
    func snapshots(now: Date) async -> [UsageSnapshot] {
        let enabledDescriptors = descriptors.filter { descriptor in
            guard isEnabled(descriptor.id) else { return false }
            // `.piggybackNetwork` providers gate consent per credential (in
            // `productionCredentials`) so their LOCAL fallback strategy keeps
            // working while disconnected. `.localSessionPiggyback` providers
            // have only credential-bearing network strategies, so consent
            // gates the whole descriptor — otherwise Settings would say "Not
            // connected" while Rafu was already talking to the vendor.
            guard descriptor.authPattern.connectAffordance == .localSession else { return true }
            return hasNetworkConsent(descriptor.id)
        }
        let resolvedCredentials = await resolveCredentials(
            enabledDescriptors.map(\.id), now)
        let baseContext = await makeContext(now)
        let context = UsageFetchContext(
            now: baseContext.now,
            readFile: baseContext.readFile,
            http: baseContext.http,
            credential: { id in resolvedCredentials[id] ?? baseContext.credential(id) },
            cookieHeader: baseContext.cookieHeader)

        var results: [UsageSnapshot] = []
        for descriptor in enabledDescriptors {
            let strategies = descriptor.makeStrategies(context)
            guard !strategies.isEmpty else { continue }
            guard
                let snapshot = await resolveUsageSnapshot(
                    strategies: strategies, context: context),
                snapshot.renderable
            else { continue }
            results.append(snapshot)
        }
        return results
    }

    // MARK: - Production defaults

    /// Reads a single file at `path` UNDER the user's home directory —
    /// bounded to exactly the contract's single-file shape (see
    /// `UsageFetchContext.readFile`'s doc comment). No W0 strategy calls
    /// this; it exists for a future single-file consumer (e.g. an
    /// `auth.json`/token-file read).
    static func productionContext(_ now: Date) -> UsageFetchContext {
        productionContext(
            now,
            cookieHeader: { CookieHeaderCache.shared.header(for: $0) })
    }

    /// Injectable cookie closure keeps the production-context composition
    /// fixture-testable without reading the developer's real Keychain.
    static func productionContext(
        _ now: Date,
        cookieHeader: @escaping @Sendable (UsageProviderID) -> String?
    ) -> UsageFetchContext {
        UsageFetchContext(
            now: now,
            readFile: { path in
                let url = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent(path)
                return try? String(contentsOf: url, encoding: .utf8)
            },
            http: UsageHTTPClient(),
            // `snapshots(now:)` overlays its pre-resolved immutable map on
            // this base closure before any strategy sees the context.
            credential: { _ in nil },
            cookieHeader: cookieHeader
        )
    }

    static func productionNetworkConsent(_ id: UsageProviderID) -> Bool {
        UsageNetworkConsentStore().hasConsent(for: id)
    }

    static func productionIsEnabled(_ id: UsageProviderID) -> Bool {
        guard let descriptor = UsageProviderRegistry.descriptor(for: id) else { return false }
        return UsageEnableStore().isEnabled(id, default: descriptor.defaultEnabled)
    }

    /// Auth-file and Keychain reads are pre-resolved off the caller's actor,
    /// then captured as immutable strings by the synchronous context closure.
    /// External OAuth credentials require separate network consent and never
    /// use Rafu's persistent Keychain namespace. Order for Claude and Codex:
    /// the CLI's credential file, then the in-memory copy from Connect, then
    /// (Claude only, consent required, rate-limited) a fresh read of Claude
    /// Code's Keychain item.
    @concurrent
    static func productionCredentials(
        _ ids: [UsageProviderID], now: Date
    ) async -> [UsageProviderID: String] {
        var credentials: [UsageProviderID: String] = [:]

        for id in ids {
            switch id {
            case .claude, .codex:
                credentials[id] = await defaultAccountCredential(for: id, now: now)
            default:
                if let credential = try? await UsageCredentialStore.shared.credential(for: id) {
                    credentials[id] = credential
                }
            }
        }
        return credentials
    }

    /// The token of the default Claude or Codex account, or `nil`. Consent is
    /// checked first, again right before the Keychain read, and once more
    /// after it: a Disconnect during the read leaves no memory copy.
    static func defaultAccountCredential(
        for id: UsageProviderID,
        now: Date,
        store: UsageCredentialStore = .shared,
        hasConsent: @Sendable (UsageProviderID) -> Bool = {
            UsageNetworkConsentStore().hasConsent(for: $0)
        },
        fileReader: UsageOAuthConnector.CredentialFileReader = UsageOAuthConnector
            .productionCredentialFile(for:),
        keychainReader: UsageOAuthConnector.ClaudeKeychainReader = {
            await UsageOAuthConnector.productionClaudeKeychainCredential(
                timeLimit: UsageClaudeKeychainTool.backgroundTimeLimit)
        }
    ) async -> String? {
        guard hasConsent(id) else { return nil }
        if let encoded = usableFileCredential(fileReader(id), for: id, now: now) {
            return encoded
        }
        if let transient = await store.transientExternalCredential(for: id),
            let envelope = UsageExternalCredentialEnvelope.parse(transient),
            envelope.isUsable(for: id, at: now)
        {
            return transient
        }
        // Consent exists but no usable credential is left (Rafu relaunched,
        // or the token expired). See
        // `UsageCredentialStore.refreshClaudeKeychainCredential`.
        guard id == .claude, hasConsent(id) else { return nil }
        let refreshed = await store.refreshClaudeKeychainCredential(
            now: now, keychainReader: keychainReader)
        guard hasConsent(id) else {
            await store.removeTransientExternalCredential(for: id)
            return nil
        }
        return refreshed
    }

    /// The encoded minimal envelope of a CLI credential file when it parses
    /// and is not expired, else `nil`. Shared by the default account and the
    /// profile accounts so both use the same parser and size limit.
    static func usableFileCredential(_ contents: String?, for id: UsageProviderID, now: Date)
        -> String?
    {
        guard let contents else { return nil }
        let envelope: UsageExternalCredentialEnvelope?
        switch id {
        case .claude: envelope = UsageExternalCredentialParser.claude(contents: contents)
        case .codex: envelope = UsageExternalCredentialParser.codex(contents: contents)
        default: envelope = nil
        }
        guard let envelope, envelope.isUsable(for: id, at: now) else { return nil }
        return envelope.encoded()
    }

    /// The token of one connected profile account, in the order of the
    /// default account: the profile's credential file, then the memory copy
    /// of that account, then (Claude Code only, at most once in 15 minutes
    /// for that account) the one Keychain service of the profile's folder.
    /// Consent for the account is checked here too: first, again right
    /// before the Keychain read, and once more after it (a Disconnect can
    /// happen while the read runs; the memory copy is then dropped).
    static func profileCredential(
        _ profile: UsageAccountProfile,
        now: Date,
        store: UsageCredentialStore = .shared,
        hasConsent: @Sendable (UsageAccountID) -> Bool = {
            UsageNetworkConsentStore().hasConsent(for: $0)
        },
        fileReader: UsageOAuthConnector.ProfileCredentialFileReader = UsageOAuthConnector
            .productionProfileCredentialFile,
        keychainReader: @escaping UsageOAuthConnector.ProfileKeychainReader = {
            await UsageOAuthConnector.productionClaudeKeychainCredential(
                service: $0, timeLimit: UsageClaudeKeychainTool.backgroundTimeLimit)
        }
    ) async -> UsageProfileCredential {
        let account = profile.accountID
        guard profile.folder.hasPrefix("/"), hasConsent(account) else { return .unavailable }
        let provider = account.provider
        if let encoded = usableFileCredential(fileReader(profile), for: provider, now: now) {
            return .token(encoded)
        }
        if let transient = await store.transientExternalCredential(for: account),
            let envelope = UsageExternalCredentialEnvelope.parse(transient),
            envelope.isUsable(for: provider, at: now)
        {
            return .token(transient)
        }
        // Codex has no other source: its file is gone or no longer usable.
        guard profile.kind == .claude else { return .missing }
        guard hasConsent(account) else { return .unavailable }
        let service = UsageOAuthConnector.claudeKeychainService(forProfileFolder: profile.folder)
        let refreshed = await store.refreshClaudeKeychainCredential(
            for: account, now: now, keychainReader: { await keychainReader(service) })
        guard hasConsent(account) else {
            await store.removeTransientExternalCredential(for: account)
            return .unavailable
        }
        if let refreshed { return .token(refreshed) }
        return await store.isKeychainItemMissing(for: account) ? .missing : .unavailable
    }
}

/// What a refresh found for one connected profile account.
nonisolated enum UsageProfileCredential: Equatable, Sendable {
    /// The encoded minimal envelope for the request.
    case token(String)
    /// The profile's sign-in is not there (no usable file and, for Claude
    /// Code, no Keychain item of that folder): Settings says "Connect again".
    case missing
    /// Nothing usable now (no consent, the 15-minute gate, a denial, a time
    /// limit, a Keychain error). The local numbers show.
    case unavailable
}
