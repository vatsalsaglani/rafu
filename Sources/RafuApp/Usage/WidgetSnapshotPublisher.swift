import Foundation
import RafuCore
import RafuWidgetShared
import SwiftUI
import WidgetKit

/// Turns the companion's usage snapshots into the credential-free
/// `WidgetUsageSnapshot`, writes it off the main actor, and asks WidgetKit
/// to reload only when a shown value changed — or, with unchanged values,
/// once the widget's copy nears its 20-minute stale point
/// (`shouldReload`), so a running Rafu never shows as stale.
///
/// Each publish also appends the fresh windows to the daily usage log
/// (`UsageSampleLogStore`, in `Application Support/<App Name>/Usage/`) and
/// writes each provider's day split of its weekly window into the snapshot
/// (v3). The log is read and written only on its actor, never on the main
/// actor; the extension never reads it.
///
/// Once a day, when the Codex provider is on, the log also gets a backfill of
/// the current week from the local Codex rollouts (`CodexRolloutBackfill`),
/// read off the main actor. Backfilled records never replace live ones.
///
/// Writes only from a staged Rafu or Rafu Lightning bundle, so `swift test`
/// and raw `swift run` never touch the user's Application Support folder.
@MainActor
final class WidgetSnapshotPublisher {
    nonisolated static let ringsKind = "dev.vatsalsaglani.rafu.widgets.rings"
    nonisolated static let hundredKind = "dev.vatsalsaglani.rafu.widgets.hundred"
    nonisolated static let sevenKind = "dev.vatsalsaglani.rafu.widgets.seven"
    nonisolated static let boardKind = "dev.vatsalsaglani.rafu.widgets.board"
    /// Every kind `RafuWidgetsBundle` registers; each publish reloads them all.
    nonisolated static let widgetKinds = [ringsKind, hundredKind, sevenKind, boardKind]
    /// `defaults write dev.vatsalsaglani.rafu.lightning RafuWidgetSampleSnapshot -bool YES`
    /// writes demo data when no provider has a percentage.
    static let sampleDefaultsKey = "RafuWidgetSampleSnapshot"
    /// With unchanged values, reload once the widget's copy is this old. The
    /// app refreshes at most every few minutes, so the reload lands before
    /// `WidgetRingsPresentation.staleAge` (20 minutes).
    nonisolated static let keepAliveInterval: TimeInterval = 15 * 60

    private var lastFingerprint: String?
    private var lastReloadAt: Date?
    private var writeTask: Task<Void, Never>?
    /// The running Codex backfill, if any; at most one at a time.
    private var backfillTask: Task<Void, Never>?
    /// `UserDefaults` key: seconds since 1970 of the last finished backfill.
    nonisolated static let backfillDefaultsKey = "RafuUsageCodexBackfillLastRun"
    /// The daily usage log; `nil` outside a staged bundle.
    private let sampleLog: UsageSampleLogStore?
    /// Theme inks by theme identifier, so a user theme file is read once.
    private var cachedInks: (identifier: String, inks: WidgetUsageSnapshot.ThemeInks)?

    init() {
        if let appName = Self.hostAppName,
            let support = FileManager.default.urls(
                for: .applicationSupportDirectory, in: .userDomainMask
            ).first
        {
            sampleLog = UsageSampleLogStore(
                fileURL: UsageSampleLogStore.fileURL(applicationSupport: support, appName: appName))
        } else {
            sampleLog = nil
        }
    }

    nonisolated static var hostAppName: String? {
        switch Bundle.main.bundleIdentifier {
        case "dev.vatsalsaglani.rafu.lightning": "Rafu Lightning"
        case "dev.vatsalsaglani.rafu": "Rafu"
        default: nil
        }
    }

