import Foundation
import RafuWidgetShared
import SwiftUI
import Testing

@testable import RafuApp

/// The picture of Settings ▸ Notch & Island says what the policies say. Each
/// expected value below comes from the policy that the companion, the alerts
/// or the Live Activity calls, not from a second copy of the rule.
struct MacTopEdgeTests {
    private static let macs: [NotchCompanionSurface] = [.notch, .island, .pill]
    private static let flags = [true, false]

    /// Each combination of the five settings that place and open the companion.
    private static let companions: [MacTopEdge.Settings] = flags.flatMap { companion in
        UsageGlancePosition.allCases.flatMap { position in
            flags.flatMap { opensOnHover in
                flags.map { pill in
                    var settings = MacTopEdge.Settings()
                    settings.companion = companion
                    settings.position = position
                    settings.opensOnHover = opensOnHover
                    settings.floatingPill = pill
                    return settings
                }
            }
        }
    }

    @Test("The companion is where the policy puts it", arguments: macs)
    func presence(mac: NotchCompanionSurface) {
        for settings in Self.companions {
            for moment in MacTopEdge.Moment.allCases {
                let edge = MacTopEdge(settings, mac: mac, moment: moment)
                #expect(
                    edge.presence
                        == CompanionPresence.resolve(
                            surface: mac, position: settings.position,
                            isEnabled: settings.companion, allowsPill: settings.floatingPill))
            }
        }
    }

    @Test("The pointer opens the panel only where it does so in the app", arguments: macs)
    func hover(mac: NotchCompanionSurface) {
        for settings in Self.companions {
            let edge = MacTopEdge(settings, mac: mac, moment: .hover)
            let opens =
                edge.presence.showsPanel
                && CompanionHoverPolicy.effectiveOpensOnHover(
                    preference: settings.opensOnHover, surface: mac)
            #expect((edge.host != nil) == opens)
            #expect(MacTopEdge(settings, mac: mac, moment: .rest).host == nil)
            // A click opens each companion that shows.
            let open = MacTopEdge(settings, mac: mac, moment: .open)
            #expect((open.host != nil) == (edge.presence != .none))
        }
    }

    @Test("The open panel has the tabs of the app", arguments: macs)
    func sections(mac: NotchCompanionSurface) {
        for mask in 0..<32 {
            var settings = MacTopEdge.Settings()
            let all = NotchSection.settingsRows
            for (bit, section) in all.enumerated() {
                settings.sections[section] = mask & (1 << bit) != 0
            }
            for position in UsageGlancePosition.allCases {
                settings.position = position
                settings.floatingPill = true
                for section in all {
                    let edge = MacTopEdge(settings, mac: mac, moment: .open, section: section)
                    let host = CompanionHost.menuBar
                    let expected = NotchSection.offered(
                        NotchSection.visible(flags: settings.sections),
                        host: position == .menuBar ? host : .panel(on: mac))
                    #expect(edge.sections == expected)
                    #expect(
                        edge.selected
                            == NotchSection.selection(remembered: section, visible: expected))
                }
            }
        }
    }

    @Test("An alert shows only when the app shows it", arguments: macs)
    func alerts(mac: NotchCompanionSurface) {
        for companion in Self.companions {
            for approvalPeek in Self.flags {
                for attention in TerminalAttentionSurface.allCases {
                    var settings = companion
                    settings.approvalPeek = approvalPeek
                    settings.attention = attention
                    let edge = MacTopEdge(settings, mac: mac, moment: .alerts)
                    let surfaces = NotchHUDPolicy.surfaces(for: attention, authorized: true)
                    #expect(edge.showsAlert == surfaces.hud)
                    #expect(edge.showsNotification == surfaces.notification)
                    #expect(
                        edge.showsApprovalCard
                            == ApprovalPeekPolicy.allowsCard(
                                isEnabled: approvalPeek, presence: edge.presence,
                                isPanelOpen: false, isMenuPopoverShown: false))
                    let rest = MacTopEdge(settings, mac: mac, moment: .rest)
                    #expect(!rest.showsAlert && !rest.showsApprovalCard && !rest.showsNotification)
                }
            }
        }
    }

    @Test("The island shows the first state of the list that is on")
    func liveActivityOrder() {
        for mask in 0..<16 {
            var live = MacTopEdge.LiveActivity(isEnabled: true)
            for (bit, kind) in RafuActivitySceneSettings.default.order.enumerated() {
                live.scenes.setOn(mask & (1 << bit) != 0, for: kind)
            }
            for kind in RafuActivitySceneSettings.default.order {
                live.scenes.moveUp(kind)
                var settings = MacTopEdge.Settings()
                settings.liveActivity = live
                let edge = MacTopEdge(settings, mac: .island, moment: .liveActivity)
                let first = live.scenes.normalized().enabledOrder.first
                if let first {
                    #expect(edge.island?.scene == first)
                } else {
                    let resolved = RafuActivitySceneResolver.resolve(
                        settings: live.scenes, inputs: .none,
                        keepsAliveWhenIdle: RafuActivityPolicy.keepsAliveWhenIdle)
                    #expect(edge.island?.scene == resolved)
                }
            }
        }
    }

    @Test("The request text and its buttons are those of the island")
    func requestText() throws {
        for showsText in Self.flags {
            for showsControls in Self.flags {
                var settings = MacTopEdge.Settings()
                settings.liveActivity = .init(
                    isEnabled: true, showsRequestText: showsText, showsControls: showsControls)
                let edge = MacTopEdge(settings, mac: .island, moment: .liveActivity)
                let part = try #require(edge.island?.request)
                #expect(part.summary == (showsText ? "npm test" : nil))
                let buttons = RafuActivityPresentation.requestButtons(
                    for: part, showsControls: showsControls)
                #expect(buttons.allow == (showsText && showsControls))
                let names = MacTopEdge.buttonNames(part, showsControls: showsControls)
                #expect(names.contains("Allow") == buttons.allow)
                #expect(names.contains("Deny") == buttons.deny)
                #expect(edge.result.contains("Allow") == buttons.allow)
                #expect((edge.fact != nil) == !showsControls)
            }
        }
    }

    @Test("Off or too old, there is no Live Activity")
    func liveActivityOff() {
        var settings = MacTopEdge.Settings()
        for mac in Self.macs {
            #expect(MacTopEdge(settings, mac: mac, moment: .liveActivity).island == nil)
        }
        settings.liveActivity = .init(isSupported: false, isEnabled: true)
        let edge = MacTopEdge(settings, mac: .island, moment: .liveActivity)
        #expect(edge.island == nil)
        #expect(edge.result.contains("27.3"))
    }

    @Test("Each setting changes the picture or its words in its own part")
    func eachSettingShows() {
        func isDifferent(
            _ moment: MacTopEdge.Moment, mac: NotchCompanionSurface = .notch,
            section: NotchSection? = nil, from: MacTopEdge.Settings = .init(),
            _ change: (inout MacTopEdge.Settings) -> Void
        ) -> Bool {
            var next = from
            change(&next)
            return MacTopEdge(from, mac: mac, moment: moment, section: section)
                != MacTopEdge(next, mac: mac, moment: moment, section: section)
        }
        #expect(isDifferent(.rest) { $0.companion = false })
        #expect(isDifferent(.rest) { $0.position = .menuBar })
        #expect(isDifferent(.rest) { $0.mascot = false })
        for look in RafuMascotYarnLook.allCases where look != .theme {
            #expect(isDifferent(.rest) { $0.yarn = look })
        }
        #expect(isDifferent(.rest, mac: .pill) { $0.floatingPill = true })
        #expect(isDifferent(.hover) { $0.opensOnHover = false })
        for section in NotchSection.allCases {
            #expect(isDifferent(.open, section: section) { $0.sections[section] = false })
        }
        #expect(isDifferent(.open, section: .nowPlaying) { $0.nowPlayingAnyApp = false })
        #expect(isDifferent(.alerts) { $0.approvalPeek = false })
        for surface in TerminalAttentionSurface.allCases where surface != .both {
            #expect(isDifferent(.alerts) { $0.attention = surface })
        }
        #expect(isDifferent(.liveActivity, mac: .island) { $0.liveActivity.isEnabled = true })
        var on = MacTopEdge.Settings()
        on.liveActivity.isEnabled = true
        #expect(
            isDifferent(.liveActivity, mac: .island, from: on) {
                $0.liveActivity.scenes.moveDown(.request)
            })
        #expect(
            isDifferent(.liveActivity, mac: .island, from: on) {
                $0.liveActivity.showsRequestText = false
            })
        #expect(
            isDifferent(.liveActivity, mac: .island, from: on) {
                $0.liveActivity.nameStyle = .gujarati
            })
    }

    @Test("Each row of the page has its part, and no other row has one")
    func moments() {
        for info in SettingsRegistry.all {
            #expect((MacTopEdge.moment(of: info.id) != nil) == (info.page == .notch))
        }
        for section in NotchSection.settingsRows {
            #expect(MacTopEdge.section(of: section.settingsRow) == section)
        }
        #expect(MacTopEdge.section(of: .nowPlayingAnyApp) == .nowPlaying)
        #expect(MacTopEdge.section(of: .mascot) == nil)
    }
}

