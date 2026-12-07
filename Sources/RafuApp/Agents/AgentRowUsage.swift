import Foundation
import RafuCore
import RafuWidgetShared
import SwiftUI

/// The usage rings of an Agents pane row (an agent, its Default account, or
/// one profile): two concentric rings, the 5-hour window outside and the
/// weekly window inside, from the usage pipeline's last read. Pure rules.
///
/// A row shows no ring when its account has no data, and none when the
/// account has no 5-hour or weekly percent (an organisation or Console
/// sign-in, or a Claude Code profile that has token totals only). It never
/// shows a made-up 0%. The same two rules as the terminal title bar mark.
nonisolated enum AgentRowUsage {
    /// The snapshot of one account: a profile (`profileID`), or the default
    /// account of the agent (`nil`). Default comes from the provider
    /// snapshots, a profile from the account snapshots.
    static func snapshot(
        kind: AgentProfileKind, profileID: UUID?, providerSnapshots: [UsageSnapshot],
        accountSnapshots: [UsageSnapshot]
    ) -> UsageSnapshot? {
        let provider = kind.usageProvider
        if let profileID {
            let account = UsageAccountID(provider: provider, profileID: profileID)
            return accountSnapshots.first { $0.account == account }
        }
        return providerSnapshots.first { $0.providerID == provider && $0.accountID == nil }
    }

    /// The account a row shows rings for.
    enum Account: Equatable, Sendable {
        /// Claude Code or Codex: a profile (`profileID`), or the default account.
        case agent(AgentProfileKind, profileID: UUID?)
        /// The opt-in Antigravity usage card.
        case antigravity
        /// The opt-in Grok Build usage card.
        case grokBuild
    }

    /// The account of an agent row (the default account of Claude Code or
    /// Codex, or Antigravity), or `nil` for an agent with no usage rings.
    static func account(for cli: ConductorCLIID) -> Account? {
        switch cli {
        case .claudeCode: .agent(.claude, profileID: nil)
        case .codex: .agent(.codex, profileID: nil)
        case .antigravity: .antigravity
        case .grokBuild: .grokBuild
        case .openCode, .cline, .kimi, .geminiCLI: nil
        }
    }

    /// The rings show on an agent row, or on the Default child instead: a
    /// Claude Code or Codex row shows them only while it is collapsed (open,
    /// its Default child shows the same account). Antigravity has no
    /// children for an account, so its row always shows them; the same holds
    /// for Grok Build.
    static func agentRowShowsRings(account: Account?, isExpanded: Bool) -> Bool {
        guard let account else { return false }
        switch account {
        case .agent: return !isExpanded
        case .antigravity, .grokBuild: return true
        }
    }

    /// The snapshot of an account from the last usage read, or `nil`. A
    /// provider that the user has not turned on has no snapshot.
    static func snapshot(
        account: Account, providerSnapshots: [UsageSnapshot], accountSnapshots: [UsageSnapshot]
    ) -> UsageSnapshot? {
        switch account {
        case .agent(let kind, let profileID):
            snapshot(
                kind: kind, profileID: profileID, providerSnapshots: providerSnapshots,
                accountSnapshots: accountSnapshots)
        case .antigravity:
            providerSnapshots.first { $0.providerID == .antigravity && $0.accountID == nil }
        case .grokBuild:
            providerSnapshots.first { $0.providerID == .grokBuild && $0.accountID == nil }
        }
    }

    /// The Antigravity usage card's rings. The `agy -p /usage` report has one
    /// 5-hour and one weekly window for each model group, labelled
    /// "<group> 5h" and "<group> 7d", already as the USED part (the parser
    /// turns the report's "remaining" into used). The row shows the MOST USED
    /// group: the one with the highest used percent in either window. A tie
    /// goes to the higher 5-hour percent, then to the group listed first. The
    /// value names the group (`accountName`), so the tooltip and the spoken
    /// value say which group the rings are of. The desktop-app read has no
    /// 5-hour or weekly windows (one window for each model group), so it
    /// shows no ring.
    static func antigravityValue(snapshot: UsageSnapshot?) -> TerminalTitleUsageRingsValue? {
        guard let snapshot else { return nil }
        // Groups in the order of first sight.
        var groups: [AntigravityGroup] = []
        func index(of name: String) -> Int {
            if let found = groups.firstIndex(where: { $0.name == name }) { return found }
            groups.append(AntigravityGroup(name: name))
            return groups.count - 1
        }
        for window in snapshot.windows {
            guard let percent = UsageWindowPresentation.usedPercent(window) else { continue }
            if window.label.hasSuffix(" 5h"), window.windowMinutes == 300 {
                groups[index(of: String(window.label.dropLast(3)))].fiveHour = percent
            } else if window.label.hasSuffix(" 7d"), window.windowMinutes == 10_080 {
                groups[index(of: String(window.label.dropLast(3)))].weekly = percent
            }
        }
        var best: AntigravityGroup?
        for group in groups {
            guard let current = best else {
                best = group
                continue
            }
            if group.peak > current.peak
                || (group.peak == current.peak
                    && (group.fiveHour ?? -1) > (current.fiveHour ?? -1))
            {
                best = group
            }
        }
        guard let best else { return nil }
        let value = TerminalTitleUsageRingsValue(
            accountName: best.name, fiveHourUsedPercent: best.fiveHour,
            weeklyUsedPercent: best.weekly)
        return value.hasAccountRings ? value : nil
    }

    private struct AntigravityGroup {
        let name: String
        var fiveHour: Double?
        var weekly: Double?

        /// The highest used percent of the two windows; `-1` when none.
        var peak: Double { max(fiveHour ?? -1, weekly ?? -1) }
    }

    /// The ring numbers for an account.
    static func value(
        account: Account, providerSnapshots: [UsageSnapshot], accountSnapshots: [UsageSnapshot]
    ) -> TerminalTitleUsageRingsValue? {
        let found = snapshot(
            account: account, providerSnapshots: providerSnapshots,
            accountSnapshots: accountSnapshots)
        switch account {
        case .agent: return value(snapshot: found)
        case .antigravity: return antigravityValue(snapshot: found)
        // One weekly window (label "weekly", 7 days): the inside ring. The
        // 5-hour ring is absent, as for any window that the report lacks. A
        // monthly or daily period has no ring.
        case .grokBuild: return value(snapshot: found)
        }
    }

    /// The ring numbers, or `nil` when the snapshot has no 5-hour or weekly
    /// percent. The terminal share is never set: it needs a terminal.
    static func value(snapshot: UsageSnapshot?) -> TerminalTitleUsageRingsValue? {
        let value = TerminalTitleUsageValue.make(accountName: nil, snapshot: snapshot, share: nil)
        return value.hasAccountRings ? value : nil
    }

    /// "5-hour limit 42 percent used. Weekly limit 18 percent used." The
    /// row's accessibility value and the ring's tooltip. The row's own label
    /// names the account, so the text has no name. A value with a name (the
    /// Antigravity model group) starts with it: "Gemini: 5-hour limit …". At
    /// 80 percent or more it ends with "Warning." (the words carry it, not
    /// colour).
    static func spokenValue(_ value: TerminalTitleUsageRingsValue) -> String {
        var unnamed = value
        unnamed.accountName = nil
        let text = TerminalTitleRingsLayout.accessibilityValue(for: unnamed)
        guard let name = value.accountName, !name.isEmpty else { return text }
        return "\(name): \(text)"
    }
}

