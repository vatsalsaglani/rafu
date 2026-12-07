import RafuCore
import SwiftUI

/// Ensemble ▸ Add to Ensemble ▸ Agent: for each ready agent with accounts a
/// section with Default and each profile, then one section with each other
/// ready agent by name. Plain buttons, no check marks (this is an add list,
/// not a choice) and no vendor marks (a menu draws an image at 1 pt).
struct CanvasAgentAddMenuItems: View {
    let board: CanvasBoardState
    let session: WorkspaceSession

    var body: some View {
        let entries = CanvasAgentStartCatalog.live()
        if entries.isEmpty {
            Button("No Agent Is Ready") {}
                .disabled(true)
        }
        ForEach(AgentProfileKind.allCases, id: \.self) { kind in
            let ofKind = entries.filter { $0.kind == kind }
            if !ofKind.isEmpty {
                Section(kind.displayName) {
                    ForEach(ofKind) { entry in
                        Button {
                            CanvasAgentProfiles.current.addAgentNode(
                                entry, board: board, session: session)
                        } label: {
                            label(entry)
                        }
                        .disabled(!entry.isEnabled)
                    }
                }
            }
        }
        let agents = entries.filter { !$0.hasAccounts }
        if !agents.isEmpty {
            Section {
                ForEach(agents) { entry in
                    Button(entry.agentName) {
                        CanvasAgentProfiles.current.addAgentNode(
                            entry, board: board, session: session)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func label(_ entry: CanvasAgentStartCatalog.Entry) -> some View {
        if let profile = entry.profile {
            CanvasAgentProfileMenuLabel(profile: profile, detail: entry.disabledReason)
        } else {
            Text(entry.disabledReason.map { "Default (\($0))" } ?? "Default")
        }
    }
}

/// One agent row of the Add palette: the agent mark and name, the profile
/// icon and the profile name as text (Claude Code and Codex only), and for a
/// row that cannot start its reason word, dimmed. 26 pt high, like a shell
/// chip.
struct CanvasAddPaletteAgentRow: View {
    @Environment(\.rafuTheme) private var theme
    let entry: CanvasAgentStartCatalog.Entry
    let isHighlighted: Bool
    let isHovered: Bool
    let choose: () -> Void
    let hover: (Bool) -> Void

    static let height: CGFloat = 26

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 6) {
                AgentIconView(cli: entry.cli, size: 14)
                    .accessibilityHidden(true)
                if entry.hasAccounts {
                    Text(entry.agentName)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.palette.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                    AgentProfileIconView(entry.profile?.icon ?? .fallback, size: 14)
                    Text(entry.profileName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                } else {
                    Text(entry.agentName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .layoutPriority(1)
                }
                Spacer(minLength: 4)
                if let reason = entry.disabledReason {
                    Text(reason)
                        .font(.system(size: 10))
                        .foregroundStyle(theme.palette.textMuted)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.horizontal, 8)
            .frame(height: Self.height)
            .opacity(entry.isEnabled ? 1 : 0.55)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(
                        isHighlighted ? theme.palette.borderStrong : Color.clear, lineWidth: 1)
            )
            .contentShape(.rect(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .onHover(perform: hover)
        .help(Self.helpText(entry))
        .accessibilityLabel(Self.accessibilityLabel(entry))
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }

    private var fill: Color {
        if isHighlighted { return theme.palette.selection }
        return isHovered && entry.isEnabled ? theme.palette.hover : Color.clear
    }

    /// "Add Claude Code with personal-test", "Add Antigravity", or the
    /// reason it cannot start.
    static func helpText(_ entry: CanvasAgentStartCatalog.Entry) -> String {
        if let reason = entry.disabledReason {
            return "\(entry.profileName): \(reason). Sign in from the Agents pane first."
        }
        guard entry.hasAccounts else { return "Add \(entry.agentName) and start it" }
        return "Add \(entry.agentName) with \(entry.profileName) and start it"
    }

    /// "Add Claude Code, personal-test" plus ", Signed out" when disabled;
    /// "Add Antigravity" for an agent with no accounts.
    static func accessibilityLabel(_ entry: CanvasAgentStartCatalog.Entry) -> String {
        guard entry.hasAccounts else { return "Add \(entry.agentName)" }
        return ["Add \(entry.agentName), \(entry.profileName)", entry.disabledReason]
            .compactMap { $0 }.joined(separator: ", ")
    }
}
