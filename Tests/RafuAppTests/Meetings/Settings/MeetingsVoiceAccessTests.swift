import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The switch "Allow Voice to read your meetings" (`meetings.voiceAccess`).
@MainActor
@Suite("Meetings settings: Voice access")
struct MeetingsVoiceAccessTests {
    private func suite() -> String {
        "rafu.tests.meetings.voice-access.\(UUID().uuidString)"
    }

    private func removeSuite(_ name: String) {
        UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
    }

    @Test("The default is off, and an unknown stored value is off")
    func defaultIsOff() {
        let name = suite()
        defer { removeSuite(name) }
        #expect(MeetingVoiceAccess.defaultValue == .off)
        let reader = UserDefaultsMeetingPreferences(suiteName: name)
        #expect(reader.voiceAccess() == .off)
        UserDefaults(suiteName: name)?.set("maybe", forKey: MeetingPreferenceKeys.voiceAccess)
        #expect(reader.voiceAccess() == .off)
        let model = MeetingsSettingsModel(
            installer: nil, deviceLister: FakeDeviceLister(), suiteName: name)
        #expect(model.voiceAccessOn == false)
    }

    @Test("The two switches are independent and each writes its own key")
    func switchesAreIndependent() {
        let name = suite()
        defer { removeSuite(name) }
        let model = MeetingsSettingsModel(
            installer: nil, deviceLister: FakeDeviceLister(), suiteName: name)
        let reader = UserDefaultsMeetingPreferences(suiteName: name)
        let defaults = UserDefaults(suiteName: name)

        model.voiceAccessOn = true
        #expect(reader.voiceAccess() == .on)
        #expect(reader.agentAccess() == .off)
        #expect(defaults?.string(forKey: MeetingPreferenceKeys.voiceAccess) == "on")
        #expect(defaults?.string(forKey: MeetingPreferenceKeys.agentAccess) == nil)
        #expect(MeetingPreferenceKeys.voiceAccess == "meetings.voiceAccess")

        model.agentAccessOn = true
        model.voiceAccessOn = false
        #expect(reader.voiceAccess() == .off)
        #expect(reader.agentAccess() == .on)

        // A second model reads what the first wrote.
        let second = MeetingsSettingsModel(
            installer: nil, deviceLister: FakeDeviceLister(), suiteName: name)
        #expect(second.voiceAccessOn == false)
        #expect(second.agentAccessOn == true)
    }

    @Test("The switch text says that titles and transcript text go to the voice service")
    func switchText() {
        let row = SettingsRowID.voiceReadsMeetings
        #expect(row.title == "Allow Voice to read your meetings")
        #expect(
            row.info.leavesThisMac
                == "Meeting titles and transcript text go to the voice service (OpenAI).")
    }
}
