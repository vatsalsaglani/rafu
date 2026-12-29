import SwiftUI

/// The body of the standard `Settings` scene (`RafuApplication`): a sidebar
/// with eleven pages in four groups, a search over all rows, and one page at a
/// time. This is the only way a user reaches Settings: ⌘, and every
/// "Settings…" entry point open this one window. Each page has its own file in
/// `Settings/Pages`.
struct RafuSettingsView: View {
    @AppStorage("themeChoice") private var themeChoice = RafuThemeChoice.system.rawValue
    @AppStorage("themeRevision") private var themeRevision = 0
    @Environment(\.colorScheme) private var systemScheme
    @State private var window: SettingsWindowModel
    private let paneRouter = SettingsPaneRouter.shared

    init(window: SettingsWindowModel = SettingsWindowModel()) {
        _window = State(initialValue: window)
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsTitleRow(title: window.title)
            SettingsWindowFrame(window: window, page: page)
                .frame(
                    minWidth: SettingsPresentationLayout.minimumWindowWidth,
                    idealWidth: SettingsPresentationLayout.windowWidth,
                    maxWidth: SettingsPresentationLayout.windowWidth,
                    minHeight: SettingsPresentationLayout.minimumPaneHeight,
                    idealHeight: SettingsPresentationLayout.idealPaneHeight,
                    maxHeight: SettingsPresentationLayout.maximumPaneHeight
                )
        }
        .navigationTitle(window.title)
        .background(activeTheme.palette.appBackground)
        // macOS draws a grey band in a title bar that is only transparent.
        .background(
            FlatWindowChrome(
                titleBarColor: NSColor(activeTheme.palette.appBackground),
                topologyToken: FlatWindowChrome.TopologyToken(
                    editorNodes: [], focusedGroupID: nil, canvasIdentity: "settings",
                    windowTitleIdentity: window.title))
        )
        .background(SettingsOldWindowWidth())
        .rafuTheme(activeTheme)
        .preferredColorScheme(preferredColorScheme)
        .onChange(of: paneRouter.request, initial: true) { showRequestedPane() }
    }

    private func showRequestedPane() {
        guard let request = paneRouter.takeRequest() else { return }
        window.show(request.pane, row: request.row)
    }

    @ViewBuilder
    private func page(_ pane: SettingsPane) -> some View {
        switch pane {
        case .general: GeneralSettingsPage()
        case .appearance:
            // It has its own layout, with no page header and no scroll view around it.
            CustomizePage(
                settings: .shared, preview: CustomizeLivePreview.self,
                isShown: window.pane == .appearance && !window.isSearching,
                reveal: window.appearanceReveal)
        case .notch: NotchSettingsPage()
        case .agents: AgentsSettingsPage()
        case .ensemble: EnsembleSettingsPage()
        case .usage: UsageSettingsPage()
        case .voice: VoiceSettingsPage()
        case .meetings: MeetingsSettingsPage()
        case .providers: ProvidersSettingsPage()
        case .languageServers: LanguageServersSettingsPage()
        case .permissions: PermissionsSettingsPage()
        }
    }

    private var activeTheme: RafuTheme {
        _ = themeRevision
        return RafuThemeCatalog.resolved(identifier: themeChoice, systemScheme: systemScheme)
    }

    private var preferredColorScheme: ColorScheme? {
        themeChoice == RafuThemeChoice.system.rawValue ? nil : activeTheme.colorScheme
    }
}
