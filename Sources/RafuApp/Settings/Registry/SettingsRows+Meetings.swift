/// The rows of Settings ▸ Meetings.
nonisolated enum SettingsRowsMeetings {
    static let all: [SettingsRowInfo] = [
        SettingsRowInfo(
            id: .textEngine,
            title: "Text engine",
            oldPlace: "Meetings › Engines",
            page: .meetings,
            section: "Engines",
            details:
                "WhisperKit makes the text after Stop. Live text comes from Nemotron English or Apple speech. All engines run on this Mac.",
            standard: "WhisperKit large-v3",
            keywords: "transcription speech whisperkit nemotron apple"),
        SettingsRowInfo(
            id: .speakerEngine,
            title: "Speaker engine",
            oldPlace: "Meetings › Engines",
            page: .meetings,
            section: "Engines",
            standard: "Nemotron 3",
            keywords: "diarization speakers"),
        SettingsRowInfo(
            id: .meetingModels,
            title: "Models",
            oldTitle:
                "Nemotron English, WhisperKit large-v3, Nemotron 3 speakers, SpeakerKit speakers: Download / Cancel / Remove, licence link",
            oldPlace: "Meetings › Models",
            page: .meetings,
            section: "Models",
            leavesThisMac: "A download from the model host. Nothing of yours is sent.",
            keywords: "download whisperkit nemotron speakerkit"),
        SettingsRowInfo(
            id: .meetingMicrophone,
            title: "Microphone",
            oldTitle: "Microphone picker + refresh",
            oldPlace: "Meetings › Microphone",
            page: .meetings,
            section: "Recording",
            standard: "Automatic",
            keywords: "input device headset"),
        SettingsRowInfo(
            id: .keepAudio,
            title: "Keep audio",
            oldPlace: "Meetings › Keep audio",
            page: .meetings,
            section: "Recording",
            details: "Rafu needs the audio to make the text again with another engine.",
            standard: "Until I delete",
            keywords: "delete recording retention"),
        SettingsRowInfo(
            id: .meetingSummary,
            title: "Write a title and summary after each meeting",
            oldPlace: "Meetings › Summary",
            page: .meetings,
            section: "What leaves this Mac",
            leavesThisMac:
                "The transcript and the speaker names go to the provider of the chosen agent.",
            cost: .agentPlan("Uses the plan of that agent."),
            details:
                "Rafu starts Claude Code or Codex with no visible terminal for this one run: the agent that you used last in a meeting, or the first that is ready. The summary block names the agent. Before Rafu trusts an agent, it checks it with a fixed text and no meeting text. The audio is never sent.",
            standard: "On",
            keywords: "agent privacy"),
        SettingsRowInfo(
            id: .agentsReadMeetings,
            title: "Allow agents to read your meetings",
            oldPlace: "Meetings › Agents",
            page: .meetings,
            section: "What leaves this Mac",
            leavesThisMac: "What an agent reads goes to the provider of that agent.",
            details:
                "They use the tools of Rafu. An agent sends what it reads to its own provider.",
            standard: "Off",
            keywords: "privacy"),
        SettingsRowInfo(
            id: .voiceReadsMeetings,
            title: "Allow Voice to read your meetings",
            oldPlace: "Meetings › Voice",
            page: .meetings,
            section: "What leaves this Mac",
            leavesThisMac: "Meeting titles and transcript text go to the voice service (OpenAI).",
            details:
                "Voice can also put a question in the Ask box of the meeting. It starts no agent.",
            standard: "Off",
            keywords: "privacy openai"),
        SettingsRowInfo(
            id: .meetingDiagnostics,
            title: "Diagnostics for a bug report",
            oldTitle: "Export Meeting Diagnostics…",
            oldPlace: "Meetings › Diagnostics",
            page: .meetings,
            section: "Help",
            isAdvanced: true,
            details:
                "No transcript, no audio. Nothing is sent: you save the file and send it by hand.",
            keywords: "log export"),
    ]
}
