import Foundation
import RafuWidgetShared
import Testing

@testable import RafuApp

// The Live Activity Settings section's model: every change is written to an
// isolated `UserDefaults` suite, the list logic is the shared
// `RafuActivitySceneSettings`, and an unsupported macOS disables everything.

@MainActor
struct LiveActivitySettingsModelTests {
    private func withModel(
        isSupported: Bool = true,
        _ body: (LiveActivitySettingsModel, UserDefaults, String) throws -> Void
    ) rethrows {
        let name = TestDefaultsSuite.name("LiveActivitySettingsModelTests")
        defer { TestDefaultsSuite.remove(name) }
        let defaults = UserDefaults(suiteName: name)!
        try body(
            LiveActivitySettingsModel(defaults: defaults, isSupported: isSupported), defaults,
            name)
    }

    @Test func defaultsAreOffAllStatesOnRequestTextOn() {
        withModel { model, _, _ in
            #expect(!model.isEnabled)
            #expect(model.showsRequestText)
            #expect(model.scenes == .default)
            #expect(model.order == [.request, .meeting, .agents, .usage])
            #expect(model.selection == nil)
            #expect(model.nameStyle == .off)
            #expect(model.customName.isEmpty)
        }
    }

    @Test func nameStyleAndCustomNamePersistSanitized() {
        withModel { model, defaults, name in
            model.setNameStyle(.custom)
            model.setCustomName("  Rafu\n")
            #expect(model.customName == "Ra")
            #expect(defaults.string(forKey: "liveActivity.name.style") == "custom")
            #expect(defaults.string(forKey: "liveActivity.name.custom") == "Ra")
            let again = LiveActivitySettingsModel(
                defaults: UserDefaults(suiteName: name)!, isSupported: true)
            #expect(again.nameStyle == .custom)
            #expect(again.customName == "Ra")
            model.setNameStyle(.japanese)
            #expect(defaults.string(forKey: "liveActivity.name.style") == "japanese")
        }
    }

    @Test func storedCustomNameIsSanitizedOnRead() {
        withModel { _, defaults, name in
            defaults.set("abc\u{202E}", forKey: RafuActivityWordmark.customKey)
            defaults.set("no-such-style", forKey: RafuActivityWordmark.styleKey)
            let model = LiveActivitySettingsModel(
                defaults: UserDefaults(suiteName: name)!, isSupported: true)
            #expect(model.customName == "ab")
            #expect(model.nameStyle == .off)
        }
    }

    @Test func keysAreStable() {
        #expect(LiveActivitySettingsKeys.enabled == "liveActivity.enabled")
        #expect(LiveActivitySettingsKeys.showsRequestText == "liveActivity.showsRequestText")
        #expect(RafuActivitySceneSettings.storageKey == "liveActivity.scenes")
    }

    @Test func masterSwitchAndRequestTextPersist() {
        withModel { model, defaults, name in
            model.setEnabled(true)
            model.setShowsRequestText(false)
            #expect(defaults.bool(forKey: "liveActivity.enabled"))
            #expect(defaults.object(forKey: "liveActivity.showsRequestText") as? Bool == false)
            let again = LiveActivitySettingsModel(
                defaults: UserDefaults(suiteName: name)!, isSupported: true)
            #expect(again.isEnabled)
            #expect(!again.showsRequestText)
        }
    }

    @Test func toggleAndMovePersistAndRoundTrip() {
        withModel { model, defaults, name in
            model.setOn(false, for: .meeting)
            model.move(fromOffsets: IndexSet(integer: 3), toOffset: 0)
            #expect(model.order == [.usage, .request, .meeting, .agents])
            #expect(!model.isOn(.meeting))
            let stored = RafuActivitySceneSettings.decode(
                defaults.data(forKey: RafuActivitySceneSettings.storageKey))
            #expect(stored == model.scenes)
            let again = LiveActivitySettingsModel(
                defaults: UserDefaults(suiteName: name)!, isSupported: true)
            #expect(again.order == [.usage, .request, .meeting, .agents])
            #expect(!again.isOn(.meeting))
        }
    }

