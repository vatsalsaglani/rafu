import SwiftUI

/// The one-line "agent is not connected" strip at the top of a terminal: an
/// editor terminal tab, a Terminal Group pane, or an Ensemble terminal node.
/// Shows nothing when that terminal has no notice.
///
/// It is not a modal, takes no focus and has no motion: the terminal keeps
/// the keyboard, so Escape never closes it. It stays until an action, the
/// end of the agent, or the switch going off. After a Connect it says
/// "Connected." with one OK button.
struct AgentConnectNoticeStrip: View {
    let terminalID: UUID

    private var store: AgentConnectNoticeStore { .shared }

    var body: some View {
        if let notice = store.notice(for: terminalID) {
            AgentConnectNoticeStripContent(terminalID: terminalID, notice: notice)
        }
    }
}

private struct AgentConnectNoticeStripContent: View {
    let terminalID: UUID
    let notice: AgentConnectNotice

    private var store: AgentConnectNoticeStore { .shared }
    private var integration: AgentIntegrationStatusStore { .shared }

    /// Every open piece of this notice is in place now (a Connect wrote it).
    private var isConnected: Bool {
        notice.openPieces.keys.allSatisfy {
            integration.pieceState($0, for: notice.cli) == .inPlace
        }
    }

    var body: some View {
        let connected = isConnected
        let text = connected ? notice.connectedText : notice.text
        AgentConnectNoticeBar(cli: notice.cli, text: text, isConnected: connected) {
            if connected {
                Button("OK") { store.dismiss(terminalID: terminalID) }
                    .controlSize(.small)
                    .fixedSize()
            } else {
                Button(notice.actionTitle) { store.connect(terminalID: terminalID) }
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(integration.isBusy)
                    .help("Show \(notice.cli.displayName) in the Agents pane and review the change")
                    .accessibilityLabel(
                        "\(notice.actionTitle.dropLast()) \(notice.cli.displayName)")
                Button("Not Now") { store.dismiss(terminalID: terminalID) }
                    .controlSize(.small)
                    .fixedSize()
                    .help("Close this notice. It does not show again for this agent.")
                Menu {
                    Button("Don't Show Again") { store.dontShowAgain(terminalID: terminalID) }
                    Button("Show Agents") {
                        store.requestShowAgents(terminalID: terminalID)
                    }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More setup notice actions")
                .accessibilityLabel("More setup notice actions")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(notice.accessibilityLabel)
        .onAppear {
            store.markSeen(terminalID: terminalID)
            AccessibilityNotification.Announcement(notice.text).post()
        }
    }
}

/// The look of the strip: the agent, a symbol, the words and the buttons.
/// Settings ▸ Agents draws its picture with it.
struct AgentConnectNoticeBar<Buttons: View>: View {
    let cli: ConductorCLIID
    let text: String
    var isConnected = false
    @ViewBuilder let buttons: Buttons

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(alignment: .center, spacing: RafuMetrics.space2) {
            AgentIconView(cli: cli, size: 14)
                .accessibilityHidden(true)
            Image(systemName: isConnected ? "checkmark.circle" : "circle.dashed")
                .foregroundStyle(theme.palette.textSecondary)
                .accessibilityHidden(true)
            Text(text)
                .font(.rafu(.callout))
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(text)
            buttons
        }
        .padding(.horizontal, RafuMetrics.space2)
        .padding(.vertical, RafuMetrics.space1)
        .background(theme.palette.elevatedBackground)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(
                    contrast == .increased ? theme.palette.borderStrong : theme.palette.borderSubtle
                )
                .frame(height: RafuMetrics.hairline)
                .accessibilityHidden(true)
        }
    }
}
