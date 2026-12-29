import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The picture must say what the app does, for each combination.
@Suite("Settings: the picture of the small Ensemble")
struct SmallEnsemblePictureTests {
    private static let modes = CanvasAgentControlMode.allCases
    private static let host = "cdn.example.org"

    private func picture(
        _ scene: SmallEnsembleScene, _ control: CanvasAgentControlMode = .ask,
        _ settings: SmallEnsembleSettings = SmallEnsembleSettings()
    ) -> SmallEnsembleDescription {
        SmallEnsembleDescription(
            SmallEnsembleExample(scene: scene, control: control), settings: settings)
    }

    private func outcome(_ decision: CanvasAgentDecision) -> SmallEnsembleDescription.Outcome {
        switch decision {
        case .allow: .done
        case .ask: .asksUser
        case .deny(let reason): .refused(reason)
        }
    }

    // MARK: The same answer as the policy

    @Test("A note: the picture has the decision of Agent control", arguments: modes)
    func note(control: CanvasAgentControlMode) {
        let risk = CanvasAgentToolCall(tool: .noteCreate).risk
        let shown = picture(.note, control)
        #expect(shown.outcome == outcome(CanvasAgentPolicy.decide(mode: control, risk: risk)))
        switch control {
        case .off: #expect(shown.rafu.contains("Off") && shown.card == .empty)
        case .ask: #expect(shown.rafu.contains("waits for you") && shown.card == .request)
        case .allow: #expect(shown.rafu.contains("at once") && shown.card == .note)
        }
    }

