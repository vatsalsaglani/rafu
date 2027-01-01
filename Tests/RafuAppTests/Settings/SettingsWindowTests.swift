import AppKit
import RafuCore
import RafuWidgetShared
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Settings: the window, the router and the pictures' model")
@MainActor
struct SettingsWindowTests {
    // MARK: Pages

    @Test("A page is built on its first visit and then kept")
    func pagesAreKept() {
        let window = SettingsWindowModel()
        #expect(window.visitedPanes == [.general])
        window.show(.usage)
        window.show(.general)
        #expect(window.pane == .general)
        #expect(window.visitedPanes == [.general, .usage])
    }

    @Test("A request with a row in Advanced opens the fold and marks the row")
    func requestOpensAdvanced() throws {
        let router = SettingsPaneRouter()
        router.request(.notch, row: .floatingPill)
        let request = try #require(router.takeRequest())
        #expect(router.takeRequest() == nil, "one time")
        let window = SettingsWindowModel()
        window.show(request.pane, row: request.row)
        #expect(window.pane == .notch)
        #expect(window.openAdvanced == [SettingsRowID.floatingPill.info.sectionID])
        #expect(window.markedRow == .floatingPill)
        let first = try #require(window.reveal)
        window.show(.notch, row: .floatingPill)
        #expect(window.reveal != first, "the same row can come again")
        window.toggleAdvanced(SettingsRowID.floatingPill.info.sectionID)
        #expect(window.openAdvanced.isEmpty)
    }

    @Test("A request with no row, or with a row in view, opens no fold")
    func plainRequests() {
        let router = SettingsPaneRouter()
        router.request(.providers)
        #expect(router.takeRequest() == SettingsPaneRequest(pane: .providers))
        let window = SettingsWindowModel()
        window.show(.providers)
        #expect(window.reveal == nil && window.markedRow == nil)
        window.show(.meetings, row: .meetingMicrophone)
        #expect(window.openAdvanced.isEmpty && window.markedRow == .meetingMicrophone)
    }

    @Test("Each caller asks for a page that exists, and for a row of that page")
    func callers() throws {
        let root = SettingsSourceRoot.url
        let calls = [
            ("App/UsageDeepLink.swift", "request(.usage)"),
            ("WhatsNew/WhatsNewView.swift", "request(.appearance)"),
            ("Canvas/Views/CanvasHeaderUsageMark.swift", "request(.usage)"),
            ("Voice/VoiceCompanionView.swift", "request(.voice)"),
            ("Voice/VoiceStatusItem.swift", "request(.voice)"),
            ("Permissions/PermissionsSettingsSection.swift", "request(.voice)"),
            ("Permissions/PermissionsSettingsSection.swift", "request(.meetings)"),
            ("Meetings/Detail/MeetingShareMenu.swift", "request(.meetings)"),
            (
                "Meetings/Window/MeetingsStartView.swift",
                "request(.meetings, row: .meetingMicrophone)"
            ),
            ("Views/GitCommitComposerView.swift", "request(.providers, row: .aiProviders)"),
            ("Views/NotchSectionViews.swift", "request(.usage)"),
        ]
        for (file, call) in calls {
            let source = try String(contentsOf: root.appending(path: file), encoding: .utf8)
            #expect(source.contains("SettingsPaneRouter.shared.\(call)"), "\(file)")
        }
        #expect(SettingsRowID.meetingMicrophone.info.page == .meetings)
        #expect(SettingsRowID.aiProviders.info.page == .providers)
    }

    @Test("The arrow keys and letters move in the order of the sidebar")
    func sidebarKeys() {
        let window = SettingsWindowModel()
        window.movePane(by: -1)
        #expect(window.pane == .general)
        window.movePane(by: 2)
        #expect(window.pane == .notch)
        window.showPane(startingWith: "p")
        #expect(window.pane == .providers)
        window.showPane(startingWith: "P")
        #expect(window.pane == .permissions)
        window.movePane(by: 1)
        #expect(window.pane == .permissions)
        window.showPane(startingWith: "x")
        #expect(window.pane == .permissions)
    }

    // MARK: Search

    @Test("Return opens the marked result, and the search goes away")
    func searchOpensARow() {
        let window = SettingsWindowModel()
        window.query = "approval peek"
        #expect(window.isSearching && window.title == "Search")
        window.openCurrentResult()
        #expect(window.pane == .notch && window.markedRow == .approvalPeek)
        #expect(!window.isSearching && window.title == "Notch & Island")
    }

