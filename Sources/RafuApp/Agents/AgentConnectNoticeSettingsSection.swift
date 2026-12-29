import SwiftUI

/// Settings ▸ Agents ▸ Setup notices: the switch for the "agent is not
/// connected" strip in terminals, and the reset of the shown notices.
/// Setup itself is in the Agents pane.
struct AgentConnectNoticeSettingsSection: View {
    @AppStorage(AgentsSetupCardPreference.key) private var setupCardDismissed = false

    private var store: AgentConnectNoticeStore { .shared }

    var body: some View {
        Section {
            Toggle(
                Self.toggleTitle,
                isOn: Binding(get: { store.enabled }, set: { store.enabled = $0 })
            )
            .settingsAnchor(.setupNotices)
            HStack {
                Spacer()
                Button("Show Setup Notices Again") {
                    setupCardDismissed = false
                    store.resetShown()
                }
                .disabled(!setupCardDismissed && !store.hasShownKeys)
                .help("Show each agent's setup notice one more time")
            }
            .settingsAnchor(.setupNoticesAgain)
        } header: {
            Text("Setup notices").rafuFormHeader()
        } footer: {
            Text(Self.footer).rafuFormFooter()
        }
    }

    static let toggleTitle = "Show a notice when an agent is not connected"
    static let footer =
        "When an agent starts in a Rafu terminal and is not connected, Rafu shows one line in that terminal, one time for each agent. To check, Rafu reads that agent's configuration and skill files when it starts, until its notice was shown. The notice changes nothing; Connect opens the review in the Agents pane."
}
