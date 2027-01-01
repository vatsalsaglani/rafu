import SwiftUI

/// The stored values of Settings ▸ Notch & Island, except those of the Live
/// Activity. The same keys as `NotchDisplayPreferenceStore`.
struct NotchStoredSettings: DynamicProperty {
    @AppStorage(NotchCompanionPreferenceStore.defaultsKey) var companion = true
    @AppStorage(NotchDisplayPreferenceStore.usageGlancePositionKey)
    var position: UsageGlancePosition = .belowIsland
    @AppStorage(NotchDisplayPreferenceStore.mascotKey) var mascot = true
    @AppStorage(RafuMascotYarnLook.key) var yarn = RafuMascotYarnLook.theme
    @AppStorage(NotchDisplayPreferenceStore.openOnHoverKey) var opensOnHover = true
    @AppStorage(NotchDisplayPreferenceStore.plainDisplayPillKey) var floatingPill = false
    @AppStorage(NotchSection.ensembles.defaultsKey) var showsAgents = true
    @AppStorage(NotchSection.upNext.defaultsKey) var showsUpNext = true
    @AppStorage(NotchSection.nowPlaying.defaultsKey) var showsNowPlaying = true
    @AppStorage(NotchSection.usage.defaultsKey) var showsUsage = true
    @AppStorage(NotchSection.meetings.defaultsKey) var showsMeetings = true
    @AppStorage(NotchDisplayPreferenceStore.systemNowPlayingKey) var nowPlayingAnyApp = true
    @AppStorage(NotchDisplayPreferenceStore.approvalPeekKey) var approvalPeek = true

    func isOn(_ section: NotchSection) -> Binding<Bool> {
        switch section {
        case .ensembles: $showsAgents
        case .upNext: $showsUpNext
        case .nowPlaying: $showsNowPlaying
        case .usage: $showsUsage
        case .meetings: $showsMeetings
        }
    }

    /// The values for the picture and the sentences.
    var values: MacTopEdge.Settings {
        var values = MacTopEdge.Settings()
        values.companion = companion
        values.position = position
        values.mascot = mascot
        values.yarn = yarn
        values.opensOnHover = opensOnHover
        values.floatingPill = floatingPill
        values.sections = [
            .ensembles: showsAgents, .upNext: showsUpNext, .nowPlaying: showsNowPlaying,
            .usage: showsUsage, .meetings: showsMeetings,
        ]
        values.nowPlayingAnyApp = nowPlayingAnyApp
        values.approvalPeek = approvalPeek
        return values
    }
}

/// Whether the companion exists, where, its mark, and how it opens.
struct NotchCompanionSettingsSection: View {
    let stored: NotchStoredSettings
    let mac: NotchCompanionSurface

    var body: some View {
        let values = stored.values
        SettingsSection(SettingsRowID.companion.info.section) {
            SettingsSwitchRow(
                .companion, isOn: stored.$companion,
                text: NotchSettingsPresentation.companion(values, mac: mac))
            SettingsChoiceRow(
                .companionPosition,
                choices: UsageGlancePosition.allCases.map {
                    CustomizeSegment(id: $0.rawValue, title: $0.title(on: mac))
                },
                selection: stored.position.rawValue,
                text: NotchSettingsPresentation.position(values, mac: mac),
                reason: stored.companion ? nil : NotchSettingsPresentation.companionOff
            ) { raw in
                if let position = UsageGlancePosition(rawValue: raw) { stored.position = position }
            }
            SettingsSwitchRow(
                .mascot, isOn: stored.$mascot, text: NotchSettingsPresentation.mascot(values),
                reason: stored.companion ? nil : NotchSettingsPresentation.companionOff)
            // The mascot of a board has this yarn too, so the row is never off.
            SettingsChoiceRow(
                .mascotYarn,
                choices: RafuMascotYarnLook.allCases.map {
                    CustomizeSegment(id: $0.rawValue, title: $0.title)
                },
                selection: values.yarn.rawValue
            ) { raw in
                if let look = RafuMascotYarnLook(rawValue: raw) { stored.yarn = look }
            }
            SettingsSwitchRow(
                .openOnHover, isOn: stored.$opensOnHover,
                text: stored.opensOnHover ? nil : "A click opens the panel.",
                reason: NotchSettingsPresentation.openOnHoverReason(values, mac: mac))
            SettingsAdvanced([.floatingPill]) {
                SettingsSwitchRow(
                    .floatingPill, isOn: stored.$floatingPill,
                    reason: NotchSettingsPresentation.floatingPillReason(values))
            }
        }
        // The companion reads its settings again and moves.
        .onChange(of: values) { _, _ in
            NotchCompanionModel.shared.displayPreferencesDidChange()
        }
    }
}

/// The tabs of the open panel and of the card in the menu bar.
struct NotchPanelSettingsSection: View {
    let stored: NotchStoredSettings

    var body: some View {
        let values = stored.values
        SettingsSection(SettingsRowID.panelAgents.info.section) {
            ForEach(NotchSection.settingsRows) { section in
                SettingsSwitchRow(
                    section.settingsRow, isOn: stored.isOn(section),
                    text: NotchSettingsPresentation.section(section),
                    reason: NotchSettingsPresentation.sectionReason(section, values))
            }
            SettingsAdvanced([.nowPlayingAnyApp]) {
                SettingsSwitchRow(
                    .nowPlayingAnyApp, isOn: stored.$nowPlayingAnyApp,
                    text: NotchSettingsPresentation.nowPlayingAnyApp(stored.nowPlayingAnyApp),
                    reason: stored.companion ? nil : NotchSettingsPresentation.companionOff)
            }
        }
        .onChange(of: stored.nowPlayingAnyApp) { _, _ in
            NotchCompanionModel.shared.nowPlaying.sourcePreferenceDidChange()
        }
    }
}