    @Test("The mark of the results stays inside them, and no result opens nothing")
    func resultKeys() {
        let window = SettingsWindowModel()
        window.query = "history"
        window.moveResult(by: -1)
        #expect(window.currentResult == 0)
        window.moveResult(by: 100)
        #expect(window.currentResult == window.results.count - 1)
        window.query = "zebra"
        #expect(window.currentResult == 0 && window.results.isEmpty)
        window.moveResult(by: 1)
        window.openCurrentResult()
        #expect(window.pane == .general && window.isSearching)
    }

    @Test("An option of the Appearance page goes to that page and its group")
    func searchOpensAnOption() throws {
        let window = SettingsWindowModel()
        window.query = "replies on the board"
        window.openCurrentResult()
        #expect(window.pane == .appearance)
        #expect(window.appearanceReveal?.row == .option(.boardReplies))
    }

    // MARK: Window

    @Test("A window with the old width opens at the new one, inside the screen")
    func oldWidth() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 900)
        func widened(_ x: CGFloat, _ width: CGFloat) -> CGRect? {
            SettingsOldWindowWidth.widenedFrame(
                CGRect(x: x, y: 200, width: width, height: 678), screen: screen)
        }
        #expect(widened(100, 780) == CGRect(x: 100, y: 200, width: 900, height: 678))
        #expect(widened(700, 780)?.maxX == 1512)
        #expect(widened(100, 700) == nil)
        #expect(widened(100, 900) == nil)
    }

    @Test("The Appearance page keeps two columns beside the sidebar at each text size")
    func appearanceFits() {
        let width = SettingsPresentationLayout.windowWidth
        for size in RafuInterfaceTextSize.allCases {
            let page =
                width - SettingsPresentationLayout.sidebarWidth(scale: size.scale, isNarrow: false)
            #expect(CustomizeArrangement(width: page, scale: size.scale) == .sideBySide, "\(size)")
        }
        let narrow =
            SettingsPresentationLayout.minimumWindowWidth
            - SettingsPresentationLayout.sidebarWidth(scale: 1.31, isNarrow: true)
        #expect(CustomizeArrangement(width: narrow, scale: 1.31) == .stacked)
    }

    @Test("A picture is not pinned in the narrow window with the largest text")
    func pinnedPicture() {
        #expect(SettingsPageLayout.pinsPicture(isNarrow: false, scale: 1.31))
        #expect(SettingsPageLayout.pinsPicture(isNarrow: true, scale: 1.15))
        #expect(!SettingsPageLayout.pinsPicture(isNarrow: true, scale: 1.31))
    }

    // MARK: The model of the pictures

    @Test("The pointer on a choice previews it, and a click waits until the pointer leaves")
    func preview() {
        let model = SettingsPreviewModel()
        model.hover(.mascot, value: .flag(false), isInside: true)
        #expect(model.isPreview && model.shownRow == .mascot)
        #expect(!model.flag(.mascot, true), "the value under the pointer")
        #expect(model.flag(.companion, true), "the other rows keep theirs")

        model.changed(.mascot)
        #expect(!model.isPreview && model.changeSerial == 1)
        #expect(!model.flag(.mascot, false), "the result, not the way back")
        model.hover(.mascot, value: .flag(true), isInside: true)
        #expect(!model.isPreview, "the pointer did not leave")
        model.leave(.mascot)
        model.hover(.mascot, value: .flag(true), isInside: true)
        #expect(model.isPreview)
    }

    @Test("A change with the keyboard does not stop the next preview of the pointer")
    func previewAfterKeyboardChange() {
        let model = SettingsPreviewModel()
        model.changed(.mascot)
        #expect(!model.isPreview && model.shownRow == .mascot)
        model.hover(.mascot, value: .flag(false), isInside: true)
        #expect(model.isPreview)

        // The pointer rests on another row.
        model.changed(.companion)
        model.hover(.companion, value: .flag(false), isInside: true)
        #expect(model.isPreview && model.shownRow == .companion)
    }

    @Test("From one word to the next, the exit of the first does not end the second")
    func previewBetweenWords() {
        let model = SettingsPreviewModel()
        let stored = UsageGlancePosition.belowIsland
        model.hover(.companionPosition, value: .choice("belowIsland"), isInside: true)
        model.hover(.companionPosition, value: .choice("menuBar"), isInside: true)
        model.hover(.companionPosition, value: .choice("belowIsland"), isInside: false)
        #expect(model.choice(.companionPosition, stored) == .menuBar)
        model.leave(.companionPosition)
        #expect(model.choice(.companionPosition, stored) == stored)
        model.hover(.monthlyLimit, value: .number(6), isInside: true)
        #expect(model.number(.monthlyLimit, 5) == 6)
    }

    @Test("Rows with the same reason show it one time")
    func reasons() {
        #expect(
            SettingsReasonLine.shown([nil, "a", "a", nil, "a", "b"]) == [
                nil, "a", nil, nil, "a", "b",
            ])
        #expect(SettingsReasonLine.shown([]).isEmpty)
    }

    @Test("VoiceOver hears the marks, the sentence and the reason")
    func speech() {
        #expect(
            SettingsRowSpeech.hint(
                marks: [.risk("No sandbox")], text: "Rafu refuses each request.",
                reason: "The Ensemble is off")
                == "No sandbox. Rafu refuses each request. The Ensemble is off.")
        #expect(SettingsRowSpeech.hint(marks: [], text: "", reason: nil).isEmpty)
    }
}

