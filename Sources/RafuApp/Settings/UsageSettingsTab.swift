import RafuCore
import SwiftUI

/// Settings ▸ Usage ▸ Providers (agent-usage-providers.md, "Registration
/// panel"): registry-driven rows, one per provider whose `makeStrategies`
/// resolves to at least one strategy. Authentication-specific controls stay in
/// Settings; periodic notch refreshes consume only previously stored inputs.
///
/// The providers that are on come first. The others wait behind "more
/// providers". A switch does not move a row while the page shows.
struct UsageProvidersSection: View {
    @Environment(\.settingsIsNarrow) private var isNarrow
    let model: UsageSettingsModel
    let companion: NotchCompanionModel
    let profiles: AgentProfilesModel
    /// The providers that were on when the page came into view.
    @State private var listed: Set<UsageProviderID>?
    @State private var showsMore: Bool
    private let openRows: Set<UsageProviderID>

    /// - Parameter open: what is open at first, for tests and pictures.
    init(
        model: UsageSettingsModel, companion: NotchCompanionModel, profiles: AgentProfilesModel,
        open: UsageSettingsPage.Open = .init()
    ) {
        self.model = model
        self.companion = companion
        self.profiles = profiles
        _showsMore = State(initialValue: open.more)
        openRows = open.providers
    }

    var body: some View {
        SettingsSection(SettingsRowID.usageProviders.info.section) {
            SettingsRow(
                .usageProviders, text: UsageSettingsPresentation.providers,
                leavesNow: model.sendsRequests(
                    accounts: profiles.store.profiles.map { UsageAccountProfile($0).accountID }),
                control: { EmptyView() },
                actions: { EmptyView() }, below: { list })
        }
        .onSettingsPageShown { listed = enabled }
    }

    private var enabled: Set<UsageProviderID> {
        Set(model.visibleRows.map(\.id).filter(model.isEnabled))
    }

    private var list: some View {
        let first = listed ?? enabled
        let rows = model.visibleRows
        let more = rows.filter { !first.contains($0.id) }
        return VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty {
                Text("No usage providers are available yet.").modifier(UsageRowNote())
            } else {
                if !isNarrow { UsageProviderHeader() }
                ForEach(rows.filter { first.contains($0.id) }) { row($0) }
                if !more.isEmpty {
                    UsageLine()
                    UsageFoldButton(
                        title: "\(more.count) more provider\(more.count == 1 ? "" : "s")",
                        isOpen: $showsMore)
                    if showsMore { ForEach(more) { row($0) } }
                }
            }
        }
    }

    private func row(_ row: UsageSettingsModel.Row) -> some View {
        VStack(spacing: 0) {
            UsageLine()
            UsageProviderRow(
                row: row, model: model, companion: companion, profiles: profiles,
                isOpen: openRows.contains(row.id))
        }
    }
}

/// The widths of the columns of the provider list.
private nonisolated enum UsageProviderColumns {
    static let state: CGFloat = 132
    static let controls: CGFloat = 212
}

private struct UsageProviderHeader: View {
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Text("Provider").frame(maxWidth: .infinity, alignment: .leading)
            Text("State").rafuFrame(width: UsageProviderColumns.state, alignment: .leading)
            Text("On").rafuFrame(width: UsageProviderColumns.controls, alignment: .trailing)
        }
        .font(.rafu(11, weight: .semibold))
        .foregroundStyle(theme.palette.textSecondary)
        .padding(.vertical, 4)
        .accessibilityHidden(true)
    }
}

private struct UsageLine: View {
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Rectangle().fill(theme.palette.borderSubtle).frame(height: 1)
    }
}

/// A quiet line of text in the provider list.
private struct UsageRowNote: ViewModifier {
    @Environment(\.rafuTheme) private var theme

