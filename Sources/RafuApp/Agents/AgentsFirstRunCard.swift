import SwiftUI

/// The Mac-wide choice to hide the first-run card ("Not Now"). Only "Show
/// Setup Notices Again" in the Agents pane's More menu brings it back.
nonisolated enum AgentsSetupCardPreference {
    static let key = "agents.setupCard.dismissed"
}

/// The card at the top of the Agents pane while installed agents have an
/// open setup need and the person did not select Not Now. One Connect… for
/// each agent: there is no Connect All, so each change gets its own review.
struct AgentsFirstRunCard: View {
    /// The agents with a need, in roster order, and the pieces that need it.
    let needs: [(cli: ConductorCLIID, pieces: [AgentSetupPiece])]
    let isBusy: Bool
    let connect: (ConductorCLIID) -> Void
    let dismiss: () -> Void

    @Environment(\.rafuTheme) private var theme

    static let title = "Connect your agents"
    static let message =
        "Rafu shows activity and gives its Ensemble tools only after you connect an agent. You review each change."

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Self.title)
                    .font(.rafu(.callout).weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(Self.message)
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(needs, id: \.cli) { need in
                HStack(spacing: RafuMetrics.space2) {
                    AgentIconView(cli: need.cli, size: 14)
                        .rafuFrame(width: 16, height: 16)
                        .accessibilityHidden(true)
                    Text(Self.line(need.cli, need.pieces))
                        .font(.rafu(.callout))
                        .rafuLineLimit(1, larger: 3)
                        .truncationMode(.tail)
                    Spacer(minLength: RafuMetrics.space1)
                    Button("Connect…") { connect(need.cli) }
                        .controlSize(.small)
                        .rafuKeepsWidth()
                        .disabled(isBusy)
                        .accessibilityLabel("Connect \(need.cli.displayName)")
                }
                .help(Self.line(need.cli, need.pieces))
            }
            HStack {
                Spacer()
                Button("Not Now", action: dismiss)
                    .controlSize(.small)
                    .help("Hide this card. The Setup rows of each agent stay.")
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
        .accessibilityLabel(Self.title)
    }

    /// "Antigravity · Activity, Rafu tools, Skills".
    static func line(_ cli: ConductorCLIID, _ pieces: [AgentSetupPiece]) -> String {
        "\(cli.displayName) · " + pieces.map(\.title).joined(separator: ", ")
    }
}