    @Test(
        "Full access: Off refuses, and Ask and Allow both ask",
        arguments: modes, [false, true])
    func fullAccess(control: CanvasAgentControlMode, isOn: Bool) throws {
        var call = CanvasAgentToolCall(tool: .terminalCreate)
        call.access = CanvasAgentFullAccess.fullAccess
        #expect(call.grantsFullAccess, "the call of the picture is a real full access call")
        let decision = CanvasAgentFullAccess.decide(mode: control, switchIsOn: isOn)
        let shown = picture(.fullAccess, control, SmallEnsembleSettings(allowsFullAccess: isOn))
        #expect(shown.outcome == outcome(decision))
        #expect(shown.outcome != .done, "Rafu always asks")
        if case .deny(let reason) = decision {
            #expect(shown.rafu.hasPrefix("Rafu refuses: "))
            #expect(
                shown.rafu.contains("Agent control is Off")
                    == (reason == CanvasAgentPolicy.offMessage))
            #expect(shown.user == "Nothing starts." && shown.card == .empty)
        } else {
            #expect(shown.rafu.contains("also in Allow"))
            #expect(shown.user.contains("no approval prompts and no sandbox"))
            #expect(shown.user.contains(CanvasAgentFullAccess.badgeText))
            #expect(shown.card == .fullAccess)
        }
        #expect(shown.fact.contains("keeps it when it resumes"))
    }

    @Test(
        "The Claude Code question: only Allow with the switch on", arguments: modes, [false, true])
    func channel(control: CanvasAgentControlMode, isOn: Bool) {
        let answers = CanvasChannelPrompt.mayConfirm(
            mode: control, settingOn: isOn, launchedByRafu: true)
        let shown = picture(.channel, control, SmallEnsembleSettings(answersChannel: isOn))
        #expect(shown.outcome == (answers ? .done : .leftToUser))
        #expect(shown.card == .terminal(.claudeCode, isAnswered: answers))
        #expect(shown.rafu.contains("presses Return") == answers)
        #expect(shown.rafu.contains("not set to Allow") == (!answers && isOn))
    }

    @Test(
        "The Antigravity question: the board, and the Agent Terminal tab that has no Agent control",
        arguments: modes, [false, true])
    func trust(control: CanvasAgentControlMode, isOn: Bool) {
        func answers(_ mode: CanvasAgentControlMode?) -> Bool {
            AntigravityTrustPrompt.mayConfirm(
                settingOn: isOn, launchedByRafu: true, boardMode: mode)
        }
        let shown = picture(.trust, control, SmallEnsembleSettings(trustsAntigravity: isOn))
        #expect(shown.outcome == (answers(control) ? .done : .leftToUser))
        #expect(shown.card == .terminal(.antigravity, isAnswered: answers(control)))
        #expect(shown.user.contains("hooks, MCP servers and plugins") == answers(control))
        // Not safer than it is: with the switch on, a tab is always answered.
        #expect(shown.fact.contains("Rafu always answers it") == answers(nil))
        #expect(answers(nil) == isOn)
    }

    @Test(
        "Web images: the picture has the decision for the host of the sample",
        arguments: CanvasRemoteImageMode.allCases, [false, true])
    func image(mode: CanvasRemoteImageMode, isTrusted: Bool) {
        let trusted = isTrusted ? [HostPattern(kind: .wildcard, base: "example.org")] : []
        let decision = RemoteImageDecision.evaluate(
            host: Self.host, mode: mode, patterns: trusted, ensemble: CanvasID(),
            ensembleConsented: false)
        #expect(
            RemoteImageFetchPolicy.classify(SmallEnsembleDescription.sampleImage)
                == .allowed(host: Self.host))
        for control in Self.modes {
            let shown = picture(
                .image, control, SmallEnsembleSettings(images: mode, trustedHosts: trusted))
            #expect(shown.control == nil, "Agent control has no effect on images")
            switch decision {
            case .deny(let reason):
                #expect(shown.outcome == .refused(reason) && shown.card == .placeholder)
                #expect(shown.fact.contains("No request leaves"))
            case .ask:
                #expect(shown.outcome == .asksUser && shown.card == .imageQuestion)
                #expect(
                    shown.user.contains("each public https host"), "the yes is not for one host")
            case .allow:
                #expect(shown.outcome == .done && shown.card == .imageLoaded)
                #expect(shown.fact.contains("leaves the Mac"))
                #expect(
                    shown.user.contains("Each public https host") == (mode == .always),
                    "a trusted host does not hide what Always allow does")
            }
        }
    }

    @Test("The words for VoiceOver hold each part, and no word of the inside of the app")
    func result() {
        for shown in SmallEnsembleDescription.all {
            for part in [shown.asked, shown.rafu, shown.user, shown.fact] {
                #expect(!part.isEmpty && shown.result.contains(part))
            }
            #expect(!shown.result.localizedCaseInsensitiveContains("canvas"))
            #expect(!shown.result.localizedCaseInsensitiveContains("conductor"))
        }
        #expect(picture(.note, .allow).result.hasPrefix("This Ensemble is set to Allow."))
        #expect(Set(SmallEnsembleDescription.all).count == SmallEnsembleDescription.all.count)
    }

    // MARK: Which part shows

    @Test(
        "The row under the pointer shows its part, and a click in the picture stays until a change")
    func part() {
        typealias Example = SmallEnsembleExample
        let pick = Example.Pick(example: Example(scene: .note, control: .off), changeSerial: 2)
        func shown(
            _ pick: Example.Pick?, hovered: SettingsRowID? = nil, last: SettingsRowID? = nil,
            serial: Int = 2
        ) -> Example {
            Example.shown(pick: pick, hovered: hovered, shownRow: last, changeSerial: serial)
        }
        #expect(shown(nil) == Example(scene: .note, control: .ask))
        #expect(shown(nil, last: .fullAccess) == Example(scene: .fullAccess, control: .allow))
        #expect(shown(pick, last: .fullAccess) == pick.example)
        #expect(shown(pick, hovered: .channelPrompt) == Example(scene: .channel, control: .allow))
        #expect(
            shown(pick, last: .antigravityTrust, serial: 3)
                == Example(scene: .trust, control: .allow))
        #expect(shown(nil, last: .webImages).scene == .image)
        #expect(shown(nil, last: .haptics) == Example())
    }

    @Test("The pointer changes the picture only; the click then shows the result")
    @MainActor
    func hover() throws {
        let suite = TestDefaultsSuite.name("small-ensemble")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(false, forKey: CanvasFullAccessPreference.key)
        let before = defaults.dictionaryRepresentation() as NSDictionary
        func stored() -> SmallEnsembleSettings {
            SmallEnsembleSettings(
                answersChannel: CanvasChannelPromptPreference.isOn(defaults),
                trustsAntigravity: AntigravityFolderTrustPreference.isOn(defaults),
                allowsFullAccess: CanvasFullAccessPreference.isOn(defaults),
                images: CanvasRemoteImagePreference.mode(defaults))
        }
        #expect(stored() == SmallEnsembleSettings(), "the standard values of a new Rafu")

        let preview = SettingsPreviewModel()
        preview.hover(.fullAccess, value: .flag(true), isInside: true)
        #expect(stored().previewed(by: preview).allowsFullAccess)
        #expect(
            picture(.fullAccess, .allow, stored().previewed(by: preview)).outcome == .asksUser)
        preview.hover(.webImages, value: .choice("always"), isInside: true)
        #expect(stored().previewed(by: preview).images == .always)
        #expect(!stored().previewed(by: preview).allowsFullAccess, "one value at a time")
        preview.leave(.webImages)
        #expect(stored().previewed(by: preview) == stored())
        #expect(defaults.dictionaryRepresentation() as NSDictionary == before)

        defaults.set(true, forKey: CanvasFullAccessPreference.key)
        preview.changed(.fullAccess)
        #expect(
            picture(.fullAccess, .allow, stored().previewed(by: preview)).outcome == .asksUser,
            "the result, not the way back")
        #expect(stored().previewed(by: nil) == stored())
    }
}