    func body(content: Content) -> some View {
        content
            .font(.rafu(11.5))
            .foregroundStyle(theme.palette.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// "13 more providers", with a chevron.
private struct UsageFoldButton: View {
    @Environment(\.rafuTheme) private var theme
    @State private var isHovering = false
    let title: String
    @Binding var isOpen: Bool

    var body: some View {
        Button {
            isOpen.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.rafu(9.5, weight: .semibold))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .rafuFrame(width: 24)
                Text(title).font(.rafu(12))
                Spacer(minLength: 0)
            }
            .foregroundStyle(isHovering ? theme.palette.textPrimary : theme.palette.textSecondary)
            .rafuFrame(minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .accessibilityLabel(title)
        .accessibilityValue(isOpen ? "Open" : "Closed")
    }
}

/// Pure rules and words of the Usage page: the one sentence of each row for
/// each state, reordering, the state of a provider, and when a provider's
/// privacy explanation stays on screen.
nonisolated enum UsageSettingsPresentation {
    static func ringColours(_ palette: UsageRingPalette) -> String? {
        palette == .color ? nil : "One ink at different strengths."
    }

    static func titleBarRings(_ isOn: Bool) -> String {
        isOn
            ? "Small rings on a terminal in an Ensemble."
            : "Show Usage in the menu of a terminal still works."
    }

    static func profileNames(_ isOn: Bool) -> String {
        isOn
            ? "In the notch, the menu bar and widgets."
            : "They show \u{201C}Claude 1\u{201D} or \u{201C}Codex 2\u{201D}, with no icon."
    }

    static func order(isEmpty: Bool) -> String {
        isEmpty
            ? "Turn on a provider below to arrange the list."
            : "The Usage list at the notch starts with the first \(UsageDisplayPolicy.frontLineCap) that have data."
    }

    /// The mark of a row after the first places.
    static let afterFirst = "After the first \(UsageDisplayPolicy.frontLineCap)"

    static let providers =
        "Rafu reads only numbers: percent used, token totals, cost and reset times."

    /// A drop of one provider on another: it takes the place of the other one.
    static func move<ID: Equatable>(_ id: ID, onto target: ID, in order: [ID])
        -> (source: IndexSet, destination: Int)?
    {
        guard id != target, let from = order.firstIndex(of: id),
            let to = order.firstIndex(of: target)
        else { return nil }
        return (IndexSet(integer: from), from < to ? to + 1 : to)
    }

    /// The last numbers in one line: "5h 29% · 7d 62% used", else the tokens or
    /// the cost. `nil` without a number.
    static func numbers(_ card: UsageProviderCardModel, mode: UsageDisplayMode) -> String? {
        let windows = UsageCardPresentation.ringWindows(card.snapshot).compactMap {
            window -> String? in
            guard let fraction = UsageRingLevel.fraction(percent: mode.percent(for: window))
            else { return nil }
            let label = UsageWindowPresentation.shortLabel(for: window)
            return "\(label) \(Int((fraction * 100).rounded()))%"
        }
        let line =
            windows.isEmpty
            ? UsageCardPresentation.tokenLine(card.snapshot) ?? card.snapshot.costLine
            : windows.joined(separator: " · ") + " " + mode.word
        return line.map { card.isStale ? $0 + " · last good update" : $0 }
    }

    /// The state of a profile account in a few words.
    @MainActor
    static func profileState(
        connection: UsageSettingsModel.ConnectionState, check: AgentProfileCheckState,
        isEligible: Bool, isMissing: Bool
    ) -> String {
        switch connection {
        case .connected: return isMissing ? "connect again" : "connected"
        case .connecting: return "connecting"
        case .failed: return "connection failed"
        case .disconnected: break
        }
        switch check {
        case .notChecked: return "needs a sign-in check"
        case .checking: return "checking the sign-in"
        case .checked: return isEligible ? "not connected" : "local numbers"
        }
    }

    /// The state with an icon. The word carries the meaning.
    static func stateMark(_ label: String) -> SettingsMark {
        switch label {
        case "Connected", "Local", "Key stored", "Session imported":
            SettingsMark(text: label, symbol: "checkmark", tone: .good)
        case "Connection failed":
            SettingsMark(text: label, symbol: "exclamationmark.triangle", tone: .risk)
        case "Connecting…": SettingsMark(text: label, symbol: "ellipsis")
        case "Unavailable": SettingsMark(text: label, symbol: "lock")
        case "No key": SettingsMark(text: label, symbol: "key")
        case "No session": SettingsMark(text: label, symbol: "globe")
        default: SettingsMark(text: label, symbol: "minus.circle")
        }
    }

    /// Moves `displayed` (a subsequence of `full`) the way `List.onMove`
    /// asks, then puts the result back into the slots `displayed` occupied.
    /// Entries of `full` that are not displayed (disabled providers) keep
    /// their exact positions, so they resume their place when re-enabled.
    static func reordered<ID: Hashable>(
        full: [ID], displayed: [ID], fromOffsets source: IndexSet, toOffset destination: Int
    ) -> [ID] {
        var moved = displayed
        moved.move(fromOffsets: source, toOffset: destination)
        let shown = Set(displayed)
        var iterator = moved.makeIterator()
        return full.map { id in
            shown.contains(id) ? (iterator.next() ?? id) : id
        }
    }

    /// Whether a provider's explanation of what Rafu reads is shown in full.
    /// It stays visible until the user has taken the step that lets Rafu read
    /// that provider (Connect, store a key, import a session, or — for
    /// providers with nothing to connect — turn it on), so consent is
    /// informed. Afterwards it moves behind a "What Rafu reads" disclosure.
    static func showsDisclosureInline(
        authPattern: UsageAuthPattern,
        isEnabled: Bool,
        isConnected: Bool,
        hasStoredKey: Bool,
        hasImportedSession: Bool
    ) -> Bool {
        switch authPattern {
        case .piggybackNetwork, .localSessionPiggyback: !isConnected
        case .apiKey: !hasStoredKey
        case .cookieImport: !hasImportedSession
        case .localZeroConfig: !isEnabled
        case .unavailable: true
        }
    }

    /// The one-word state shown in the row's capsule. Words, never colour.
    @MainActor
    static func statusLabel(
        authPattern: UsageAuthPattern,
        isEnabled: Bool,
        connection: UsageSettingsModel.ConnectionState,
        hasStoredKey: Bool,
        hasImportedSession: Bool
    ) -> String {
        switch authPattern {
        case .unavailable:
            return "Unavailable"
        case .localZeroConfig:
            return isEnabled ? "Local" : "Off"
        case .piggybackNetwork, .localSessionPiggyback:
            switch connection {
            case .connected: return "Connected"
            case .connecting: return "Connecting…"
            case .failed: return "Connection failed"
            case .disconnected: return isEnabled ? "Not connected" : "Off"
            }
        case .apiKey:
            return hasStoredKey ? "Key stored" : "No key"
        case .cookieImport:
            return hasImportedSession ? "Session imported" : "No session"
        }
    }
}

nonisolated enum UsageAPIKeyInputIssue: Equatable, Sendable {
    case keyRequired
    case invalidKey
    case keychainUnavailable
    case testFailed
    case cancelled
}

nonisolated enum UsageAPIKeyOperationState: Equatable, Sendable {
    case loading
    case idle
    case saving
    case saved
    case testing
    case removing
    case succeeded
    case failed(UsageAPIKeyInputIssue)
}

nonisolated enum UsageCookieInputIssue: Equatable, Sendable {
    case needsFullDiskAccess
    case noMatchingCookies
    case browserUnavailable
    case keychainUnavailable
    case invalidRequest
    case cancelled
}

nonisolated enum UsageCookieOperationState: Equatable, Sendable {
    case loading
    case idle
    case importing
    case imported(Browser)
    case removing
    case failed(UsageCookieInputIssue)
}

/// The section's state: registry visibility, enable state, OAuth consent, and
/// redacted credential/cookie operation status. Secret text remains owned by
/// each `SecureField`; this observable model never stores an API key or cookie.
@MainActor
@Observable
final class UsageSettingsModel {
    struct Row: Identifiable {
        let id: UsageProviderID
        let displayName: String
        let disclosure: String
        let authPattern: UsageAuthPattern
    }

    enum ConnectionState: Equatable {
        case disconnected
        case connecting
        case connected
        case failed(UsageOAuthConnectionIssue)
    }

    private(set) var visibleRows: [Row] = []
    private(set) var connectionStateByID: [UsageProviderID: ConnectionState] = [:]
    private(set) var accountConnectionStateByID: [UsageAccountID: ConnectionState] = [:]
    private(set) var apiKeyStateByID: [UsageProviderID: UsageAPIKeyOperationState] = [:]
    private(set) var hasStoredAPIKeyByID: [UsageProviderID: Bool] = [:]
    private(set) var cookieStateByID: [UsageProviderID: UsageCookieOperationState] = [:]
    private(set) var hasImportedCookieByID: [UsageProviderID: Bool] = [:]

    private let enableStore: UsageEnableStore
    private let oauthConnector: UsageOAuthConnector
    private let inputClient: UsageProviderInputClient
    private let stripOrderStore: UsageStripOrderStore
    private let defaultEnabledByID: [UsageProviderID: Bool]
    private let rowsByID: [UsageProviderID: Row]
    private var enabledByID: [UsageProviderID: Bool] = [:]
    private var stripOrderIDs: [UsageProviderID] = []
    private var isLoadingInputStatuses = false
    private var didLoadInputStatuses = false

    /// `probeContext` never performs real I/O. It checks only whether a
    /// descriptor has landed, without risking network, filesystem, or
    /// Keychain access merely because Settings opened.
    init(
        descriptors: [UsageProviderDescriptor] = UsageProviderRegistry.all,
        enableStore: UsageEnableStore = UsageEnableStore(),
        oauthConnector: UsageOAuthConnector = UsageOAuthConnector(),
        inputClient: UsageProviderInputClient = .production,
        stripOrderStore: UsageStripOrderStore = UsageStripOrderStore(),
        probeContext: UsageFetchContext = UsageSettingsModel.probeContext()
    ) {
        self.enableStore = enableStore
        self.oauthConnector = oauthConnector
        self.inputClient = inputClient
        self.stripOrderStore = stripOrderStore
        let rows = descriptors.compactMap { descriptor -> Row? in
            guard !descriptor.makeStrategies(probeContext).isEmpty else { return nil }
            return Row(
                id: descriptor.id,
                displayName: descriptor.displayName,
                disclosure: descriptor.disclosure,
                authPattern: descriptor.authPattern)
        }
        visibleRows = rows
        rowsByID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        stripOrderIDs = Self.effectiveStripOrder(
            stored: stripOrderStore.order(), visibleIDs: rows.map(\.id))
        defaultEnabledByID = Dictionary(
            uniqueKeysWithValues: descriptors.map { ($0.id, $0.defaultEnabled) })
        for descriptor in descriptors {
            enabledByID[descriptor.id] = enableStore.isEnabled(
                descriptor.id, default: descriptor.defaultEnabled)
            switch descriptor.authPattern {
            case .piggybackNetwork, .localSessionPiggyback:
                connectionStateByID[descriptor.id] =
                    oauthConnector.hasConsent(for: descriptor.id) ? .connected : .disconnected
            case .apiKey:
                apiKeyStateByID[descriptor.id] = .loading
                hasStoredAPIKeyByID[descriptor.id] = false
            case .cookieImport:
                cookieStateByID[descriptor.id] = .loading
                hasImportedCookieByID[descriptor.id] = false
            case .localZeroConfig, .unavailable:
                break
            }
        }
    }

    func isEnabled(_ id: UsageProviderID) -> Bool {
        enabledByID[id] ?? defaultEnabledByID[id] ?? false
    }

    func setEnabled(_ value: Bool, for id: UsageProviderID) {
        enabledByID[id] = value
        enableStore.setEnabled(value, for: id)
    }

    func binding(for id: UsageProviderID) -> Binding<Bool> {
        Binding(get: { self.isEnabled(id) }, set: { self.setEnabled($0, for: id) })
    }

    /// Whether Rafu can send a usage request now: a provider that is on and
    /// connected, or one that is on and asks with a key or a browser session (a
    /// key can also come from the environment).
    func sendsRequests(accounts: [UsageAccountID]) -> Bool {
        visibleRows.contains { row in
            guard isEnabled(row.id), UsageProviderWords.of(row.id).sends != nil else {
                return false
            }
            switch row.authPattern {
            case .apiKey, .cookieImport: return true
            case .piggybackNetwork, .localSessionPiggyback:
                return connectionState(for: row.id) == .connected
                    || accounts.contains {
                        $0.provider == row.id && accountConnectionState(for: $0) == .connected
                    }
            case .localZeroConfig, .unavailable: return false
            }
        }
    }

    // MARK: Notch strip order

    /// The number of front-line strip slots the order's first entries fill.
    var stripFrontLineCap: Int { UsageDisplayPolicy.frontLineCap }

    /// Enabled providers in their stored strip order — the reorderable
    /// candidates for the notch front line. Disabled providers never produce
    /// a snapshot, so they are excluded from the arrangement entirely.
    func stripOrderedEnabledRows() -> [Row] {
        stripOrderIDs.compactMap { id in
            guard isEnabled(id), let row = rowsByID[id],
                row.authPattern != .unavailable
            else { return nil }
            return row
        }
    }

    /// Moves `id` one position earlier (`up`) or later within the enabled
    /// strip order and persists the full order. Disabled providers keep their
    /// relative order at the tail so they resume their place if re-enabled.
    func moveStripProvider(_ id: UsageProviderID, up: Bool) {
        var enabled = stripOrderIDs.filter { isEnabled($0) }
        guard let index = enabled.firstIndex(of: id) else { return }
        let target = up ? index - 1 : index + 1
        guard enabled.indices.contains(target) else { return }
        enabled.swapAt(index, target)
        let disabled = stripOrderIDs.filter { !isEnabled($0) }
        stripOrderIDs = enabled + disabled
        stripOrderStore.setOrder(stripOrderIDs)
    }

    /// Applies a drag from `List.onMove`. `source` and `destination` index
    /// `stripOrderedEnabledRows()`; disabled providers keep their positions.
    func moveStripProviders(fromOffsets source: IndexSet, toOffset destination: Int) {
        let displayed = stripOrderedEnabledRows().map(\.id)
        let reordered = UsageSettingsPresentation.reordered(
            full: stripOrderIDs, displayed: displayed,
            fromOffsets: source, toOffset: destination)
        guard reordered != stripOrderIDs else { return }
        stripOrderIDs = reordered
        stripOrderStore.setOrder(stripOrderIDs)
    }

    /// Stored order (filtered to still-visible providers) first, then any
    /// visible provider not yet arranged, in registry order — so a newly
    /// shipped provider joins the tail rather than vanishing.
    private static func effectiveStripOrder(
        stored: [UsageProviderID], visibleIDs: [UsageProviderID]
    ) -> [UsageProviderID] {
        let visible = Set(visibleIDs)
        var result = stored.filter { visible.contains($0) }
        let placed = Set(result)
        result.append(contentsOf: visibleIDs.filter { !placed.contains($0) })
        return result
    }

    func connectionState(for id: UsageProviderID) -> ConnectionState {
        connectionStateByID[id] ?? .disconnected
    }

    /// The row's own auth pattern decides what connecting means, so a
    /// provider with no connection path can never be handed to a credential
    /// lookup that has no entry for it.
    func connectAffordance(for id: UsageProviderID) -> UsageConnectAffordance {
        rowsByID[id]?.authPattern.connectAffordance ?? .none
    }

    func connect(_ id: UsageProviderID, now: Date = Date()) async {
        guard connectionState(for: id) != .connecting else { return }
        let affordance = connectAffordance(for: id)
        guard affordance != .none else {
            connectionStateByID[id] = .failed(.unsupportedProvider)
            return
        }
        connectionStateByID[id] = .connecting
        switch await oauthConnector.connect(id, affordance: affordance, now: now) {
        case .connected:
            connectionStateByID[id] = .connected
        case .failed(let issue):
            connectionStateByID[id] = .failed(issue)
        }
    }

    func disconnect(_ id: UsageProviderID) async {
        await oauthConnector.disconnect(id)
        connectionStateByID[id] = .disconnected
    }

    // MARK: Profile accounts

    /// The Connect state of one profile account. Before the first Connect
    /// or Disconnect in this window it is read from the consent store.
    func accountConnectionState(for account: UsageAccountID) -> ConnectionState {
        accountConnectionStateByID[account]
            ?? (oauthConnector.hasConsent(for: account) ? .connected : .disconnected)
    }

    /// Connect for one profile. Does nothing for a profile whose last status
    /// check is not a subscription (Claude Code) or ChatGPT (Codex) sign-in;
    /// the view offers no button then.
    func connect(profile: UsageAccountProfile, status: AgentProfileStatus?, now: Date = Date())
        async
    {
        let account = profile.accountID
        guard accountConnectionState(for: account) != .connecting,
            UsageAccountConnectRule.isEligible(kind: profile.kind, status: status)
        else { return }
        accountConnectionStateByID[account] = .connecting
        switch await oauthConnector.connect(profile: profile, now: now) {
        case .connected:
            accountConnectionStateByID[account] = .connected
        case .failed(let issue):
            accountConnectionStateByID[account] = .failed(issue)
        }
    }

    /// Disconnect for one profile account. No other account changes.
    func disconnect(account: UsageAccountID) async {
        await oauthConnector.disconnect(account: account)
        accountConnectionStateByID[account] = .disconnected
    }

    func loadInputStatuses() async {
        guard !didLoadInputStatuses, !isLoadingInputStatuses else { return }
        isLoadingInputStatuses = true
        defer { isLoadingInputStatuses = false }

        for row in visibleRows {
            guard !Task.isCancelled else { return }
            switch row.authPattern {
            case .apiKey:
                do {
                    hasStoredAPIKeyByID[row.id] =
                        try await inputClient.loadCredential(row.id) != nil
                    guard !Task.isCancelled else { return }
                    apiKeyStateByID[row.id] = .idle
                } catch is CancellationError {
                    return
                } catch {
                    apiKeyStateByID[row.id] = .failed(.keychainUnavailable)
                }
            case .cookieImport:
                hasImportedCookieByID[row.id] = await inputClient.hasImportedCookie(row.id)
                guard !Task.isCancelled else { return }
                cookieStateByID[row.id] = .idle
            case .localZeroConfig, .piggybackNetwork, .localSessionPiggyback, .unavailable:
                break
            }
        }
        didLoadInputStatuses = true
    }

    func apiKeyState(for id: UsageProviderID) -> UsageAPIKeyOperationState {
        apiKeyStateByID[id] ?? .idle
    }

    func hasStoredAPIKey(for id: UsageProviderID) -> Bool {
        hasStoredAPIKeyByID[id] ?? false
    }

    @discardableResult
    func saveAPIKey(_ draft: String, for id: UsageProviderID) async -> Bool {
        guard !apiKeyOperationIsRunning(for: id) else { return false }
        let candidate = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else {
            apiKeyStateByID[id] = .failed(.keyRequired)
            return false
        }
        guard let credential = UsageCredentialValidation.normalized(candidate) else {
            apiKeyStateByID[id] = .failed(.invalidKey)
            return false
        }

        apiKeyStateByID[id] = .saving
        do {
            try await inputClient.writeCredential(credential, id)
            hasStoredAPIKeyByID[id] = true
            apiKeyStateByID[id] = .saved
            return true
        } catch is CancellationError {
            apiKeyStateByID[id] = .failed(.cancelled)
        } catch {
            apiKeyStateByID[id] = .failed(.keychainUnavailable)
        }
        return false
    }

    func testAPIKey(_ draft: String, for id: UsageProviderID, now: Date = Date()) async {
        guard !apiKeyOperationIsRunning(for: id) else { return }

        let rawCandidate = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let credential: String
        if rawCandidate.isEmpty {
            do {
                guard let stored = try await inputClient.loadCredential(id) else {
                    apiKeyStateByID[id] = .failed(.keyRequired)
                    return
                }
                credential = stored
                hasStoredAPIKeyByID[id] = true
            } catch is CancellationError {
                apiKeyStateByID[id] = .failed(.cancelled)
                return
            } catch {
                apiKeyStateByID[id] = .failed(.keychainUnavailable)
                return
            }
        } else {
            guard let candidate = UsageCredentialValidation.normalized(rawCandidate) else {
                apiKeyStateByID[id] = .failed(.invalidKey)
                return
            }
            guard await saveAPIKey(candidate, for: id) else { return }
            credential = candidate
        }

        guard !Task.isCancelled else {
            apiKeyStateByID[id] = .failed(.cancelled)
            return
        }
        apiKeyStateByID[id] = .testing
        switch await inputClient.testAPIKey(id, credential, now) {
        case .succeeded:
            apiKeyStateByID[id] = .succeeded
        case .failed:
            apiKeyStateByID[id] = .failed(.testFailed)
        case .cancelled:
            apiKeyStateByID[id] = .failed(.cancelled)
        }
    }

    func removeAPIKey(for id: UsageProviderID) async {
        guard !apiKeyOperationIsRunning(for: id) else { return }
        apiKeyStateByID[id] = .removing
        do {
            try await inputClient.removeCredential(id)
            hasStoredAPIKeyByID[id] = false
            apiKeyStateByID[id] = .idle
        } catch is CancellationError {
            apiKeyStateByID[id] = .failed(.cancelled)
        } catch {
            apiKeyStateByID[id] = .failed(.keychainUnavailable)
        }
    }

    func clearAPIKeyFeedback(for id: UsageProviderID) {
        switch apiKeyState(for: id) {
        case .saved, .succeeded, .failed:
            apiKeyStateByID[id] = .idle
        case .loading, .idle, .saving, .testing, .removing:
            break
        }
    }

    func cookieState(for id: UsageProviderID) -> UsageCookieOperationState {
        cookieStateByID[id] ?? .idle
    }

    func hasImportedCookie(for id: UsageProviderID) -> Bool {
        hasImportedCookieByID[id] ?? false
    }

    func importCookies(for id: UsageProviderID, from browser: Browser) async {
        guard !cookieOperationIsRunning(for: id) else { return }
        cookieStateByID[id] = .importing
        switch await inputClient.importCookies(id, browser) {
        case .imported(let importedBrowser):
            hasImportedCookieByID[id] = true
            cookieStateByID[id] = .imported(importedBrowser)
        case .needsFullDiskAccess:
            cookieStateByID[id] = .failed(.needsFullDiskAccess)
        case .noMatchingCookies:
            cookieStateByID[id] = .failed(.noMatchingCookies)
        case .browserUnavailable:
            cookieStateByID[id] = .failed(.browserUnavailable)
        case .storageFailed:
            cookieStateByID[id] = .failed(.keychainUnavailable)
        case .invalidRequest:
            cookieStateByID[id] = .failed(.invalidRequest)
        case .cancelled:
            cookieStateByID[id] = .failed(.cancelled)
        }
    }

    func removeCookies(for id: UsageProviderID) async {
        guard !cookieOperationIsRunning(for: id) else { return }
        cookieStateByID[id] = .removing
        do {
            try await inputClient.removeCookies(id)
            hasImportedCookieByID[id] = false
            cookieStateByID[id] = .idle
        } catch is CancellationError {
            cookieStateByID[id] = .failed(.cancelled)
        } catch {
            cookieStateByID[id] = .failed(.keychainUnavailable)
        }
    }

    func clearCookieFeedback(for id: UsageProviderID) {
        switch cookieState(for: id) {
        case .imported, .failed:
            cookieStateByID[id] = .idle
        case .loading, .idle, .importing, .removing:
            break
        }
    }

    static func probeContext() -> UsageFetchContext {
        UsageFetchContext(
            now: Date(),
            readFile: { _ in nil },
            http: .noop,
            credential: { _ in nil },
            cookieHeader: { _ in nil })
    }

    private func apiKeyOperationIsRunning(for id: UsageProviderID) -> Bool {
        switch apiKeyState(for: id) {
        case .saving, .testing, .removing:
            true
        case .loading, .idle, .saved, .succeeded, .failed:
            false
        }
    }

    private func cookieOperationIsRunning(for id: UsageProviderID) -> Bool {
        switch cookieState(for: id) {
        case .importing, .removing:
            true
        case .loading, .idle, .imported, .failed:
            false
        }
    }
}

/// One provider: its state, Connect or the step to add a key or a session,
/// "What Rafu reads", and the switch. The chevron opens the numbers, the
/// profile accounts and the controls of a key or a browser session.
private struct UsageProviderRow: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.settingsIsNarrow) private var isNarrow
    let row: UsageSettingsModel.Row
    let model: UsageSettingsModel
    let companion: NotchCompanionModel
    let profiles: AgentProfilesModel
    @State private var isOpen: Bool
    @State private var showsReads = false

    init(
        row: UsageSettingsModel.Row, model: UsageSettingsModel, companion: NotchCompanionModel,
        profiles: AgentProfilesModel, isOpen: Bool
    ) {
        self.row = row
        self.model = model
        self.companion = companion
        self.profiles = profiles
        _isOpen = State(initialValue: isOpen)
    }

    var body: some View {
        let card = model.isEnabled(row.id) ? companion.usageCard(for: row.id) : nil
        let accounts = accounts
        let hasMore = card != nil || !accounts.isEmpty || inputKind != nil
        VStack(alignment: .leading, spacing: 5) {
            header(card: card, accounts: accounts, hasMore: hasMore)
            Group {
                notes
                if showsReads { reads }
                if isOpen, hasMore { more(card: card, accounts: accounts) }
            }
            .padding(.leading, 30)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(row.displayName)
    }

    // MARK: The line of the provider

    private func header(
        card: UsageProviderCardModel?, accounts: [AgentProfile], hasMore: Bool
    ) -> some View {
        let mark = SettingsMarkView(mark: UsageSettingsPresentation.stateMark(statusLabel))
            .accessibilityLabel("Status: \(statusLabel)")
        return HStack(spacing: 6) {
            RafuIconButton(
                "\(isOpen ? "Close" : "Open") \(row.displayName)",
                icon: isOpen ? "chevron.down" : "chevron.right",
                tooltip: isOpen ? "Hide the numbers and accounts" : "Show the numbers and accounts",
                size: 24, iconSize: 9.5
            ) { isOpen.toggle() }
            .opacity(hasMore ? 1 : 0)
            .disabled(!hasMore)
            .accessibilityHidden(!hasMore)
            VStack(alignment: .leading, spacing: 2) {
                MeetingFlowLayout(spacing: 6, lineSpacing: 2) {
                    HStack(spacing: 6) {
                        UsageProviderMark(id: row.id, size: 15)
                        Text(row.displayName)
                            .font(.rafu(13, weight: .semibold))
                            .foregroundStyle(theme.palette.textPrimary)
                    }
                    if isNarrow { mark }
                }
                if !isOpen, let card,
                    let numbers = UsageSettingsPresentation.numbers(
                        card, mode: companion.usageDisplayMode)
                {
                    Text(numbers).monospacedDigit().modifier(UsageRowNote())
                }
                if !isOpen, !accounts.isEmpty {
                    Text("Profiles: " + accounts.map(accountWords).joined(separator: " · "))
                        .modifier(UsageRowNote())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isNarrow {
                controls
            } else {
                mark.rafuFrame(width: UsageProviderColumns.state, alignment: .leading)
                controls.rafuFrame(width: UsageProviderColumns.controls, alignment: .trailing)
            }
        }
    }

    private var controls: some View {
        HStack(spacing: 5) {
            action
            RafuIconButton(
                "What Rafu reads for \(row.displayName)", icon: "info.circle",
                tooltip: showsReads ? "Hide what Rafu reads" : "What Rafu reads",
                isActive: showsReads, size: 24, iconSize: 13
            ) { showsReads.toggle() }
            .accessibilityValue(showsReads ? "Open" : "Closed")
            Toggle(row.displayName, isOn: model.binding(for: row.id))
                .toggleStyle(CustomizeSwitchStyle())
                .disabled(row.authPattern == .unavailable)
        }
    }

    @ViewBuilder
    private var action: some View {
        switch row.authPattern {
        case .piggybackNetwork, .localSessionPiggyback:
            UsageOAuthConnectButton(
                providerName: row.displayName, state: connection,
                connect: {
                    await model.connect(row.id)
                    companion.refreshUsage(force: true)
                },
                disconnect: {
                    await model.disconnect(row.id)
                    companion.refreshUsage(force: true)
                })
        case .apiKey, .cookieImport:
            if let inputKind, !isOpen {
                Button(inputKind.actionTitle(isStored: isStored)) { isOpen = true }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .fixedSize()
                    .accessibilityLabel(
                        "\(inputKind.actionTitle(isStored: isStored)) \(row.displayName)")
            }
        case .localZeroConfig, .unavailable:
            EmptyView()
        }
    }

    // MARK: What Rafu reads

    /// What a user must see without a click: a problem, a step that runs, and
    /// what Rafu reads until the user took the step that allows it.
    @ViewBuilder
    private var notes: some View {
        switch connection {
        case .connecting where isOAuthPattern:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(connectionText).modifier(UsageRowNote())
            }
            .accessibilityElement(children: .combine)
        case .failed where isOAuthPattern:
            SettingsWarningLine(text: connectionText)
        default:
            EmptyView()
        }
        if !isOpen, let problem = inputProblem { SettingsWarningLine(text: problem) }
        if row.authPattern == .unavailable {
            Label(UsageProviderText.unavailable(row.displayName), systemImage: "info.circle")
                .modifier(UsageRowNote())
                .accessibilityElement(children: .combine)
        } else if showsDisclosureInline, !showsReads {
            UsageProviderWordsView(words: .of(row.id))
        }
    }

    private var reads: some View {
        VStack(alignment: .leading, spacing: 4) {
            if row.authPattern != .unavailable { UsageProviderWordsView(words: .of(row.id)) }
            Text(row.disclosure).modifier(UsageRowNote())
            if isOAuthPattern, connection == .connected || connection == .disconnected {
                Text(connectionText)
                    .modifier(UsageRowNote())
                    .accessibilityLabel("Connection status: \(connectionText)")
            }
        }
        .textSelection(.enabled)
        .padding(EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.palette.hover, in: .rect(cornerRadius: 6, style: .continuous))
    }

    // MARK: Behind the chevron

    @ViewBuilder
    private func more(card: UsageProviderCardModel?, accounts: [AgentProfile]) -> some View {
        if let card {
            UsageProviderCardView(
                card: card, providerID: row.id, displayName: row.displayName,
                authPattern: row.authPattern, mode: companion.usageDisplayMode,
                isRefreshing: companion.isUsageRefreshing, compact: false,
                ink: .settings(
                    theme: theme, palette: companion.usageRingPalette,
                    increasedContrast: contrast == .increased),
                connect: cardConnectAction)
        }
        ForEach(accounts) { profile in
            UsageLine()
            UsageSettingsAccountCard(
                profile: profile, displayName: row.displayName, model: model,
                companion: companion, profiles: profiles)
        }
        switch inputKind {
        case .key: UsageAPIKeyControls(row: row, model: model)
        case .session: UsageCookieImportControls(row: row, model: model)
        case nil: EmptyView()
        }
    }

    /// The card's "Connect for exact usage…" runs the same Connect flow as
    /// the row's Connect button. `nil` while a Connect is already running.
    private var cardConnectAction: (@MainActor () -> Void)? {
        guard connection != .connecting else { return nil }
        let model = model
        let companion = companion
        let id = row.id
        return {
            Task {
                await model.connect(id)
                companion.refreshUsage(force: true)
            }
        }
    }

    // MARK: Values

    /// The profile accounts, only while the provider is on.
    private var accounts: [AgentProfile] {
        guard model.isEnabled(row.id), let kind = AgentProfileKind(usageProvider: row.id) else {
            return []
        }
        return profiles.store.profiles(of: kind)
    }

    private func accountWords(_ profile: AgentProfile) -> String {
        let account = UsageAccountProfile(profile).accountID
        let check = profiles.state(of: AgentProfilesModel.Row(target: .profile(profile)))
        let state = UsageSettingsPresentation.profileState(
            connection: model.accountConnectionState(for: account), check: check,
            isEligible: UsageAccountConnectRule.isEligible(
                kind: profile.kind, status: check.status),
            isMissing: companion.usageAccountMissingIDs.contains(account))
        return "\u{201C}\(profile.name)\u{201D} \(state)"
    }

    private var inputKind: UsageInputKind? {
        switch row.authPattern {
        case .apiKey: .key
        case .cookieImport: .session
        case .piggybackNetwork, .localSessionPiggyback, .localZeroConfig, .unavailable: nil
        }
    }

    private var isStored: Bool {
        inputKind == .key
            ? model.hasStoredAPIKey(for: row.id) : model.hasImportedCookie(for: row.id)
    }

    /// The problem of a key or a session. The open controls show it themselves.
    private var inputProblem: String? {
        switch inputKind {
        case .key:
            guard case .failed = model.apiKeyState(for: row.id) else { return nil }
            return UsageProviderText.key(model.apiKeyState(for: row.id), isStored: isStored)
        case .session:
            guard case .failed = model.cookieState(for: row.id) else { return nil }
            return UsageProviderText.session(
                model.cookieState(for: row.id), isStored: isStored, browser: nil)
        case nil: return nil
        }
    }

    private var connection: UsageSettingsModel.ConnectionState {
        model.connectionState(for: row.id)
    }

    private var connectionText: String {
        UsageProviderText.connection(
            connection, affordance: row.authPattern.connectAffordance, name: row.displayName)
    }

    private var isOAuthPattern: Bool { row.authPattern.connectAffordance != .none }

    private var statusLabel: String {
        UsageSettingsPresentation.statusLabel(
            authPattern: row.authPattern,
            isEnabled: model.isEnabled(row.id),
            connection: connection,
            hasStoredKey: model.hasStoredAPIKey(for: row.id),
            hasImportedSession: model.hasImportedCookie(for: row.id))
    }

    private var showsDisclosureInline: Bool {
        UsageSettingsPresentation.showsDisclosureInline(
            authPattern: row.authPattern,
            isEnabled: model.isEnabled(row.id),
            isConnected: connection == .connected,
            hasStoredKey: model.hasStoredAPIKey(for: row.id),
            hasImportedSession: model.hasImportedCookie(for: row.id))
    }
}

/// What the user gives to a provider with no sign-in on this Mac.
private enum UsageInputKind {
    case key, session

    func actionTitle(isStored: Bool) -> String {
        switch self {
        case .key: isStored ? "Edit Key…" : "Add a Key…"
        case .session: isStored ? "Edit Session…" : "Import from Browser…"
        }
    }
}

/// What Rafu reads on this Mac and what leaves it, as two lines.
private struct UsageProviderWordsView: View {
    @Environment(\.rafuTheme) private var theme
    let words: UsageProviderWords

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            line("desktopcomputer", "On this Mac", words.reads, tint: theme.palette.textMuted)
            if let sends = words.sends {
                line("arrow.up.right", "Leaves this Mac", sends, tint: theme.palette.info)
            } else {
                line("lock", "Leaves this Mac", "Nothing.", tint: theme.palette.textMuted)
            }
        }
    }

    private func line(_ symbol: String, _ name: String, _ text: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: symbol)
                .font(.rafu(9.5, weight: .semibold))
                .foregroundStyle(tint)
                .rafuFrame(width: 14)
                .accessibilityHidden(true)
            Text("\(Text(name + ":").fontWeight(.semibold)) \(text)")
        }
        .modifier(UsageRowNote())
        .accessibilityElement(children: .combine)
    }
}