/// The sentence and the reason of each row.
struct NotchSettingsPresentationTests {
    private typealias Words = NotchSettingsPresentation

    @Test("A row of the companion that is off always says why")
    func companionReasons() {
        for mac in [NotchCompanionSurface.notch, .island, .pill] {
            for companion in [true, false] {
                for position in UsageGlancePosition.allCases {
                    var values = MacTopEdge.Settings()
                    values.companion = companion
                    values.position = position
                    let canHover =
                        companion && position == .belowIsland
                        && CompanionHoverPolicy.effectiveOpensOnHover(
                            preference: true, surface: mac)
                    #expect((Words.openOnHoverReason(values, mac: mac) == nil) == canHover)
                    #expect(
                        (Words.floatingPillReason(values) == nil)
                            == (companion && position == .belowIsland))
                    #expect((Words.sectionReason(.usage, values) == nil) == companion)
                }
            }
        }
        // Tests do not register the recorder, as on macOS 15.
        #expect(Words.sectionReason(.meetings, .init())?.contains("macOS 26") == true)
    }

    @Test("The companion says when this Mac shows none")
    func companionText() {
        var values = MacTopEdge.Settings()
        #expect(Words.companion(values, mac: .notch) == nil)
        #expect(Words.companion(values, mac: .island) == nil)
        #expect(Words.companion(values, mac: .pill)?.contains("floating pill") == true)
        values.floatingPill = true
        #expect(Words.companion(values, mac: .pill) == nil)
        values.companion = false
        #expect(Words.companion(values, mac: .notch)?.contains("alert") == true)
    }

    @Test("Each Live Activity row says why it is off")
    func liveActivityReasons() {
        var noRequests = RafuActivitySceneSettings.default
        noRequests.setOn(false, for: .request)
        #expect(Words.liveActivityReason(isSupported: true) == nil)
        #expect(Words.liveActivityReason(isSupported: false)?.contains("27.3") == true)
        #expect(Words.islandReason(isSupported: false, isEnabled: true)?.contains("27.3") == true)
        #expect(Words.islandReason(isSupported: true, isEnabled: false) == Words.islandOff)
        #expect(Words.islandReason(isSupported: true, isEnabled: true) == nil)
        #expect(
            Words.requestTextReason(isSupported: true, isEnabled: true, scenes: .default) == nil)
        #expect(
            Words.requestTextReason(isSupported: true, isEnabled: true, scenes: noRequests)
                == "Agent requests is off in the list.")
        #expect(
            Words.requestTextReason(isSupported: true, isEnabled: false, scenes: noRequests)
                == Words.islandOff)
        #expect(Words.requestText(isOn: false).contains("“Codex asks to run a command”"))
    }

    @Test("The status always has a line")
    func status() {
        #expect(Words.status("", showsControls: true) == "Not active.")
        #expect(Words.status("Active", showsControls: true) == "Active.")
        #expect(
            Words.status("Ended by macOS.", showsControls: false)
                == "Ended by macOS. This build shows the island without buttons.")
    }

    @Test("A drop takes the place of the state below the pointer")
    func drop() throws {
        let order = RafuActivitySceneSettings.default.order
        for kind in order {
            for target in order {
                guard let move = LiveActivityOrderMove(kind, on: target, in: order) else {
                    #expect(kind == target)
                    continue
                }
                var moved = order
                moved.move(fromOffsets: move.source, toOffset: move.destination)
                #expect(moved.firstIndex(of: kind) == order.firstIndex(of: target))
            }
        }
    }
}