    @Test func storedValueIsNormalisedOnRead() throws {
        withModel { _, defaults, name in
            let raw = Data(
                #"{"order":["usage","usage","idle","agents"],"off":["idle","agents"]}"#.utf8)
            defaults.set(raw, forKey: RafuActivitySceneSettings.storageKey)
            let model = LiveActivitySettingsModel(
                defaults: UserDefaults(suiteName: name)!, isSupported: true)
            #expect(model.order == [.request, .meeting, .usage, .agents])
            #expect(model.scenes.off == [.agents])
        }
    }

    @Test func garbageStoredValueReadsAsDefault() {
        withModel { _, defaults, name in
            defaults.set(Data("not json".utf8), forKey: RafuActivitySceneSettings.storageKey)
            let model = LiveActivitySettingsModel(
                defaults: UserDefaults(suiteName: name)!, isSupported: true)
            #expect(model.scenes == .default)
        }
    }

    @Test func selectionMovesAndButtonsDisableAtTheEnds() {
        withModel { model, _, _ in
            #expect(!model.canMoveSelectionUp)
            #expect(!model.canMoveSelectionDown)
            model.moveSelectionUp()
            #expect(model.scenes == .default)

            model.selection = .request
            #expect(!model.canMoveSelectionUp)
            #expect(model.canMoveSelectionDown)
            model.moveSelectionDown()
            #expect(model.order == [.meeting, .request, .agents, .usage])
            #expect(model.canMoveSelectionUp)

            model.selection = .usage
            #expect(model.canMoveSelectionUp)
            #expect(!model.canMoveSelectionDown)
            model.moveSelectionDown()
            #expect(model.order == [.meeting, .request, .agents, .usage])
            model.moveSelectionUp()
            #expect(model.order == [.meeting, .request, .usage, .agents])
            #expect(model.selection == .usage)
        }
    }

    @Test func requestTextControlFollowsRequests() {
        withModel { model, _, _ in
            #expect(model.requestTextControlIsEnabled)
            model.setOn(false, for: .request)
            #expect(!model.requestTextControlIsEnabled)
            model.setOn(true, for: .request)
            #expect(model.requestTextControlIsEnabled)
        }
    }

    @Test func rowLabelIsTheSpokenLabel() {
        withModel { model, _, _ in
            #expect(model.rowLabel(for: .request) == "Agent requests, on, 1 of 4")
            model.setOn(false, for: .usage)
            #expect(model.rowLabel(for: .usage) == "Usage, off, 4 of 4")
        }
    }

    @Test func unsupportedSystemChangesNothing() {
        withModel(isSupported: false) { model, defaults, _ in
            model.selection = .request
            model.setEnabled(true)
            model.setShowsRequestText(false)
            model.setOn(false, for: .agents)
            model.move(fromOffsets: IndexSet(integer: 0), toOffset: 4)
            model.moveSelectionDown()
            model.setNameStyle(.gujarati)
            model.setCustomName("ab")
            #expect(model.nameStyle == .off)
            #expect(model.customName.isEmpty)
            #expect(defaults.object(forKey: RafuActivityWordmark.styleKey) == nil)
            #expect(defaults.object(forKey: RafuActivityWordmark.customKey) == nil)
            #expect(!model.isEnabled)
            #expect(model.showsRequestText)
            #expect(model.scenes == .default)
            #expect(!model.canMoveSelectionDown)
            #expect(!model.requestTextControlIsEnabled)
            #expect(defaults.object(forKey: "liveActivity.enabled") == nil)
            #expect(defaults.data(forKey: RafuActivitySceneSettings.storageKey) == nil)
        }
    }

    @Test func reloadReadsValuesWrittenElsewhere() {
        withModel { model, defaults, _ in
            defaults.set(true, forKey: LiveActivitySettingsKeys.enabled)
            model.reload()
            #expect(model.isEnabled)
        }
    }

    @Test func defaultStatusProviderDoesNothing() {
        let status = NoLiveActivityStatus()
        #expect(status.statusText.isEmpty)
        #expect(!status.canStartAgain)
        #expect(status.showsControls)
        status.startAgain()
    }

    @Test func unavailableTextIsTheSpecifiedSentence() {
        #expect(LiveActivitySettingsModel.unavailableText == "Needs macOS 27.3 or later.")
    }
}