/// One agent profile account in Settings: the full card with the profile's
/// icon and name, and its own Connect and Disconnect. Connect is offered only
/// for a subscription (Claude Code) or ChatGPT (Codex) sign-in; other
/// profiles keep the local numbers and say why.
private struct UsageSettingsAccountCard: View {
    let profile: AgentProfile
    let displayName: String
    let model: UsageSettingsModel
    let companion: NotchCompanionModel
    let profiles: AgentProfilesModel
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let accountProfile = UsageAccountProfile(profile)
        let account = accountProfile.accountID
        let state = model.accountConnectionState(for: account)
        let checkState = profiles.state(of: AgentProfilesModel.Row(target: .profile(profile)))
        let status = checkState.status
        let isEligible = UsageAccountConnectRule.isEligible(kind: profile.kind, status: status)
        VStack(alignment: .leading, spacing: 4) {
            UsageProviderCardView(
                card: companion.usageAccountCard(for: account), providerID: account.provider,
                displayName: displayName, authPattern: .localZeroConfig,
                mode: companion.usageDisplayMode, isRefreshing: companion.isUsageRefreshing,
                compact: false,
                ink: .settings(
                    theme: theme, palette: companion.usageRingPalette,
                    increasedContrast: contrast == .increased),
                connect: nil,
                account: UsageCardAccountHead(
                    label: profile.name, icon: profile.icon ?? .fallback))
            HStack(spacing: 8) {
                if state == .connecting || checkState == .checking {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel("Working")
                }
                Text(statusText(state: state, checkState: checkState, isEligible: isEligible))
                    .modifier(UsageRowNote())
                if case .notChecked = checkState, state != .connected {
                    Button("Check Sign-In") {
                        profiles.check(AgentProfilesModel.Row(target: .profile(profile)))
                    }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .accessibilityLabel("Check the sign-in of \(profile.name)")
                }
                Spacer(minLength: 8)
                if isEligible || state == .connected || state == .connecting {
                    UsageOAuthConnectButton(
                        providerName: "\(profile.name) \(displayName)",
                        state: state,
                        connect: {
                            await model.connect(profile: accountProfile, status: status)
                            companion.refreshUsage(force: true)
                        },
                        disconnect: {
                            await model.disconnect(account: account)
                            companion.usageAccountDisconnected(account)
                            companion.refreshUsage(force: true)
                        })
                }
            }
            if isEligible, state != .connected {
                Text(
                    UsageAccountConnectText.disclosure(
                        kind: profile.kind, profileName: profile.name)
                )
                .modifier(UsageRowNote())
            }
        }
    }

    private func statusText(
        state: UsageSettingsModel.ConnectionState, checkState: AgentProfileCheckState,
        isEligible: Bool
    ) -> String {
        switch state {
        case .connected:
            let account = UsageAccountProfile(profile).accountID
            return UsageAccountConnectText.connectedState(
                missing: companion.usageAccountMissingIDs.contains(account),
                noLimit: companion.usageAccountNoLimitIDs.contains(account))
        case .connecting: return "Connecting…"
        case .failed(let issue): return UsageAccountConnectText.failure(issue)
        case .disconnected: break
        }
        switch checkState {
        case .notChecked: return UsageAccountConnectText.notChecked
        case .checking: return "Checking the sign-in of this profile…"
        case .checked:
            return isEligible
                ? UsageAccountConnectText.notConnected : UsageAccountConnectText.notEligible
        }
    }
}