/// The strings were read from the sources before the sidebar was made. A
/// change here loses a setting of each user.
@Suite("Settings: each stored key stays")
@MainActor
struct SettingsStoredKeyTests {
    private struct StoredKey {
        let now: String
        let before: String

        init(_ now: String, _ before: String) {
            self.now = now
            self.before = before
        }
    }

    @Test("Each key has the string from before the sidebar")
    func keys() {
        let keys: [StoredKey] = [
            StoredKey(TerminalAttentionSurfaceStore.defaultsKey, "terminalAttentionSurface"),
            StoredKey(RafuHaptics.canvasHapticsDefaultsKey, "canvasHapticsEnabled"),
            StoredKey(FileIconProvider.colouredFileIconsKey, "colouredFileIcons"),
            StoredKey(MarkdownImageFolder.defaultsKey, "markdownImageFolder"),
            StoredKey(ThemeAppearancePreference.lightChoiceKey, "themeLightChoice"),
            StoredKey(ThemeAppearancePreference.darkChoiceKey, "themeDarkChoice"),
            StoredKey(WindowSurfacePreference.styleKey, "windowSurfaceStyle"),
            StoredKey(WindowSurfacePreference.frostLevelKey, "windowSurfaceFrost"),
            StoredKey(WindowSurfacePreference.frostContentKey, "windowSurfaceFrostContent"),
            StoredKey(NotchCompanionPreferenceStore.defaultsKey, "notchCompanionEnabled"),
            StoredKey(NotchDisplayPreferenceStore.mascotKey, "notchMascotEnabled"),
            StoredKey(RafuMascotYarnLook.key, "mascotYarnLook"),
            StoredKey(NotchDisplayPreferenceStore.openOnHoverKey, "notchOpenOnHover"),
            StoredKey(NotchDisplayPreferenceStore.plainDisplayPillKey, "notchPillOnPlainDisplays"),
            StoredKey(
                NotchDisplayPreferenceStore.systemNowPlayingKey, "notchNowPlayingSystemMedia"),
            StoredKey(
                NotchDisplayPreferenceStore.usageGlancePositionKey, "notchUsageGlancePosition"),
            StoredKey(NotchDisplayPreferenceStore.approvalPeekKey, "notchApprovalPeekEnabled"),
            StoredKey(NotchSection.ensembles.defaultsKey, "notchSection.ensembles"),
            StoredKey(NotchSection.upNext.defaultsKey, "notchSection.upNext"),
            StoredKey(NotchSection.nowPlaying.defaultsKey, "notchSection.nowPlaying"),
            StoredKey(NotchSection.usage.defaultsKey, "notchSection.usage"),
            StoredKey(NotchSection.meetings.defaultsKey, "notchSection.meetings"),
            StoredKey(RafuLiveActivitySettings.enabledKey, "liveActivity.enabled"),
            StoredKey(RafuLiveActivitySettings.scenesKey, "liveActivity.scenes"),
            StoredKey(
                RafuLiveActivitySettings.showsRequestTextKey, "liveActivity.showsRequestText"),
            StoredKey(RafuActivityWordmark.styleKey, "liveActivity.name.style"),
            StoredKey(RafuActivityWordmark.customKey, "liveActivity.name.custom"),
            StoredKey(AgentConnectNoticeStore.shownKey, "agentConnectNotice.shown"),
            StoredKey(AgentConnectNoticeStore.enabledKey, "agentConnectNotice.enabled"),
            StoredKey(AgentsSetupCardPreference.key, "agents.setupCard.dismissed"),
            StoredKey(AgentProfileEmailPreference.key, "agents.profiles.showEmail"),
            StoredKey(AgentHistoryStore.showsClaudeCodeKey, "agentHistory.showClaudeCode"),
            StoredKey(AgentHistoryStore.showsCodexKey, "agentHistory.showCodex"),
            StoredKey(AgentHistoryStore.showsAntigravityKey, "agentHistory.showAntigravity"),
            StoredKey(AgentHistoryStore.showsGrokBuildKey, "agentHistory.showGrokBuild"),
            StoredKey(CanvasChannelPromptPreference.key, "ensemble.confirmChannelPrompt"),
            StoredKey(AntigravityFolderTrustPreference.key, "agents.antigravity.trustFolder"),
            StoredKey(CanvasFullAccessPreference.key, "ensemble.allowFullAccessAgents"),
            StoredKey(CanvasRemoteImagePreference.modeKey, "ensemble.remoteImages.mode"),
            StoredKey(TerminalTitleRingsPreference.key, "usage.terminalTitleRings"),
            StoredKey(UsageProfileNamesPreference.key, "usage.showProfileNames"),
            StoredKey(UsageStripOrderStore.defaultsKey, "usageStripOrder"),
            StoredKey(UsageDisplayModeStore.defaultsKey, "usageDisplayMode"),
            StoredKey(UsageRingPaletteStore.defaultsKey, "usageRingPalette"),
            StoredKey(
                UsageNetworkConsentStore.key(for: UsageAccountID(provider: .claude)),
                "usageProviderNetworkConsent.claude"
            ),
            StoredKey(VoicePreferences.backendKey, "voice.backend"),
            StoredKey(VoicePreferences.voiceKey, "voice.voice"),
            StoredKey(VoicePreferences.shareTerminalTailKey, "voice.shareTerminalTail"),
            StoredKey(VoicePreferences.personalizationKey, "voice.personalization"),
            StoredKey(VoicePreferences.monthlyCapKey, "voice.monthlyCapUSD"),
            StoredKey(VoicePreferences.debugTranscriptKey, "voice.debugTranscript"),
            StoredKey(VoicePreferences.agentUpdatesKey, "voice.agentUpdates"),
            StoredKey(VoicePreferences.keepsCompanionKey, "voice.companion.keepOnCanvas"),
            StoredKey(MeetingPreferenceKeys.textEngine, "meetings.textEngine"),
            StoredKey(MeetingPreferenceKeys.speakerEngine, "meetings.speakerEngine"),
            StoredKey(MeetingPreferenceKeys.microphone, "meetings.microphone"),
            StoredKey(MeetingPreferenceKeys.audioRetention, "meetings.audioRetention"),
            StoredKey(MeetingPreferenceKeys.agentAccess, "meetings.agentAccess"),
            StoredKey(MeetingPreferenceKeys.voiceAccess, "meetings.voiceAccess"),
            StoredKey(MeetingAutoSummaryPreference.key, "meetings.autoSummary"),
        ]
        for key in keys { #expect(key.now == key.before) }
        #expect(Set(keys.map(\.before)).count == keys.count)
    }

    @Test("The rows that moved to a new file keep their key and their standard value")
    func movedRows() throws {
        let root = SettingsSourceRoot.url.appending(path: "Settings")
        func source(_ path: String) throws -> String {
            try String(contentsOf: root.appending(path: path), encoding: .utf8)
        }
        let general = try source("Pages/GeneralSettingsPage.swift")
        #expect(
            general.contains(
                "@AppStorage(\"showsProcessMemory\") private var showsProcessMemory = false"))
        #expect(
            general.contains(
                "@AppStorage(FileIconProvider.colouredFileIconsKey) private var colouredFileIcons = false"
            ))
        let notch = try source("Pages/NotchSettingsPage.swift")
        #expect(notch.contains("@AppStorage(\"terminalAttentionSurface\")"))
        #expect(notch.contains("TerminalAttentionSurface.both.rawValue"))
        let ensemble = try source("Pages/EnsembleSettingsPage.swift")
        #expect(
            ensemble.contains(
                "@AppStorage(RafuHaptics.canvasHapticsDefaultsKey) private var canvasHapticsEnabled = true"
            ))
        #expect(ensemble.contains(".haptics, isOn: $canvasHapticsEnabled"))
        let window = try source("RafuSettingsView.swift")
        #expect(window.contains("@AppStorage(\"themeChoice\")"))
        #expect(window.contains("@AppStorage(\"themeRevision\")"))
    }
}

/// `Sources/RafuApp` of this checkout.
enum SettingsSourceRoot {
    static let url = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "Sources/RafuApp")
}