/// The pointer shows a result and stores nothing.
@MainActor
struct NotchSettingsPreviewTests {
    @Test("The preview of each row gives the value of a click")
    func preview() {
        let stored = MacTopEdge.Settings()
        func shown(_ row: SettingsRowID, _ value: SettingsPreviewValue) -> MacTopEdge.Settings {
            let preview = SettingsPreviewModel()
            preview.hover(row, value: value, isInside: true)
            #expect(stored == MacTopEdge.Settings())
            return stored.previewed(preview)
        }
        #expect(!shown(.companion, .flag(false)).companion)
        #expect(shown(.companionPosition, .choice("menuBar")).position == .menuBar)
        #expect(!shown(.mascot, .flag(false)).mascot)
        #expect(shown(.mascotYarn, .choice("dipDyed")).yarn == .dipDyed)
        #expect(!shown(.openOnHover, .flag(false)).opensOnHover)
        #expect(shown(.floatingPill, .flag(true)).floatingPill)
        for section in NotchSection.settingsRows {
            #expect(shown(section.settingsRow, .flag(false)).sections[section] == false)
        }
        #expect(!shown(.nowPlayingAnyApp, .flag(false)).nowPlayingAnyApp)
        #expect(!shown(.approvalPeek, .flag(false)).approvalPeek)
        #expect(
            shown(
                .terminalAttention, .choice(TerminalAttentionSurface.notification.rawValue)
            ).attention == .notification)
        #expect(shown(.liveActivity, .flag(true)).liveActivity.isEnabled)
        #expect(!shown(.liveActivityRequestText, .flag(false)).liveActivity.showsRequestText)
        var scenes = RafuActivitySceneSettings.default
        scenes.moveUp(.usage)
        scenes.setOn(false, for: .request)
        let choice = LiveActivityScenesChoice(scenes).rawValue
        #expect(shown(.liveActivityOrder, .choice(choice)).liveActivity.scenes == scenes)
    }

    /// A taller picture would push the rows away from the pointer, and the
    /// preview would switch on and off.
    @Test("The picture has one height in each part, on each Mac, with and without a fact")
    func height() {
        var on = MacTopEdge.Settings()
        on.liveActivity.isEnabled = true
        on.floatingPill = true
        for width in [560.0, 698] {
            for thisMac in [NotchCompanionSurface.notch, .island, .pill] {
                var heights: Set<CGFloat> = []
                for settings in [MacTopEdge.Settings(), on] {
                    for moment in MacTopEdge.Moment.allCases {
                        let picture = MacTopEdgePicture(
                            settings: settings, thisMac: thisMac,
                            example: .constant(.init(moment: moment)))
                        heights.insert(
                            NSHostingView(rootView: picture.frame(width: width)).fittingSize.height)
                    }
                }
                #expect(heights.count == 1, "\(width) \(thisMac): \(heights)")
            }
        }
    }

    @Test("The Live Activity list stores a move and a switch only on a change")
    func order() throws {
        let name = TestDefaultsSuite.name("notch-settings-order")
        defer { TestDefaultsSuite.remove(name) }
        let defaults = try #require(UserDefaults(suiteName: name))
        let model = LiveActivitySettingsModel(defaults: defaults, isSupported: true)
        _ = model.pictured(showsControls: true)
        #expect(defaults.data(forKey: RafuActivitySceneSettings.storageKey) == nil)
        model.edit { $0.moveUp(.usage) }
        #expect(model.order == [.request, .meeting, .usage, .agents])
        #expect(
            RafuActivitySceneSettings.decode(
                defaults.data(forKey: RafuActivitySceneSettings.storageKey)) == model.scenes)
        LiveActivitySettingsModel(defaults: defaults, isSupported: false)
            .edit { $0.setOn(false, for: .usage) }
        model.reload()
        #expect(model.isOn(.usage))
    }
}