/// The words of a profile account's Connect in Settings. Kept apart from the
/// view so tests can pin them.
nonisolated enum UsageAccountConnectText {
    static let notEligible = "Exact percent is for a subscription sign-in."
    static let limitReached = "Rafu connects at most 6 accounts."
    static let connected = "Connected for exact usage requests."
    /// The usage service answered with no 5-hour or weekly limit (an
    /// organisation account with a monthly spend credit). When the answer
    /// has the credit, the card shows it as "Usage credits $0.00 / $150.00".
    static let noLimitWindows =
        "Connected. This account has no 5-hour or weekly limit, so Rafu shows the local numbers."
    static let notConnected = "Not connected. Local usage remains enabled."

    /// The line of a connected profile account after the last refresh. A
    /// sign-in that a refresh did not find wins: it says "Connect again".
    static func connectedState(missing: Bool, noLimit: Bool) -> String {
        if missing { return notFound }
        return noLimit ? noLimitWindows : connected
    }
    static let notChecked =
        "Exact percent needs a subscription sign-in. Check this profile's sign-in first."
    static let notFound =
        "Connect again: the sign-in of this profile was not found. Sign in to this profile, then connect again."

    /// What Connect reads, for the profile `profileName`.
    static func disclosure(kind: AgentProfileKind, profileName: String) -> String {
        switch kind {
        case .claude:
            "Connect reads the Claude Code sign-in of \(profileName): the file .credentials.json in its folder, else its own item in the macOS Keychain. Rafu reads the item with the macOS program /usr/bin/security, as Claude Code does, so macOS does not ask you. While connected, Rafu reads it again when the token expires (at most once in 15 minutes). Disconnect stops this. Rafu sends the token only to api.anthropic.com and keeps it only in memory."
        case .codex:
            "Connect reads the Codex sign-in of \(profileName): the file auth.json in its folder. Rafu sends the token only to chatgpt.com and keeps it only in memory."
        }
    }

    static func failure(_ issue: UsageOAuthConnectionIssue) -> String {
        switch issue {
        case .accountLimitReached: limitReached
        case .credentialsUnavailable: notFound
        case .credentialsInvalid: "Connection failed: credentials could not be validated."
        case .credentialsExpired:
            "Connection failed: credentials are expired. Open the profile in its agent to sign in again, then connect again."
        case .credentialAccessDenied: UsageConnectionIssueText.credentialAccessDenied
        case .keychainError(let status): UsageConnectionIssueText.keychainError(status)
        case .keychainTimedOut: UsageConnectionIssueText.keychainTimedOut
        case .unsupportedProvider: "Connection failed: this provider is not supported."
        case .cancelled: "Connection cancelled."
        }
    }
}

