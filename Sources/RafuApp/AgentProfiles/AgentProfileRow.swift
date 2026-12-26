import AppKit
import RafuCore
import SwiftUI

/// What a row asks its host to do.
enum AgentProfileRowAction: Hashable {
    case check
    case signIn
    case signOut
    case rename
    case changeIcon
    case showInFinder
    case remove

    /// The More menu of a stored profile.
    static let profileMenu: [AgentProfileRowAction] = [
        .rename, .changeIcon, .showInFinder, .signIn, .signOut, .remove,
    ]
    /// The More menu of the Default row (not editable).
    static let defaultMenu: [AgentProfileRowAction] = [.showInFinder, .signIn, .signOut]

    var menuTitle: String {
        switch self {
        case .check: "Check"
        case .signIn: "Sign In…"
        case .signOut: "Sign Out…"
        case .rename: "Rename…"
        case .changeIcon: "Change Icon…"
        case .showInFinder: "Show Folder in Finder"
        case .remove: "Remove…"
        }
    }
}

/// One profile row: icon, name, folder, status chip (glyph and word), kind
/// word, optional email, a primary action (Sign In… when signed out or
/// expired, else Check) and an optional More menu.
///
/// Standalone: plain values and one action closure, no Settings model and no
/// `Form` layout, so the Navigator sidebar and a Start Agent popover can use
/// it too. The text part is one accessibility element.
///
/// Two styles: `.regular` (two lines with the folder and a bordered chip,
/// for a wide surface) and `.compact` (one line: icon, name, glyph and word,
/// for the Agents pane; the folder is the accessibility value and the help).
struct AgentProfileRow: View {
    enum Style: Equatable {
        case regular
        case compact
    }

    let name: String
    let kind: AgentProfileKind
    let icon: AgentProfileIcon
    /// The full folder path (the CLI's own folder for Default).
    let folderPath: String
    let state: AgentProfileCheckState
    /// Shown only when not `nil`; the host decides by the email switch.
    var email: String?
    var expectedSignIn: AgentProfileSignInKind?
    var home: String = NSHomeDirectory()
    var style: Style = .regular
    var showsPrimaryAction = true
    /// The account's usage rings, in the compact style only. `nil`: no ring.
    var usage: TerminalTitleUsageRingsValue?
    /// Empty: no More menu.
    var moreActions: [AgentProfileRowAction] = []
    let perform: (AgentProfileRowAction) -> Void

    var body: some View {
        switch style {
        case .regular:
            HStack(alignment: .center, spacing: RafuMetrics.space3) {
                AgentProfileRowSummary(
                    name: name, kind: kind, icon: icon, folderPath: folderPath, state: state,
                    email: email, expectedSignIn: expectedSignIn, home: home)
                Spacer(minLength: RafuMetrics.space2)
                if showsPrimaryAction { primaryButton }
                if !moreActions.isEmpty { moreMenu }
            }
            .padding(.vertical, 2)
        case .compact:
            HStack(spacing: RafuMetrics.space2) {
                AgentProfileCompactSummary(
                    name: name, kind: kind, icon: icon, folderPath: folderPath, state: state,
                    email: email, expectedSignIn: expectedSignIn, home: home, usage: usage)
                if showsPrimaryAction {
                    primaryButton
                        .controlSize(.small)
                }
                if !moreActions.isEmpty { moreMenu }
            }
            .rafuListRow()
        }
    }

    /// The primary action for a state: Sign In… when signed out or expired.
    static func primaryAction(for state: AgentProfileCheckState) -> AgentProfileRowAction {
        guard let status = state.status else { return .check }
        return status.state == .signedOut || status.state == .expired ? .signIn : .check
    }

    @ViewBuilder
    private var primaryButton: some View {
        switch Self.primaryAction(for: state) {
        case .signIn:
            Button("Sign In…") { perform(.signIn) }
                .help("Sign in to \(name) in a visible terminal.")
        default:
            Button("Check") { perform(.check) }
                .disabled(state == .checking)
                .help("Ask \(kind.displayName) for the status of \(name).")
        }
    }

    private var moreMenu: some View {
        Menu {
            ForEach(moreActions, id: \.self) { action in
                if action == .remove {
                    Divider()
                    Button(action.menuTitle, role: .destructive) { perform(action) }
                } else {
                    Button(action.menuTitle) { perform(action) }
                }
            }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More actions for \(name)")
        .accessibilityLabel("More actions for \(name)")
    }
}

/// The one-line text part of a compact row: icon, name, then the status
/// glyph and word at the trailing edge. One accessibility element; the
/// folder is its value and, with the status help, its tooltip.
private struct AgentProfileCompactSummary: View {
    @Environment(\.rafuTheme) private var theme
    let name: String
    let kind: AgentProfileKind
    let icon: AgentProfileIcon
    let folderPath: String
    let state: AgentProfileCheckState
    let email: String?
    let expectedSignIn: AgentProfileSignInKind?
    let home: String
    let usage: TerminalTitleUsageRingsValue?