    /// Returns the snapshot it writes (before the day split of the log is
    /// added), for the Live Activity's usage feed, or `nil` outside a staged
    /// bundle.
    @discardableResult
    func publish(
        snapshots: [UsageSnapshot], observedAt: [UsageProviderID: Date],
        stale: Set<UsageProviderID>, mode: UsageDisplayMode, palette: UsageRingPalette,
        accounts: [UsageAccountCardModel] = [], now: Date
    ) -> WidgetUsageSnapshot? {
        guard let appName = Self.hostAppName else { return nil }
        startBackfillIfDue(snapshots: snapshots, now: now)
        var accountRows: [AccountRow] = []
        if !accounts.isEmpty {
            let theme = RafuThemeCatalog.resolvedForCurrentAppearance()
            accountRows = accounts.map { Self.accountRow($0, theme: theme) }
        }
        var widget = Self.makeSnapshot(
            snapshots: snapshots, observedAt: observedAt, stale: stale, mode: mode,
            palette: palette, now: now, inks: currentInks(), accounts: accountRows)
        if widget.providers.isEmpty, UserDefaults.standard.bool(forKey: Self.sampleDefaultsKey) {
            let inks = widget.inks
            widget = .sample(now: now)
            widget.inks = inks
        }
        let fingerprint = Self.fingerprint(widget)
        let reload = Self.shouldReload(
            fingerprint: fingerprint, lastFingerprint: lastFingerprint,
            lastReloadAt: lastReloadAt, now: now)
        lastFingerprint = fingerprint
        if reload { lastReloadAt = now }
        let samples = Self.sampleRecords(
            snapshots: snapshots, observedAt: observedAt, stale: stale, now: now)
        let sampleLog = sampleLog
        let previous = writeTask
        let written = widget
        // Chained, not cancelled: each publish appends to the log, and the
        // newest snapshot is always the last one written.
        writeTask = Task.detached(priority: .utility) {
            await previous?.value
            var widget = written
            if let sampleLog {
                let log = await sampleLog.record(samples, now: now)
                if !widget.isSample { widget = Self.attachDaily(widget, log: log) }
            }
            // Always rewrite so the next timeline WidgetKit asks for reads
            // the newest `writtenAt`.
            try? WidgetSnapshotStore.write(widget, appName: appName)
            if reload {
                for kind in Self.widgetKinds {
                    WidgetCenter.shared.reloadTimelines(ofKind: kind)
                }
            }
        }
        return written
    }

    /// Starts the daily Codex rollout backfill when it is due. It needs the
    /// log (a staged bundle) and the Codex provider on (it has a snapshot),
    /// so a user who turned Codex off never has its rollouts read.
    private func startBackfillIfDue(snapshots: [UsageSnapshot], now: Date) {
        guard let sampleLog, backfillTask == nil,
            snapshots.contains(where: { $0.providerID == .codex })
        else { return }
        let lastRun = UserDefaults.standard.object(forKey: Self.backfillDefaultsKey)
            .flatMap { $0 as? Double }.map { Date(timeIntervalSince1970: $0) }
        guard CodexRolloutBackfill.isDue(lastRun: lastRun, now: now) else { return }
        let sessions = FileManager.default.homeDirectoryForCurrentUser.appending(
            path: ".codex/sessions", directoryHint: .isDirectory)
        backfillTask = Task.detached(priority: .utility) { [weak self] in
            let outcome = try? await CodexRolloutBackfill.run(
                store: sampleLog, sessionsDirectory: sessions, now: now)
            await self?.backfillFinished(changed: outcome, at: now)
        }
    }

    /// `changed` is `nil` when the run was cancelled: it is tried again
    /// later. A changed log forces the next publish to reload the widgets,
    /// because the fingerprint does not include the day split.
    private func backfillFinished(changed: Bool?, at date: Date) {
        backfillTask = nil
        guard let changed else { return }
        UserDefaults.standard.set(date.timeIntervalSince1970, forKey: Self.backfillDefaultsKey)
        if changed { lastFingerprint = nil }
    }

    /// One log record for each window with a used percent of each fresh
    /// provider. A stale provider repeats an old read, so it adds nothing.
    nonisolated static func sampleRecords(
        snapshots: [UsageSnapshot], observedAt: [UsageProviderID: Date],
        stale: Set<UsageProviderID>, now: Date
    ) -> [UsageSampleRecord] {
        snapshots.filter { !stale.contains($0.providerID) }.flatMap { snapshot in
            snapshot.windows.compactMap { window -> UsageSampleRecord? in
                guard let used = UsageWindowPresentation.usedPercent(window) else { return nil }
                return UsageSampleRecord(
                    providerID: snapshot.providerID.rawValue, window: window.label,
                    usedPercent: used, resetsAt: window.resetsAt,
                    observedAt: observedAt[snapshot.providerID] ?? now)
            }
        }
    }

    /// Writes the day split into each provider's primary weekly window
    /// (the first window with a 7-day length). Other windows are unchanged.
    /// The same window gets the used percent since local midnight (of
    /// `calendar`, at the provider's observation) for the "N% today" text.
    nonisolated static func attachDaily(
        _ snapshot: WidgetUsageSnapshot, log: UsageSampleLog, calendar: Calendar = .current
    ) -> WidgetUsageSnapshot {
        var snapshot = snapshot
        for index in snapshot.providers.indices {
            let provider = snapshot.providers[index]
            guard
                let windowIndex = provider.windows.firstIndex(where: {
                    $0.windowMinutes == UsageDailyBreakdown.weeklyWindowMinutes
                })
            else { continue }
            let window = provider.windows[windowIndex]
            guard
                let breakdown = UsageDailyBreakdown.make(
                    records: log.records(providerID: provider.id, window: window.label),
                    providerID: provider.id, window: window.label,
                    currentPercent: window.usedPercent, observedAt: provider.observedAt,
                    resetsAt: window.resetsAt, windowMinutes: window.windowMinutes,
                    todayStart: calendar.startOfDay(for: provider.observedAt))
            else { continue }
            snapshot.providers[index].windows[windowIndex].windowStart = breakdown.windowStart
            snapshot.providers[index].windows[windowIndex].daily = breakdown.daily
            snapshot.providers[index].windows[windowIndex].dailyEstimated = breakdown.estimated
            snapshot.providers[index].windows[windowIndex].todayStart = breakdown.todayStart
            snapshot.providers[index].windows[windowIndex].todayUsed = breakdown.todayUsed
        }
        return snapshot
    }

