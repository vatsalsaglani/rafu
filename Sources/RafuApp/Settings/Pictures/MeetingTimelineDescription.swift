import Foundation
import RafuCore

/// What happens during a meeting, after Stop and later: which engine works,
/// what stays on this Mac and what an agent gets. The engines come from the
/// plan that the recorder and the processing use.
nonisolated struct MeetingTimelineDescription: Hashable, Sendable {
    struct Settings: Hashable, Sendable {
        var textEngine = MeetingTextEngineID.whisperKit
        var speakerEngine = MeetingSpeakerEngineID.nemotron3
        /// The engines that are ready now.
        var readyText: Set<MeetingTextEngineID> = [.appleSpeech]
        var readySpeakers: Set<MeetingSpeakerEngineID> = []
        var microphone = "Microphone"
        var retention = MeetingAudioRetention.defaultValue
        var writesSummary = true
        var agentsRead = false
        var voiceReads = false
    }

    enum Row: CaseIterable, Sendable {
        case text, speakers, audio, leaves

        var title: String {
            switch self {
            case .text: "Text"
            case .speakers: "Speakers"
            case .audio: "Audio"
            case .leaves: "Leaves this Mac"
            }
        }
    }

    enum Moment: CaseIterable, Sendable {
        case recording, stopped, later

        var title: String {
            switch self {
            case .recording: "While you record"
            case .stopped: "After Stop"
            case .later: "Later"
            }
        }
    }

    struct Cell: Hashable, Sendable {
        enum Tone: Sendable { case quiet, active, leaves }

        var title: String?
        var lines: [String] = []
        /// The names that show in the transcript.
        var speakers: [String] = []
        var tone = Tone.quiet
    }

    let settings: Settings
    private let plan: MeetingProcessingPlan
    private let live: MeetingTextEngineID

    init(_ settings: Settings) {
        self.settings = settings
        let text = Dictionary(
            uniqueKeysWithValues: settings.readyText.map { ($0, MeetingEngineAvailability.ready) })
        plan = MeetingProcessingPlan.make(
            preferences: MeetingSpeechPreferences(
                textEngine: settings.textEngine, speakerEngine: settings.speakerEngine),
            textAvailability: text,
            speakerAvailability: Dictionary(
                uniqueKeysWithValues: settings.readySpeakers.map {
                    ($0, MeetingEngineAvailability.ready)
                }))
        live = resolvedLiveTextEngine(preference: settings.textEngine, availability: text)
    }

    func cell(_ row: Row, _ moment: Moment) -> Cell {
        switch (row, moment) {
        case (.text, .recording):
            Cell(
                title: MeetingsSettingsPresentation.textEngineName(live), lines: ["live text"],
                tone: .active)
        case (.text, .stopped):
            Cell(
                title: MeetingsSettingsPresentation.textEngineName(plan.textEngine),
                lines: [
                    plan.textEngine == live ? "the same engine, all the text" : "the final text"
                ],
                tone: .active)
        case (.text, .later): Cell(lines: ["stays until you delete the meeting"])
        case (.speakers, .recording): Cell(speakers: Self.names([.me, .them]))
        case (.speakers, .stopped):
            if let engine = plan.speakerEngine {
                Cell(
                    title: MeetingsSettingsPresentation.speakerEngineName(engine),
                    speakers: Self.names([.me, .speaker(1), .speaker(2)]), tone: .active)
            } else {
                Cell(title: "No speaker model", speakers: Self.names([.me, .them]))
            }
        case (.speakers, .later): Cell(lines: ["stay with the text"])
        case (.audio, .recording): Cell(lines: ["\(settings.microphone) and the call"])
        case (.audio, .stopped): Cell(lines: ["kept on this Mac"])
        case (.audio, .later):
            if let days = settings.retention.days {
                Cell(title: "deleted after \(days) days", tone: .active)
            } else {
                Cell(lines: ["stays until you delete the meeting"])
            }
        case (.leaves, .recording): Cell(lines: ["nothing"])
        case (.leaves, .stopped):
            settings.writesSummary
                ? Cell(
                    title: "Title and summary",
                    lines: ["text and speaker names → \(Self.agents)"], tone: .leaves)
                : Cell(lines: ["nothing"])
        case (.leaves, .later):
            Cell(
                lines: ["You ask: its text → your agent"]
                    + (settings.agentsRead ? ["An agent reads → its provider"] : [])
                    + (settings.voiceReads ? ["Voice reads → OpenAI"] : []),
                tone: settings.agentsRead || settings.voiceReads ? .leaves : .quiet)
        }
    }

    /// "Claude Code (Anthropic) or Codex (OpenAI)"
    static let agents = MeetingAgentCLI.allCases
        .map { "\($0.displayName) (\($0.providerName))" }.formatted(.list(type: .or))

    private static func names(_ labels: [MeetingSpeakerLabel]) -> [String] {
        labels.map(MeetingSpeakerNames.defaultName)
    }

    var fact: String {
        (settings.retention.days == nil
            ? ""
            : "Without the audio, Rafu cannot make the text again. ")
            + "All engines run on this Mac. The audio is never sent."
    }

    /// The words of the drawing.
    var result: String {
        Moment.allCases.map { moment in
            let rows = Row.allCases.map { row in
                let cell = cell(row, moment)
                let words = [cell.title].compactMap { $0 } + cell.lines + cell.speakers
                return "\(row.title): \(words.joined(separator: ", "))"
            }
            return "\(moment.title). \(rows.joined(separator: ". "))."
        }.joined(separator: " ") + " " + fact
    }

    /// The results of each row that shows a preview, with the same engines.
    var alternatives: [MeetingTimelineDescription] {
        MeetingAudioRetention.allCases.flatMap { retention in
            [true, false].flatMap { summary in
                [true, false].flatMap { agents in
                    [true, false].map { voice in
                        var settings = settings
                        settings.retention = retention
                        settings.writesSummary = summary
                        settings.agentsRead = agents
                        settings.voiceReads = voice
                        return MeetingTimelineDescription(settings)
                    }
                }
            }
        }
    }

    /// The line of the picture that shows the effect of a setting.
    static func row(of setting: SettingsRowID?) -> Row? {
        switch setting {
        case .textEngine, .meetingModels: .text
        case .speakerEngine: .speakers
        case .meetingMicrophone, .keepAudio: .audio
        case .meetingSummary, .agentsReadMeetings, .voiceReadsMeetings: .leaves
        default: nil
        }
    }
}
