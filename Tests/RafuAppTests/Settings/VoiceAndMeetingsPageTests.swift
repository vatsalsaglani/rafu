import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

@Suite("Settings: the Voice page")
struct VoiceSettingsPageTests {
    private typealias Words = VoiceSettingsPresentation

    @Test("Each row has one sentence for each state")
    func sentences() {
        #expect(Words.pushToTalk(isGlobal: true).hasPrefix("Hold to talk, in any app."))
        #expect(
            Words.pushToTalk(isGlobal: false).hasPrefix("Hold to talk, while Rafu is in front."))
        #expect(
            Words.speakUpdates(true, hasConnectedAgent: true)
                == "One short sentence. Rafu waits while you talk.")
        #expect(
            Words.speakUpdates(true, hasConnectedAgent: false)
                .contains("Without its activity hooks, Rafu cannot tell when an agent is done."))
        #expect(!Words.speakUpdates(false, hasConnectedAgent: false).contains("hooks"))
        #expect(
            Words.shareTerminalOutput(true)
                == "40 lines of each terminal, only in an Ensemble set to Allow.")
        #expect(Words.shareTerminalOutput(false) == "Voice cannot see what a terminal shows.")
        #expect(Words.keepOrb(true) == "Small and still, in a corner of each window.")
        #expect(Words.keepOrb(false) == "It shows only while a voice session is open.")
        #expect(Words.monthlyLimit(5) == "About 100 minutes of open session each month.")
        #expect(Words.microphone(.denied) == "Turn it on in System Settings.")
        #expect(Words.microphone(.notAsked).contains("the first time you talk"))
        #expect(Words.microphone(.allowed).contains("only while you talk or record"))
        #expect(Words.personalization(true).contains("on this Mac only"))
        #expect(Words.personalization(false).contains("No effect yet"))
        #expect(Words.debugTranscript(true).contains("in a file on this Mac"))
        #expect(Words.debugTranscript(false) == "Rafu writes no file.")
        #expect(Words.chordConflict.contains("⌃⌥⇧Space (Start Listening)"))
        // An old value outside the range does not break the page.
        #expect(Words.limit(0) == 1 && Words.limit(400) == 50 && Words.limit(7) == 7)
    }

    @Test("The live model: one sentence for each, and a warning only when it applies")
    func liveModel() {
        #expect(
            Words.liveModel(.live12)
                == "Better with instructions, noise and more than one speaker.")
        #expect(Words.liveModel(.live11) == "More accurate words. One steady voice and accent.")
        #expect(Words.liveModel(.live1) == "The first model. OpenAI stops it on June 1, 2027.")

        let refusal = VoiceRefusal(model: .live12, voice: .marin, code: "forbidden")
        func warnings(
            _ saved: String, _ voice: VoiceVoice = .marin, _ refusal: VoiceRefusal? = nil,
            listed: [VoiceLiveModel]? = nil
        ) -> [String] {
            Words.liveModelWarnings(saved: saved, voice: voice, refusal: refusal, listed: listed)
        }
        #expect(warnings("gpt-live-1.2").isEmpty)
        #expect(
            warnings("gpt-live-1.2", .marin, refusal) == [
                "OpenAI refused the last voice session with GPT-Live 1.2 and the voice Marin (forbidden). Select another model or voice. Rafu did not change the model."
            ])
        #expect(warnings("gpt-live-1.1", .marin, refusal).isEmpty)
        #expect(warnings("gpt-live-1.2", .cedar, refusal).isEmpty)
        #expect(
            warnings("gpt-live-x") == [
                "This version of Rafu does not know the saved model “gpt-live-x”. Rafu uses \(VoiceLiveModel.default.title) until you select a model."
            ])
        // A model that OpenAI removed stays selected, with a warning.
        #expect(warnings("gpt-live-1.1", listed: [.live12, .live1]) == [Words.liveModelRemoved])
        #expect(warnings("gpt-live-1.2", listed: [.live12, .live1]).isEmpty)
        #expect(warnings("gpt-live-1.3").isEmpty)
        #expect(
            Words.liveModelRemoved == "OpenAI no longer lists this model. Select another one.")
        let long = VoicePreferences.unknownLiveModelName(
            saved: "a\n" + String(repeating: "b", count: 90))
        #expect(long == "a" + String(repeating: "b", count: 39))
    }

    @Test("A saved voice is used, and an unknown name gives the default")
    func savedVoice() throws {
        let suite = TestDefaultsSuite.name("dev.rafu.voice-voices")
        defer { TestDefaultsSuite.remove(suite) }
        let defaults = try #require(UserDefaults(suiteName: suite))
        let preferences = VoicePreferences(suiteName: suite)
        #expect(preferences.voice == .default)
        defaults.set("yaz", forKey: VoicePreferences.voiceKey)
        #expect(preferences.voice == .yaz)
        defaults.set("nobody", forKey: VoicePreferences.voiceKey)
        #expect(preferences.voice == .default)
        #expect(Words.voiceSample.contains("AI-generated"))
    }

    @Test("With no saved model the default is GPT-Live 1.2, and a saved one does not change")
    func defaultLiveModel() throws {
        let suite = TestDefaultsSuite.name("dev.rafu.voice-default-model")
        defer { TestDefaultsSuite.remove(suite) }
        let preferences = VoicePreferences(suiteName: suite)
        #expect(preferences.liveModel == .live12)
        #expect(SettingsRowID.liveModel.info.standard == "GPT-Live 1.2")
        try #require(UserDefaults(suiteName: suite)).set(
            "gpt-live-1", forKey: VoicePreferences.liveModelKey)
        #expect(preferences.liveModel == .live1)
    }

    /// The limits and the warnings of the old texts below the settings.
    @Test("The info button still has each limit")
    func limits() {
        func details(_ row: SettingsRowID, has parts: [String]) {
            let info = row.info
            let text = [info.details, info.leavesThisMac, info.cost?.text]
                .compactMap { $0 }.joined(separator: " ")
            for part in parts { #expect(text.contains(part), "\(row): \(part)") }
        }
        details(.pushToTalk, has: ["45 seconds of silence", "pauses at 60", "after 90"])
        details(
            .speakUpdates,
            has: [
                "Only while a voice session is open", "Claude Code or Codex", "that shows",
                "first sentence", "secrets removed", "OpenAI",
            ])
        details(
            .shareTerminalOutput,
            has: ["40 visible lines", "secrets removed", "Ask and Off never share"])
        details(.monthlyLimit, has: ["$0.05", "starts no new session", "never stops a session"])
        details(
            .liveModel,
            has: [
                "$0.05", "June 1, 2027", "does not change the model", "the models that Rafu knows",
                "no other data", "at most once a day",
            ])
        details(.monthlyLimit, has: ["models that Rafu knows", "can be different"])
        #expect(VoicePathDescription.open.contains("check for new models sends only the key"))
        #expect(SettingsRowID.liveModel.info.standard == VoiceLiveModel.default.title)
        details(
            .personalization,
            has: ["Never audio or transcripts", "on this Mac only", "later version"])
        details(
            .debugTranscript,
            has: [
                "notes and terminals", "says about a meeting", "never writes meeting tool data",
                "the key or audio", "newest \(VoiceDebugTranscript.keptFiles) files",
            ])
        #expect(!SettingsRowID.shareTerminalOutput.info.isAdvanced)
        #expect(SettingsRowID.shareTerminalOutput.info.marks().contains(.leavesThisMac))
        #expect(SettingsRowID.monthlyLimit.info.marks().contains(.costsMoney))
        #expect(SettingsRowID.keepOrb.title == "Show the orb when voice is off")
        #expect(VoicePreferences.keepsCompanionKey == "voice.companion.keepOnCanvas")
        #expect(VoicePathDescription.key.contains("only to sign in to OpenAI"))
    }

    @Test("The path says what the policies of voice do, in each combination")
    func pathParity() {
        #expect(VoicePathDescription.allSettings.count == 64)
        for settings in VoicePathDescription.allSettings {
            let path = VoicePathDescription(settings)
            let goes = Set(path.lines.filter(\.goes).map(\.kind))
            #expect(goes.isSuperset(of: [.voice, .ensemble]))
            #expect(goes.contains(.reply) == settings.speaksUpdates)
            #expect(goes.contains(.meetings) == settings.readsMeetings)
            #expect(
                goes.contains(.terminals)
                    == VoicePolicy.sharesTerminalTail(
                        mode: .allow, setting: settings.sharesTerminals))
            #expect(path.showsOrbAlways == settings.keepsOrb)
            #expect(path.fact.contains("Nothing leaves this Mac") == !settings.hasKey)
            for line in path.lines { #expect(path.result.contains(line.text)) }
            // Only GPT-Live gets sound.
            let isLocal = settings.engine == .local
            #expect(path.result.contains("The sound stays on this Mac") == isLocal)
            #expect(path.result.contains("Your voice, only while you hold") == !isLocal)
            #expect(VoicePathDescription.facts.contains(path.fact))
        }
        // Only Allow shares, and only 40 lines.
        #expect(VoicePathDescription.terminalModes(true) == [.allow])
        #expect(VoicePathDescription.terminalModes(false).isEmpty)
        let line = VoicePathDescription(.init()).lines.first { $0.kind == .terminals }
        #expect(line?.text == "Up to 40 lines of each terminal, in an Ensemble set to Allow")
        let tail = VoiceOutputScrubber.scrub(lines: (0..<90).map { "line \($0)" })
        #expect(tail.split(separator: "\n").count == 40)
    }

    @Test("The orb shows in idle only with the setting or the timeline")
    func orb() {
        #expect(
            !VoiceCompanionVisibility.isShown(
                isIdle: true, keepsCompanion: false, showsTimeline: false))
        #expect(
            VoiceCompanionVisibility.isShown(
                isIdle: true, keepsCompanion: true, showsTimeline: false))
        #expect(
            VoiceCompanionVisibility.isShown(
                isIdle: true, keepsCompanion: false, showsTimeline: true))
        #expect(
            VoiceCompanionVisibility.isShown(
                isIdle: false, keepsCompanion: false, showsTimeline: false))
        // The message field has the orb.
        #expect(
            !VoiceCompanionVisibility.isShown(
                isIdle: false, keepsCompanion: true, showsTimeline: true, hasField: true))
    }

    @Test("The cost bar follows the meter of voice", arguments: [0.0, 37, 99, 100, 240])
    func cost(minutes: Double) {
        var meter = VoiceCostMeter()
        meter.recordUsage(sessionID: "a", seconds: minutes * 60, month: "2026-12")
        for limit in [1, 5, 50] {
            let cost = VoiceCostDescription(meter: meter, month: "2026-12", limit: limit)
            let allows = meter.allowsNewSession(cap: Double(limit), month: "2026-12")
            #expect(cost.allowsNewSession == allows)
            #expect(cost.fact.contains("The limit is reached") == !allows)
            #expect((cost.share == 1) == !allows)
            #expect(cost.limitMinutes == limit * 20)
            let local = VoiceCostDescription(
                meter: meter, month: "2026-12", limit: limit, engine: .local)
            #expect(local.limitMinutes == nil && local.share == cost.share)
            #expect(!local.result.contains("about"))
        }
        #expect(
            VoiceCostDescription(meter: meter, month: "2026-11", limit: 5).line == "$0.00 (0 min)")
        if minutes == 37 {
            #expect(
                VoiceCostDescription(meter: meter, month: "2026-12", limit: 5).line
                    == "$1.85 (37 min)")
        }
    }

    @Test("The number, the bar and the limit are the sum of minutes and text")
    func costSum() {
        var meter = VoiceCostMeter()
        func cost(_ limit: Int = 5) -> VoiceCostDescription {
            VoiceCostDescription(meter: meter, month: "2026-12", limit: limit, engine: .local)
        }
        meter.recordTokens(sessionID: "b", dollars: 0.004, month: "2026-12")
        #expect(cost().line == "<$0.01 (text)")
        meter.recordTokens(sessionID: "b", dollars: 0.246, month: "2026-12")
        #expect(cost().line == "$0.25 (text)" && cost().share == 0.05)
        meter.recordUsage(sessionID: "a", seconds: 37 * 60, month: "2026-12")
        #expect(cost().line == "$2.10 (37 min + $0.25 text)")
        #expect(abs(cost().share - 0.42) < 0.0001)
        #expect(cost().result.hasPrefix("$2.10 used (37 min + $0.25 text). Limit $5. "))
        // Each part alone is below the limit.
        meter.recordTokens(sessionID: "b", dollars: 1.5, month: "2026-12")
        #expect(cost(3).fact == VoiceCostDescription.reached && cost(3).share == 1)
    }

    @Test("The key check never reads the key")
    func keyCheck() async throws {
        let configuration = AIProviderConfiguration(name: "Test", kind: .openAI)
        let store = OneConfigurationStore(all: [configuration])
        #expect(
            await VoiceKeyResolver.hasOpenAIKey(
                configurations: store, secrets: KeyPresence(ids: [configuration.id])))
        #expect(
            await !VoiceKeyResolver.hasOpenAIKey(
                configurations: store, secrets: KeyPresence(ids: [])))
        #expect(
            await !VoiceKeyResolver.hasOpenAIKey(
                configurations: OneConfigurationStore(all: []), secrets: KeyPresence(ids: [])))
    }

    @Test("The pictures have one height in each state", arguments: [660, 340])
    @MainActor
    func steadyHeight(width: CGFloat) async {
        var heights: Set<CGFloat> = []
        for settings in VoicePathDescription.allSettings {
            heights.insert(
                height(VoicePathDrawing(description: VoicePathDescription(settings)), width))
            await Task.yield()
        }
        #expect(heights.count == 1, "\(heights)")
        var meter = VoiceCostMeter()
        meter.recordUsage(sessionID: "a", seconds: 37 * 60, month: "2026-12")
        let costs = Set(
            [1, 5, 50].map {
                height(VoiceCostPicture(meter: meter, month: "2026-12", limit: $0), width)
            })
        #expect(costs.count == 1, "\(costs)")
        // The rows below do not move when the engine changes.
        let cards = Set(
            VoiceEngineKind.allCases.map {
                height(VoiceEngineCards(engine: $0, isLocalSupported: true) { _ in }, width)
            })
        #expect(cards.count == 1, "\(cards)")
    }
}

