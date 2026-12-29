import SwiftUI

/// Settings ▸ Notch & Island: the companion at the top of the screen, alerts
/// and the Dynamic Island, with one picture of the top edge of the Mac.
struct NotchSettingsPage: View {
    /// What the picture shows. It is no setting.
    struct Example: Equatable {
        /// `nil`: the kind of this Mac.
        var mac: NotchCompanionSurface?
        var moment = MacTopEdge.Moment.rest
        var section: NotchSection?
    }

    private let stored = NotchStoredSettings()
    @AppStorage("terminalAttentionSurface") private var terminalAttentionSurface =
        TerminalAttentionSurface.both.rawValue
    @State private var liveActivity: LiveActivitySettingsModel
    @State private var preview: SettingsPreviewModel
    @State private var example: Example

    /// The parameters are for tests and pictures.
    init(
        example: Example = Example(), preview: SettingsPreviewModel = SettingsPreviewModel(),
        liveActivity: LiveActivitySettingsModel = LiveActivitySettingsModel()
    ) {
        _example = State(initialValue: example)
        _preview = State(initialValue: preview)
        _liveActivity = State(initialValue: liveActivity)
    }

    private var values: MacTopEdge.Settings {
        var values = stored.values
        values.attention = TerminalAttentionSurface(rawValue: terminalAttentionSurface) ?? .both
        values.liveActivity = liveActivity.pictured(
            showsControls: LiveActivityStatusRegistry.provider.showsControls)
        return values
    }

    var body: some View {
        // The companion reads the screen; it follows a change of display.
        let mac = NotchCompanionModel.shared.surface
        SettingsPage(.notch) {
            NotchCompanionSettingsSection(stored: stored, mac: mac)
            NotchPanelSettingsSection(stored: stored)
            alerts
            LiveActivitySettingsSection(model: liveActivity, mac: mac)
        } picture: {
            MacTopEdgePicture(settings: values, thisMac: mac, example: $example)
        }
        .environment(preview)
        .onChange(of: preview.changeSerial) { _, _ in
            guard let row = preview.shownRow, let moment = MacTopEdge.moment(of: row) else {
                return
            }
            example.moment = moment
            example.section = MacTopEdge.section(of: row)
        }
    }

    /// How an agent or a terminal in the background tells that it needs you.
    private var alerts: some View {
        SettingsSection(SettingsRowID.approvalPeek.info.section) {
            SettingsSwitchRow(
                .approvalPeek, isOn: stored.$approvalPeek,
                text: NotchSettingsPresentation.approvalPeek(stored.values),
                reason: stored.companion ? nil : NotchSettingsPresentation.companionOff)
            SettingsChoiceRow(
                .terminalAttention,
                choices: TerminalAttentionSurface.allCases.map {
                    CustomizeSegment(id: $0.rawValue, title: $0.displayName)
                },
                selection: values.attention.rawValue,
                text: NotchSettingsPresentation.attention(values.attention)
            ) { terminalAttentionSurface = $0 }
        }
    }
}