    /// The light and dark ring inks of the current Rafu theme. A fixed
    /// theme gives the same set twice; System gives its pair.
    private func currentInks() -> WidgetUsageSnapshot.ThemeInks {
        let identifier =
            UserDefaults.standard.string(forKey: "themeChoice") ?? RafuThemeChoice.system.rawValue
        if let cachedInks, cachedInks.identifier == identifier { return cachedInks.inks }
        let inks = WidgetUsageSnapshot.ThemeInks(
            light: RafuThemeCatalog.resolved(identifier: identifier, systemScheme: .light)
                .widgetInkSet,
            dark: RafuThemeCatalog.resolved(identifier: identifier, systemScheme: .dark)
                .widgetInkSet)
        cachedInks = (identifier, inks)
        return inks
    }

    /// One agent profile account for the widget: its numbers and the words
    /// and icon of its row. With the names switch off the label is
    /// "Claude 1" and the three icon fields are `nil`. Never an email and
    /// never a folder path.
    nonisolated struct AccountRow: Equatable, Sendable {
        let snapshot: UsageSnapshot
        let observedAt: Date?
        let label: String
        var symbol: String? = nil
        var emoji: String? = nil
        /// `#RRGGBB`: the widget has no theme tokens for a preset tint.
        var tintHex: String? = nil
    }

    /// The account row of one card. A preset tint is written as the hex of
    /// the current theme.
    static func accountRow(_ card: UsageAccountCardModel, theme: RafuTheme) -> AccountRow {
        var row = AccountRow(
            snapshot: card.card.snapshot, observedAt: card.card.observedAt, label: card.label)
        guard let icon = card.icon else { return row }
        switch icon.kind {
        case .symbol:
            row.symbol = icon.value
            row.tintHex = icon.sessionColor.map { tintHex($0, theme: theme) }
        case .emoji:
            row.emoji = icon.value
        }
        return row
    }

    /// `#RRGGBB` (or the theme's own `#RRGGBBAA`) for a tint.
    static func tintHex(_ color: TerminalSessionColor, theme: RafuTheme) -> String {
        switch color {
        case .accent: theme.ui.accent
        case .info: theme.ui.info ?? RafuTheme.defaultInfoHex
        case .success: theme.ui.success ?? RafuTheme.defaultSuccessHex
        case .warning: theme.ui.warning ?? RafuTheme.defaultWarningHex
        case .error: theme.ui.error ?? RafuTheme.defaultErrorHex
        case .muted: theme.ui.textMuted ?? theme.ui.textSecondary
        case .custom(let hex): hex
        }
    }

    /// The widget id of a profile row: the provider, a dot, and the first 8
    /// characters of the profile id (`"codex.1a2b3c4d"`). The default row
    /// keeps the provider id, so a widget the user placed keeps working.
    nonisolated static func accountRowID(_ account: UsageAccountID) -> String {
        guard let profileID = account.profileID else { return account.provider.rawValue }
        return account.provider.rawValue + "."
            + String(profileID.uuidString.lowercased().prefix(8))
    }