@MainActor
private func height(_ view: some View, _ width: CGFloat) -> CGFloat {
    NSHostingView(rootView: view.frame(width: width).rafuTheme(RafuThemeCatalog.indigo))
        .fittingSize.height
}

nonisolated private struct OneConfigurationStore: AIProviderConfigurationStoring {
    let all: [AIProviderConfiguration]
    func load() async throws -> [AIProviderConfiguration] { all }
    func save(_ configurations: [AIProviderConfiguration]) async throws {}
    func selectedConfigurationID() async -> UUID? { nil }
    func setSelectedConfigurationID(_ id: UUID?) async {}
}

/// Knows which keys exist. A read of a key fails the test.
nonisolated private struct KeyPresence: AISecretStoring {
    let ids: Set<UUID>
    func secret(for configurationID: UUID) async throws -> String? {
        Issue.record("The page must not read the key")
        return nil
    }
    func setSecret(_ secret: String, for configurationID: UUID) async throws {}
    func removeSecret(for configurationID: UUID) async throws {}
    func hasSecret(for configurationID: UUID) async -> Bool { ids.contains(configurationID) }
}

@Suite("Settings: the picture of the Meetings page")
struct MeetingTimelinePictureTests {
    private typealias Timeline = MeetingTimelineDescription

    @Test("The engines are those of the plan of the recorder, in each combination")
    func engineParity() {
        let texts = MeetingTextEngineID.allCases
        for engine in texts {
            for mask in 0..<4 {
                var ready: Set<MeetingTextEngineID> = [.appleSpeech]
                if mask & 1 != 0 { ready.insert(.whisperKit) }
                if mask & 2 != 0 { ready.insert(.nemotronEnglish) }
                var settings = Timeline.Settings()
                settings.textEngine = engine
                settings.readyText = ready
                let timeline = Timeline(settings)
                let availability = Dictionary(
                    uniqueKeysWithValues: ready.map { ($0, MeetingEngineAvailability.ready) })
                #expect(
                    timeline.cell(.text, .recording).title
                        == MeetingsSettingsPresentation.textEngineName(
                            resolvedLiveTextEngine(preference: engine, availability: availability)))
                #expect(
                    timeline.cell(.text, .stopped).title
                        == MeetingsSettingsPresentation.textEngineName(
                            resolvedFinalTextEngine(preference: engine, availability: availability))
                )
            }
        }
        for engine in MeetingSpeakerEngineID.allCases {
            for ready: Set<MeetingSpeakerEngineID> in [
                [], [.nemotron3], [.speakerKit], [.nemotron3, .speakerKit],
            ] {
                var settings = Timeline.Settings()
                settings.speakerEngine = engine
                settings.readySpeakers = ready
                let cell = Timeline(settings).cell(.speakers, .stopped)
                let used = resolvedSpeakerEngine(
                    preference: engine,
                    availability: Dictionary(
                        uniqueKeysWithValues: ready.map { ($0, MeetingEngineAvailability.ready) }))
                #expect(
                    cell.title
                        == (used.map(MeetingsSettingsPresentation.speakerEngineName)
                            ?? "No speaker model"))
                #expect(
                    cell.speakers
                        == (used == nil ? ["Me", "Them"] : ["Me", "Speaker 1", "Speaker 2"]))
            }
        }
    }

    @Test("The picture says what leaves this Mac, in each combination")
    func leavesThisMac() {
        let all = Timeline(.init()).alternatives
        #expect(all.count == 24)
        for timeline in all {
            let settings = timeline.settings
            #expect(timeline.cell(.leaves, .recording).lines == ["nothing"])
            let after = timeline.cell(.leaves, .stopped)
            #expect((after.tone == .leaves) == settings.writesSummary)
            if settings.writesSummary {
                #expect(
                    after.lines == [
                        "text and speaker names → Claude Code (Anthropic) or Codex (OpenAI)"
                    ])
            } else {
                #expect(after.lines == ["nothing"])
            }
            // A question of the user sends the text, also with each switch off.
            let later = timeline.cell(.leaves, .later)
            #expect(later.lines.first == "You ask: its text → your agent")
            #expect(later.lines.contains { $0.contains("its provider") } == settings.agentsRead)
            #expect(later.lines.contains { $0.contains("OpenAI") } == settings.voiceReads)
            #expect((later.tone == .leaves) == (settings.agentsRead || settings.voiceReads))
            let days = settings.retention.days
            #expect(
                timeline.cell(.audio, .later).title == days.map { "deleted after \($0) days" })
            #expect(timeline.fact.contains("cannot make the text again") == (days != nil))
            #expect(timeline.fact.hasSuffix("The audio is never sent."))
            #expect(timeline.result.contains(timeline.fact))
        }
    }

    @Test("Each setting of the page marks its line")
    func lines() {
        #expect(Timeline.row(of: .textEngine) == .text)
        #expect(Timeline.row(of: .speakerEngine) == .speakers)
        #expect(Timeline.row(of: .keepAudio) == .audio)
        #expect(Timeline.row(of: .meetingMicrophone) == .audio)
        for row in [SettingsRowID.meetingSummary, .agentsReadMeetings, .voiceReadsMeetings] {
            #expect(Timeline.row(of: row) == .leaves)
        }
        #expect(Timeline.row(of: nil) == nil)
    }

    @Test("The pointer shows the other value and writes nothing")
    @MainActor
    func hoverWritesNothing() throws {
        let suite = TestDefaultsSuite.name("meetings-hover")
        defer { TestDefaultsSuite.remove(suite) }
        let model = MeetingsSettingsModel(
            installer: nil, deviceLister: FakeDeviceLister(), suiteName: suite)
        let stored = model.pictured(writesSummary: true)
        let preview = SettingsPreviewModel()
        for (row, value) in [
            (SettingsRowID.keepAudio, SettingsPreviewValue.choice("days7")),
            (.meetingSummary, .flag(false)), (.agentsReadMeetings, .flag(true)),
            (.voiceReadsMeetings, .flag(true)),
        ] {
            preview.hover(row, value: value, isInside: true)
            #expect(stored.previewed(by: preview) != stored, "\(row)")
            preview.leave(row)
            #expect(stored.previewed(by: preview) == stored)
        }
        #expect(model.pictured(writesSummary: true) == stored)
        #expect(UserDefaults(suiteName: suite)?.persistentDomain(forName: suite)?.isEmpty ?? true)
    }

    @Test("The picture has one height in each state", arguments: [660, 340])
    @MainActor
    func steadyHeight(width: CGFloat) async {
        var heights: Set<CGFloat> = []
        for description in Timeline(.init()).alternatives {
            heights.insert(height(MeetingTimelineDrawing(description: description), width))
            await Task.yield()
        }
        #expect(heights.count == 1, "\(heights)")
    }
}
