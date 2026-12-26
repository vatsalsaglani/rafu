import SwiftUI

/// One agent of the roster: the agent mark, the name, an optional setup
/// glyph, the state glyph and word, and a trailing slot (a button or a
/// ring). Moved from the Terminals pane's former Start Agent popover so the
/// Agents pane and any start list show the same row.
///
/// A row that cannot start says so with a word and a glyph, then dimming;
/// never with colour alone. The vendor mark is a SwiftUI view, so this row
/// must never go inside a `Menu` (vendor marks draw at 1 pt in `NSMenu`;
/// see `docs/references/agent-terminals.md`).
struct AgentRosterRowContent<Trailing: View>: View {
    let row: AgentLauncherRow
    /// Shows `circle.dashed` with the help "Setup: not connected".
    var needsSetup = false
    /// The word drops for a Ready row with a trailing control; the glyph,
    /// the help and the accessibility label keep it. A word that asks for an
    /// action never drops.
    var showsStateWord = true
    /// The account's usage rings (Claude Code and Codex), or `nil`: no ring.
    var usage: TerminalTitleUsageRingsValue?
    @ViewBuilder var trailing: () -> Trailing

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: RafuMetrics.space2) {
            AgentIconView(cli: row.id, size: 16)
                .rafuFrame(width: 18, height: 18)
                .opacity(row.isLaunchable ? 1 : 0.55)
                .accessibilityHidden(true)
            Text(row.displayName)
                .rafuListText()
                .foregroundStyle(
                    row.isLaunchable ? theme.palette.textPrimary : theme.palette.textSecondary
                )
                .rafuLineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
            Spacer(minLength: RafuMetrics.space1)
            if needsSetup {
                Image(systemName: "circle.dashed")
                    .font(.rafu(.caption2).weight(.semibold))
                    .foregroundStyle(theme.palette.warning)
                    .help("Setup: not connected")
                    .accessibilityHidden(true)
            }
            statusIndicator
            if showsStateWord || !row.isLaunchable {
                Text(row.stateLabel)
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            if let usage { AgentRowUsageMark(value: usage) }
            trailing()
        }
        .rafuFrame(minHeight: 24)
        .rafuListRow()
        .contentShape(.rect)
    }

    @ViewBuilder
    private var statusIndicator: some View {
        switch row.state {
        case .probing:
            ProgressView()
                .controlSize(.mini)
                .accessibilityHidden(true)
        case .ready:
            Image(systemName: "checkmark")
                .font(.rafu(.caption2).weight(.bold))
                .foregroundStyle(theme.palette.success)
                .accessibilityHidden(true)
        case .unavailable:
            Image(systemName: row.isNotInstalled ? "minus.circle" : "exclamationmark.triangle")
                .font(.rafu(.caption2).weight(.semibold))
                .foregroundStyle(
                    row.isNotInstalled ? theme.palette.textMuted : theme.palette.warning
                )
                .accessibilityHidden(true)
        }
    }
}

extension AgentRosterRowContent where Trailing == EmptyView {
    init(
        row: AgentLauncherRow, needsSetup: Bool = false, showsStateWord: Bool = true,
        usage: TerminalTitleUsageRingsValue? = nil
    ) {
        self.init(
            row: row, needsSetup: needsSetup, showsStateWord: showsStateWord, usage: usage,
            trailing: { EmptyView() })
    }
}
