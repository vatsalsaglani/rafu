import SwiftUI

/// The card at the top of the Agents pane after an app update, while agents
/// of the update notice still need a connection. "Update…" reviews one
/// agent; "Review All…" reviews each agent in turn, with one sheet for each
/// agent. Nothing writes without its sheet.
struct AgentSetupUpdateCard: View {
    /// The agents that still need a connection, in roster order, with the
    /// words of each line.
    let lines: [(cli: ConductorCLIID, text: String)]
    let isBusy: Bool
    let update: (ConductorCLIID) -> Void
    let reviewAll: () -> Void
    let dismiss: () -> Void

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            VStack(alignment: .leading, spacing: 2) {
                Text(AgentSetupUpdatePolicy.cardTitle)
                    .font(.rafu(.callout).weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(AgentSetupUpdatePolicy.cardMessage)
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(lines, id: \.cli) { line in
                HStack(spacing: RafuMetrics.space2) {
                    AgentIconView(cli: line.cli, size: 14)
                        .rafuFrame(width: 16, height: 16)
                        .accessibilityHidden(true)
                    Text(line.text)
                        .font(.rafu(.callout))
                        .rafuLineLimit(2, larger: 3)
                        .truncationMode(.tail)
                    Spacer(minLength: RafuMetrics.space1)
                    Button(AgentSetupUpdatePolicy.updateButton) { update(line.cli) }
                        .controlSize(.small)
                        .rafuKeepsWidth()
                        .disabled(isBusy)
                        .accessibilityLabel("Update \(line.cli.displayName)")
                }
                .help(line.text)
            }
            HStack {
                Button(AgentSetupUpdatePolicy.laterButton, action: dismiss)
                    .controlSize(.small)
                    .help(
                        "Hide this card until the next update. The Setup rows of each agent stay.")
                Spacer()
                Button(AgentSetupUpdatePolicy.reviewAllButton, action: reviewAll)
                    .controlSize(.small)
                    .disabled(isBusy)
                    .help("Review the change of each agent in turn. Cancel stops.")
            }
        }
        .padding(RafuMetrics.space2)
        .background(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusDenseCard, style: .continuous)
                .fill(theme.palette.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusDenseCard, style: .continuous)
                .strokeBorder(theme.palette.borderSubtle)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel(AgentSetupUpdatePolicy.cardTitle)
    }
}

/// The sheet after an app update: the version, the agents that need a
/// review, and "Review…" (Return) or "Later" (Escape).
struct AgentSetupUpdatePopup: View {
    let title: String
    let message: String
    let review: () -> Void
    let later: () -> Void

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RafuPopupHeader(symbol: "arrow.triangle.2.circlepath", title: title)
            Text(message)
                .font(.rafu(13))
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            RafuPopupFooter {
                Button(AgentSetupUpdatePolicy.laterButton, action: later)
                    .buttonStyle(RafuSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                    .help("Close. The card in the Agents pane stays.")
                Button(AgentSetupUpdatePolicy.reviewButton, action: review)
                    .buttonStyle(RafuProminentButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .help("Show the Agents pane and review the change of each agent in turn.")
            }
        }
        .rafuFrame(width: 420, alignment: .top)
        .rafuPopupSurface(.sheet)
        .onExitCommand(perform: later)
    }
}