/// A leaf that reads the usage pipeline for one account and hands the ring
/// numbers to a row. Only this view's body reads the usage arrays, so a new
/// read redraws the row and not the whole pane.
struct AgentRowUsageReader<Content: View>: View {
    /// `nil`: no ring for this row.
    let account: AgentRowUsage.Account?
    @ViewBuilder let content: (TerminalTitleUsageRingsValue?) -> Content

    var body: some View {
        content(value)
    }

    private var value: TerminalTitleUsageRingsValue? {
        guard let account else { return nil }
        let companion = NotchCompanionModel.shared
        return AgentRowUsage.value(
            account: account, providerSnapshots: companion.usageSnapshots,
            accountSnapshots: companion.usageAccountSnapshots)
    }
}

/// The small account rings of one row, 16 pt. Hidden from accessibility:
/// the row says the percent in words as its value.
struct AgentRowUsageMark: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    let value: TerminalTitleUsageRingsValue

    var body: some View {
        TerminalTitleUsageRings(
            value: value, layout: .rings,
            ink: .settings(
                theme: theme, palette: NotchCompanionModel.shared.usageRingPalette,
                increasedContrast: contrast == .increased)
        )
        .help(AgentRowUsage.spokenValue(value))
        .accessibilityHidden(true)
    }
}