    var body: some View {
        RafuRowOrTwoLines {
            AgentProfileIconView(icon, size: 16)
                .rafuFrame(width: 18, height: 18)
            Text(name)
                .rafuListText()
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)
        } trailing: {
            HStack(spacing: 4) {
                if let symbol = AgentProfileStatusPresentation.symbol(state) {
                    Image(systemName: symbol)
                        .foregroundStyle(colour)
                } else {
                    ProgressView().controlSize(.mini)
                }
                Text(AgentProfileStatusPresentation.word(state))
                    .lineLimit(1)
            }
            .font(.rafu(.caption))
            .foregroundStyle(theme.palette.textSecondary)
            .fixedSize()
            if let usage { AgentRowUsageMark(value: usage) }
        }
        .contentShape(.rect)
        .help(tooltip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            AgentProfileStatusPresentation.accessibilityLabel(
                name: name, kind: kind, state: state, email: email, folder: nil)
        )
        .accessibilityValue(
            [
                AgentProfileSignIn.abbreviated(folderPath, home: home),
                usage.map(AgentRowUsage.spokenValue),
            ].compactMap { $0 }.joined(separator: ". ")
        )
    }

    private var tooltip: String {
        let folder = AgentProfileSignIn.abbreviated(folderPath, home: home)
        let help = AgentProfileStatusPresentation.help(
            state, kind: kind, folder: folderPath, home: home, expectedSignIn: expectedSignIn,
            now: Date())
        return ([folder, email, help].compactMap { $0 }).joined(separator: "\n")
    }

    private var colour: Color {
        switch AgentProfileStatusPresentation.tone(state) {
        case .good: theme.palette.success
        case .neutral: theme.palette.textSecondary
        case .warning: theme.palette.warning
        case .bad: theme.palette.error
        }
    }
}

/// The text part of a row: one accessibility element.
private struct AgentProfileRowSummary: View {
    @Environment(\.rafuTheme) private var theme
    let name: String
    let kind: AgentProfileKind
    let icon: AgentProfileIcon
    let folderPath: String
    let state: AgentProfileCheckState
    let email: String?
    let expectedSignIn: AgentProfileSignInKind?
    let home: String

    var body: some View {
        HStack(alignment: .top, spacing: RafuMetrics.space2) {
            AgentProfileIconView(icon, size: 22)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: RafuMetrics.space2) {
                    Text(name).fontWeight(.semibold)
                    AgentProfileStatusChip(state: state)
                    if let kindWord = state.status?.kindWord {
                        Text(kindWord)
                            .font(.rafu(.caption))
                            .foregroundStyle(.secondary)
                    }
                }
                Text(displayFolder)
                    .font(.rafu(.caption).monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(folderPath)
                if let email {
                    Text(email)
                        .font(.rafu(.caption))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if let help {
                    Text(help)
                        .font(.rafu(.caption))
                        .foregroundStyle(theme.palette.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            AgentProfileStatusPresentation.accessibilityLabel(
                name: name, kind: kind, state: state, email: email, folder: displayFolder)
        )
        .accessibilityValue(folderPath)
    }

    private var displayFolder: String {
        AgentProfileSignIn.abbreviated(folderPath, home: home)
    }

    private var help: String? {
        AgentProfileStatusPresentation.help(
            state, kind: kind, folder: folderPath, home: home, expectedSignIn: expectedSignIn,
            now: Date())
    }
}

/// The header of one agent's group: the vendor mark, the agent name, the
/// number of profiles, and an optional Add button. Standalone, like
/// `AgentProfileRow`.
struct AgentProfileAgentHeader: View {
    let kind: AgentProfileKind
    /// `nil` hides the count.
    var profileCount: Int?
    /// `false` adds "Not installed".
    var isInstalled = true
    /// `nil` hides the Add button.
    var onAdd: (() -> Void)?

    var body: some View {
        HStack(spacing: RafuMetrics.space2) {
            HStack(spacing: RafuMetrics.space2) {
                AgentIconView(cli: kind.cli, size: 14)
                Text(kind.displayName).font(.rafu(.subheadline).weight(.semibold))
                if let detail {
                    Text(detail)
                        .font(.rafu(.caption))
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                ([kind.displayName] + [detail].compactMap { $0 }).joined(separator: ", ")
            )
            .accessibilityAddTraits(.isHeader)
            Spacer()
            if let onAdd {
                Button("Add Profile…", action: onAdd)
                    .controlSize(.small)
                    .help("Add an account profile for \(kind.displayName).")
                    .accessibilityLabel("Add \(kind.displayName) profile")
            }
        }
    }

    private var detail: String? {
        if !isInstalled { return "Not installed" }
        guard let profileCount else { return nil }
        return profileCount == 1 ? "1 profile" : "\(profileCount) profiles"
    }
}