/// The words of the states of a provider. Kept apart from the views so that a
/// closed row and the open controls say the same.
nonisolated enum UsageProviderText {
    /// A rostered provider with no obtainable usage signal. It has no button:
    /// an error the user cannot act on is worse than a stated limitation.
    static func unavailable(_ name: String) -> String {
        "Rafu can't show \(name) usage: it exposes no local session or CLI credential Rafu is able to read, so there is nothing to turn on or connect."
    }

    static func key(_ state: UsageAPIKeyOperationState, isStored: Bool) -> String {
        switch state {
        case .loading:
            "Checking Rafu's Keychain…"
        case .idle:
            isStored
                ? "API key stored in Rafu's Keychain."
                : "No API key stored."
        case .saving:
            "Saving to Rafu's Keychain…"
        case .saved:
            "API key saved in Rafu's Keychain."
        case .testing:
            "Testing one usage request…"
        case .removing:
            "Removing API key…"
        case .succeeded:
            "Test succeeded. Usage data is available."
        case .failed(.keyRequired):
            "Enter an API key before testing."
        case .failed(.invalidKey):
            "The API key contains an unsupported control character or is too large."
        case .failed(.keychainUnavailable):
            "Rafu couldn't access its Keychain item."
        case .failed(.testFailed):
            "Test failed. Check the key and provider availability."
        case .failed(.cancelled):
            "Test cancelled."
        }
    }

    /// `browser`: the browser that the user chose, for "Importing from Chrome…".
    static func session(_ state: UsageCookieOperationState, isStored: Bool, browser: Browser?)
        -> String
    {
        switch state {
        case .loading:
            "Checking Rafu's Keychain…"
        case .idle:
            isStored
                ? "Imported browser session stored in Rafu's Keychain."
                : "No browser session imported."
        case .importing:
            browser.map { "Importing from \($0.displayName)…" } ?? "Importing…"
        case .imported(let browser):
            "Imported from \(browser.displayName) and stored in Rafu's Keychain."
        case .removing:
            "Removing imported browser session…"
        case .failed(.needsFullDiskAccess):
            "Safari access was denied."
        case .failed(.noMatchingCookies):
            "No matching signed-in session was found in this browser."
        case .failed(.browserUnavailable):
            "The browser store couldn't be read. Close the browser if needed, then try again."
        case .failed(.keychainUnavailable):
            "The session was found, but Rafu couldn't store it in Keychain."
        case .failed(.invalidRequest):
            "This provider doesn't have a valid browser-import request."
        case .failed(.cancelled):
            "Browser import cancelled."
        }
    }

    static func connection(
        _ state: UsageSettingsModel.ConnectionState, affordance: UsageConnectAffordance,
        name: String
    ) -> String {
        switch state {
        case .disconnected:
            switch affordance {
            case .externalCredential, .none:
                "Not connected. Local usage remains enabled."
            case .localSession:
                "Not connected. Rafu sends no \(name) usage request until you connect."
            }
        case .connecting:
            switch affordance {
            case .externalCredential, .none:
                "Connecting…"
            case .localSession:
                "Checking for a signed-in \(name) session on this Mac…"
            }
        case .connected:
            switch affordance {
            case .externalCredential, .none:
                "Connected for exact usage requests."
            case .localSession:
                "Connected. Rafu uses \(name)'s own signed-in session on this Mac."
            }
        case .failed(.credentialsUnavailable):
            switch affordance {
            case .externalCredential, .none:
                "Connection failed: credentials were not found."
            case .localSession:
                "Connection failed: no signed-in \(name) session was found on this Mac. Sign in to \(name), then connect again."
            }
        case .failed(.credentialsInvalid):
            "Connection failed: credentials could not be validated."
        case .failed(.credentialsExpired):
            "Connection failed: credentials are expired."
        case .failed(.credentialAccessDenied):
            UsageConnectionIssueText.credentialAccessDenied
        case .failed(.keychainError(let status)):
            UsageConnectionIssueText.keychainError(status)
        case .failed(.keychainTimedOut):
            UsageConnectionIssueText.keychainTimedOut
        case .failed(.unsupportedProvider):
            "Connection failed: this provider is not supported."
        case .failed(.cancelled):
            "Connection cancelled."
        case .failed(.accountLimitReached):
            UsageAccountConnectText.limitReached
        }
    }
}