    /// Rows in order: each provider's default row, then that provider's
    /// profile rows. Profile rows of a provider with no default row come
    /// last. With no profile row the snapshot is byte for byte what it was
    /// before accounts existed.
    nonisolated static func makeSnapshot(
        snapshots: [UsageSnapshot], observedAt: [UsageProviderID: Date],
        stale: Set<UsageProviderID>, mode: UsageDisplayMode, palette: UsageRingPalette, now: Date,
        inks: WidgetUsageSnapshot.ThemeInks? = nil, accounts: [AccountRow] = []
    ) -> WidgetUsageSnapshot {
        var accountRows: [UsageProviderID: [WidgetUsageSnapshot.Provider]] = [:]
        var accountOrder: [UsageProviderID] = []
        for account in accounts {
            guard
                var row = provider(
                    snapshot: account.snapshot, observedAt: account.observedAt ?? now,
                    isStale: false)
            else { continue }
            row.id = accountRowID(account.snapshot.account)
            row.accountLabel = account.label
            row.accountSymbol = account.symbol
            row.accountEmoji = account.emoji
            row.accountTintHex = account.tintHex
            let providerID = account.snapshot.providerID
            if accountRows[providerID] == nil { accountOrder.append(providerID) }
            accountRows[providerID, default: []].append(row)
        }
        var providers: [WidgetUsageSnapshot.Provider] = []
        for snapshot in snapshots {
            guard
                var row = provider(
                    snapshot: snapshot, observedAt: observedAt[snapshot.providerID] ?? now,
                    isStale: stale.contains(snapshot.providerID))
            else { continue }
            let profileRows = accountRows.removeValue(forKey: snapshot.providerID) ?? []
            if !profileRows.isEmpty { row.accountLabel = UsageAccountLabels.defaultLabel }
            providers.append(row)
            providers += profileRows
        }
        for providerID in accountOrder {
            providers += accountRows[providerID] ?? []
        }
        return WidgetUsageSnapshot(
            writtenAt: now, displayMode: mode.rawValue, palette: palette.rawValue,
            isSample: false, providers: providers, inks: inks)
    }

    private nonisolated static func provider(
        snapshot: UsageSnapshot, observedAt: Date, isStale: Bool
    ) -> WidgetUsageSnapshot.Provider? {
        let windows = snapshot.windows.compactMap { window -> WidgetUsageSnapshot.Window? in
            guard let used = UsageWindowPresentation.usedPercent(window) else { return nil }
            return WidgetUsageSnapshot.Window(
                label: window.label, usedPercent: used, resetsAt: window.resetsAt,
                windowMinutes: window.windowMinutes)
        }
        // A local estimate (token totals, no percent) shows its totals;
        // any other provider without a percent has nothing to draw.
        let tokenSummary =
            windows.isEmpty && snapshot.source == .localEstimate
            ? UsageCardPresentation.tokenLine(snapshot) : nil
        guard !windows.isEmpty || tokenSummary != nil else { return nil }
        return WidgetUsageSnapshot.Provider(
            id: snapshot.providerID.rawValue,
            displayName: UsageProviderRegistry.descriptor(for: snapshot.providerID)?
                .displayName ?? snapshot.providerID.rawValue,
            observedAt: observedAt, isStale: isStale,
            windows: Array(windows.prefix(UsageRingCluster.maxArcs)),
            source: sourceName(snapshot.source), tokenSummary: tokenSummary)
    }

    nonisolated static func sourceName(_ source: UsageDataSource) -> String {
        switch source {
        case .unspecified: "unspecified"
        case .providerAPI: "providerAPI"
        case .localEstimate: "localEstimate"
        case .localReport: "localReport"
        }
    }

    /// What the widget shows: integer percents, labels, settings, staleness,
    /// sources, token summaries, and theme inks.
    nonisolated static func fingerprint(_ snapshot: WidgetUsageSnapshot) -> String {
        let providers = snapshot.providers.map { provider in
            let windows = provider.windows.map { "\($0.label)=\(Int($0.usedPercent.rounded()))" }
            // Account fields join only when there are any, so the text of a
            // snapshot with no profile row stays what it was.
            let fields = [
                provider.accountLabel, provider.accountSymbol, provider.accountEmoji,
                provider.accountTintHex,
            ]
            let account =
                fields.allSatisfy { $0 == nil }
                ? "" : ":" + fields.map { $0 ?? "-" }.joined(separator: ",")
            return
                "\(provider.id):\(provider.isStale):\(provider.source ?? "-"):\(provider.tokenSummary ?? "-"):\(windows.joined(separator: ","))"
                + account
        }
        let inks = snapshot.inks.map { inks in
            [inks.light, inks.dark].map {
                [$0.accent, $0.info, $0.success, $0.warning, $0.critical].joined(separator: ",")
            }.joined(separator: "/")
        }
        return
            ([snapshot.displayMode, snapshot.palette, "\(snapshot.isSample)", inks ?? "-"]
            + providers)
            .joined(separator: "|")
    }

    /// Reload when a shown value changed, or when the widget's copy is
    /// `keepAliveInterval` old (it would otherwise turn stale at 20 minutes
    /// while Rafu still runs). Unchanged values within the interval never
    /// spend WidgetKit's reload budget.
    nonisolated static func shouldReload(
        fingerprint: String, lastFingerprint: String?, lastReloadAt: Date?, now: Date
    ) -> Bool {
        guard fingerprint == lastFingerprint, let lastReloadAt else { return true }
        return now.timeIntervalSince(lastReloadAt) >= keepAliveInterval
    }
}
