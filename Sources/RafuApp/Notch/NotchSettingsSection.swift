import SwiftUI

/// Settings ▸ Notch & Island: whether the notch companion exists, whether it
/// shows the mascot, how it opens, what it does on a Mac without a notch, and
/// which sections its panel offers. Every control writes `UserDefaults`
/// through `@AppStorage` (the same keys `NotchDisplayPreferenceStore` reads)
/// and then asks the companion model to reload and reposition.
struct NotchSettingsSection: View {
    @AppStorage(NotchCompanionPreferenceStore.defaultsKey) private var companionEnabled = true
    @AppStorage(NotchDisplayPreferenceStore.mascotKey) private var mascotEnabled = true
    @AppStorage(NotchDisplayPreferenceStore.openOnHoverKey) private var opensOnHover = true
    @AppStorage(NotchDisplayPreferenceStore.plainDisplayPillKey) private var pillOnPlainDisplays =
        false
    @AppStorage(NotchDisplayPreferenceStore.systemNowPlayingKey) private var systemNowPlaying =
        true
    @AppStorage(NotchDisplayPreferenceStore.usageGlancePositionKey)
    private var usageGlancePosition: UsageGlancePosition = .belowIsland
    @AppStorage(NotchDisplayPreferenceStore.approvalPeekKey) private var approvalPeek = true

    /// The kind of the companion's screen: notch, Dynamic Island, or plain.
    private var surface: NotchCompanionSurface { NotchCompanionModel.shared.surface }

    /// This Mac has a system Dynamic Island: the pill shows Usage only, and
    /// hover never opens it.
    private var isIsland: Bool { surface == .island }

    private var isInMenuBar: Bool { usageGlancePosition == .menuBar }

    private var footerText: String {
        var text =
            "Choose the sections the notch panel offers. Agents stays on if you turn every section off. Now Playing reads system media through the bundled adapter; with that off, it reads Music and Spotify only and asks macOS for permission the first time you connect it."
        text +=
            " In the menu bar, the companion is an item that opens a card with Agents, Up next, Usage, and Meetings, and shows how many agents need you."
        if isIsland {
            text +=
                " On a Mac with a Dynamic Island, the pill below the island opens usage details only."
        }
        return text
    }

    private var positionHelp: String {
        let own: String
        switch surface {
        case .notch: own = "a strip at the notch"
        case .island: own = "a small pill below the Dynamic Island"
        case .pill: own = "a small pill below the menu bar, if you turn it on"
        }
        return "Where the companion shows on this Mac: " + own
            + ", or an item with the other icons on the right of the menu bar. When the menu bar is full, macOS can hide the item behind the notch or in the » menu; hold Command and drag menu bar icons to move it."
    }

    var body: some View {
        Section {
            Toggle("Show notch companion", isOn: $companionEnabled)
                .help(
                    "A strip hugging the notch on notched Macs, with the Rafu mascot and a panel of your Ensembles, agents, Now Playing, and usage. On a Mac without a notch it appears only if you turn on the floating pill below; the attention HUD still appears on demand when a terminal session needs you."
                )
                .settingsAnchor(.companion)
            Toggle("Show the Rafu mascot", isOn: $mascotEnabled)
                .help(
                    "The mascot reacts to your agents: running, needs you, reply ready. Off shows the plain Rafu mark."
                )
                .disabled(!companionEnabled)
                .settingsAnchor(.mascot)
            Toggle("Open when the pointer rests on the notch", isOn: $opensOnHover)
                .help(
                    "Off: resting the pointer on the notch only widens the strip, and a click opens the panel."
                )
                .disabled(!companionEnabled || isIsland || isInMenuBar)
                .settingsAnchor(.openOnHover)
            Toggle("Show a floating pill on displays without a notch", isOn: $pillOnPlainDisplays)
                .help(
                    "Adds a small pill at the top centre, under the menu bar, on the built-in display of a Mac that has no notch."
                )
                .disabled(!companionEnabled || isInMenuBar)
                .settingsAnchor(.floatingPill)
            Picker("Companion position", selection: $usageGlancePosition) {
                ForEach(UsageGlancePosition.allCases) { position in
                    Text(position.title(on: surface)).tag(position)
                }
            }
            .help(positionHelp)
            .disabled(!companionEnabled)
            .settingsAnchor(.companionPosition)
            Toggle("Show approval peek", isOn: $approvalPeek)
                .help(
                    "Shows a small card below the notch, the pill or the menu bar item when an agent asks for approval. Off: requests show only in Up next."
                )
                .disabled(!companionEnabled)
                .settingsAnchor(.approvalPeek)
            ForEach(NotchSection.allCases) { section in
                NotchSectionToggle(section: section)
                    .disabled(!companionEnabled)
                    .settingsAnchor(section.settingsRow)
            }
            Toggle("Now Playing: read what any app plays", isOn: $systemNowPlaying)
                .help(
                    "Uses the bundled MediaRemote adapter, as Cider does, to show what any app plays (browsers and video too) without an Automation prompt. It relies on a private macOS framework. Off, or when the adapter is missing or stops, Rafu asks Music and Spotify instead."
                )
                .disabled(!companionEnabled)
                .settingsAnchor(.nowPlayingAnyApp)
        } header: {
            Text("Notch").rafuFormHeader()
        } footer: {
            Text(footerText).rafuFormFooter()
        }
        .onChange(of: systemNowPlaying) { _, _ in
            NotchCompanionModel.shared.nowPlaying.sourcePreferenceDidChange()
        }
        .onChange(of: companionEnabled) { _, _ in
            NotchCompanionModel.shared.displayPreferencesDidChange()
        }
        .onChange(of: mascotEnabled) { _, _ in
            NotchCompanionModel.shared.displayPreferencesDidChange()
        }
        .onChange(of: opensOnHover) { _, _ in
            NotchCompanionModel.shared.displayPreferencesDidChange()
        }
        .onChange(of: pillOnPlainDisplays) { _, _ in
            NotchCompanionModel.shared.displayPreferencesDidChange()
        }
        .onChange(of: usageGlancePosition) { _, _ in
            NotchCompanionModel.shared.displayPreferencesDidChange()
        }
        .onChange(of: approvalPeek) { _, _ in
            NotchCompanionModel.shared.displayPreferencesDidChange()
        }
    }
}

extension NotchSection {
    /// The row of this section in Settings.
    fileprivate var settingsRow: SettingsRowID {
        switch self {
        case .ensembles: .panelAgents
        case .upNext: .panelUpNext
        case .nowPlaying: .panelNowPlaying
        case .usage: .panelUsage
        case .meetings: .panelMeetings
        }
    }
}

/// One section's on/off switch, keyed by the section's own defaults key.
private struct NotchSectionToggle: View {
    let section: NotchSection
    @AppStorage private var isOn: Bool

    init(section: NotchSection) {
        self.section = section
        _isOn = AppStorage(wrappedValue: true, section.defaultsKey)
    }

    var body: some View {
        Toggle("Panel: " + section.title, isOn: $isOn)
            .help(section.summary)
            .onChange(of: isOn) { _, _ in
                NotchCompanionModel.shared.displayPreferencesDidChange()
            }
    }
}