private struct UsageAPIKeyControls: View {
    let row: UsageSettingsModel.Row
    let model: UsageSettingsModel

    @State private var draft = ""
    @State private var operationTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            MeetingFlowLayout(spacing: 6, lineSpacing: 5) {
                UsageSecretField(
                    title: "\(row.displayName) API key", prompt: fieldPrompt, text: $draft
                ) {
                    guard canSave else { return }
                    save()
                }
                Button("Save", action: save)
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .disabled(!canSave)
                    .accessibilityLabel("Save \(row.displayName) API key")
                Button("Test") {
                    operationTask?.cancel()
                    operationTask = Task {
                        await model.testAPIKey(draft, for: row.id)
                        if model.hasStoredAPIKey(for: row.id) {
                            draft = ""
                        }
                    }
                }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .help("Sends one usage request with the key")
                .disabled(!canTest)
                .accessibilityLabel("Test \(row.displayName) API key")
                if model.hasStoredAPIKey(for: row.id) {
                    Button("Remove", role: .destructive) {
                        operationTask?.cancel()
                        operationTask = Task { await model.removeAPIKey(for: row.id) }
                    }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .disabled(isBusy)
                    .accessibilityLabel("Remove \(row.displayName) API key")
                }
            }
            UsageInputStatus(
                text: statusText, isProblem: isProblem, name: "API key status")
        }
        .onChange(of: draft) {
            if !draft.isEmpty {
                model.clearAPIKeyFeedback(for: row.id)
            }
        }
        .onDisappear {
            operationTask?.cancel()
        }
    }

    private func save() {
        operationTask?.cancel()
        operationTask = Task {
            if await model.saveAPIKey(draft, for: row.id) {
                draft = ""
            }
        }
    }

    private var fieldPrompt: String {
        model.hasStoredAPIKey(for: row.id) ? "API key stored in Keychain" : "API key"
    }

    private var canSave: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isBusy
    }

    private var canTest: Bool {
        (canSave || model.hasStoredAPIKey(for: row.id)) && !isBusy
    }

    private var isBusy: Bool {
        switch model.apiKeyState(for: row.id) {
        case .loading, .saving, .testing, .removing:
            true
        case .idle, .saved, .succeeded, .failed:
            false
        }
    }

    private var isProblem: Bool {
        if case .failed = model.apiKeyState(for: row.id) { true } else { false }
    }

    private var statusText: String {
        UsageProviderText.key(
            model.apiKeyState(for: row.id), isStored: model.hasStoredAPIKey(for: row.id))
    }
}

/// A field for a key in the colours of the page, with a visible focus.
private struct UsageSecretField: View {
    @Environment(\.rafuTheme) private var theme
    @FocusState private var isFocused: Bool
    let title: String
    let prompt: String
    @Binding var text: String
    let submit: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        SecureField(
            title, text: $text, prompt: Text(prompt).foregroundStyle(theme.palette.textMuted)
        )
        .labelsHidden()
        .textFieldStyle(.plain)
        .privacySensitive()
        .font(.rafu(12.5))
        .foregroundStyle(theme.palette.textPrimary)
        .focused($isFocused)
        .onSubmit(submit)
        .padding(EdgeInsets(top: 3, leading: 6, bottom: 3, trailing: 6))
        .background(theme.palette.editorBackground, in: shape)
        .overlay {
            shape.strokeBorder(
                isFocused ? theme.palette.focusRing : theme.palette.borderSubtle,
                lineWidth: isFocused ? 1.5 : 1)
        }
        .rafuFrame(width: 260)
        .accessibilityLabel(title)
    }
}

/// The result of the last step with a key or a session.
private struct UsageInputStatus: View {
    let text: String
    let isProblem: Bool
    let name: String

    var body: some View {
        Group {
            if isProblem {
                SettingsWarningLine(text: text)
            } else {
                Text(text).modifier(UsageRowNote())
            }
        }
        .accessibilityLabel("\(name): \(text)")
    }
}

private struct UsageCookieImportControls: View {
    let row: UsageSettingsModel.Row
    let model: UsageSettingsModel

    @State private var selectedBrowser = Browser.chrome
    @State private var operationTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            MeetingFlowLayout(spacing: 6, lineSpacing: 5) {
                CustomizeMenu(
                    title: "Browser",
                    items: Browser.allCases.map {
                        AppearanceChoiceItem(raw: $0.rawValue, title: $0.displayName)
                    },
                    selection: selectedBrowser.rawValue
                ) { selectedBrowser = Browser(rawValue: $0) ?? selectedBrowser }
                Button("Import from Browser") {
                    operationTask?.cancel()
                    operationTask = Task {
                        await model.importCookies(for: row.id, from: selectedBrowser)
                    }
                }
                .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                .disabled(isBusy)
                .accessibilityLabel("Import \(row.displayName) session from browser")
                if model.hasImportedCookie(for: row.id) {
                    Button("Remove", role: .destructive) {
                        operationTask?.cancel()
                        operationTask = Task { await model.removeCookies(for: row.id) }
                    }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .disabled(isBusy)
                    .accessibilityLabel("Remove imported \(row.displayName) browser session")
                }
            }
            UsageInputStatus(
                text: statusText, isProblem: isProblem, name: "Browser import status")
            if model.cookieState(for: row.id) == .failed(.needsFullDiskAccess) {
                Label(
                    "Safari cookie access requires Full Disk Access. In System Settings, open Privacy & Security > Full Disk Access, enable Rafu, then try the import again.",
                    systemImage: "lock.shield"
                )
                .modifier(UsageRowNote())
                .accessibilityElement(children: .combine)
            }
        }
        .onChange(of: selectedBrowser) {
            model.clearCookieFeedback(for: row.id)
        }
        .onDisappear {
            operationTask?.cancel()
        }
    }

    private var isBusy: Bool {
        switch model.cookieState(for: row.id) {
        case .loading, .importing, .removing:
            true
        case .idle, .imported, .failed:
            false
        }
    }

    private var isProblem: Bool {
        if case .failed = model.cookieState(for: row.id) { true } else { false }
    }

    private var statusText: String {
        UsageProviderText.session(
            model.cookieState(for: row.id), isStored: model.hasImportedCookie(for: row.id),
            browser: selectedBrowser)
    }
}

/// Connect or Disconnect, in the provider's row.
private struct UsageOAuthConnectButton: View {
    let providerName: String
    let state: UsageSettingsModel.ConnectionState
    let connect: @MainActor () async -> Void
    let disconnect: @MainActor () async -> Void

    var body: some View {
        Button(actionTitle) {
            Task {
                if state == .connected {
                    await disconnect()
                } else {
                    await connect()
                }
            }
        }
        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
        .fixedSize()
        .disabled(state == .connecting)
        .accessibilityLabel("\(actionTitle) \(providerName) usage")
    }

    private var actionTitle: String {
        state == .connected ? "Disconnect" : "Connect"
    }
}

/// Settings text for the Keychain failures. Kept apart from the view so
/// tests can pin the words: a denial tells the person to choose Allow, a time
/// limit tells them to unlock the keychain, any other failure shows its number.
nonisolated enum UsageConnectionIssueText {
    static let credentialAccessDenied =
        "Connection failed: you denied Keychain access. Connect again and choose Allow."

    static let keychainTimedOut =
        "Connection failed: the Keychain did not answer in time. Unlock your login keychain, then connect again."

    static func keychainError(_ status: Int32) -> String {
        "Connection failed: the Keychain tool returned error \(status). Connect again."
    }
}
