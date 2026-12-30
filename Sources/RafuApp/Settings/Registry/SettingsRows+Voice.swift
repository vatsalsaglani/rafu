import RafuCore

/// The rows of Settings ▸ Voice.
nonisolated enum SettingsRowsVoice {
    /// True until the default changes, which needs a real session of the newer
    /// model.
    private static let onlyModelTried =
        VoiceLiveModel.default == .live1
        ? "Until now, Rafu tried only GPT-Live 1 with a real session. " : ""

    static let all: [SettingsRowInfo] = [
        SettingsRowInfo(
            id: .pushToTalk,
            title: "Push to talk",
            oldPlace: "Voice › Talking to Rafu",
            page: .voice,
            section: "Talk to Rafu",
            details:
                "Rafu checks in after 45 seconds of silence, pauses at 60, and closes the session after 90. When Rafu cannot take the keys in other apps, they work while Rafu is in front. While a voice session is open, your speech goes to OpenAI. Rafu writes a spoken message for an agent in the message field. Text that you type there does not go to OpenAI.",
            keywords: "shortcut hotkey keys"),
        SettingsRowInfo(
            id: .speakUpdates,
            title: "Speak when an agent finishes or needs you",
            oldPlace: "Voice › Agent Updates",
            page: .voice,
            section: "Talk to Rafu",
            leavesThisMac: "The first sentence of the reply goes to OpenAI, to say it.",
            details:
                "Only while a voice session is open, and for Claude Code or Codex in the Ensemble that shows. Rafu reads the first sentence of the reply of the agent, with secrets removed.",
            standard: "On",
            keywords: "agent updates"),
        SettingsRowInfo(
            id: .shareTerminalOutput,
            title: "Share terminal output in Allow mode",
            oldPlace: "Voice › (Share terminal output)",
            page: .voice,
            section: "Talk to Rafu",
            leavesThisMac: "Up to 40 visible lines of each terminal go to OpenAI.",
            details:
                "Up to 40 visible lines of each terminal, with secrets removed. Ask and Off never share terminal output.",
            standard: "On",
            keywords: "privacy lines"),
        SettingsRowInfo(
            id: .keepOrb,
            title: "Show the orb when voice is off",
            oldTitle: "Keep Rafu on the canvas when voice is off",
            oldPlace: "Voice › Talking to Rafu",
            page: .voice,
            section: "Talk to Rafu",
            standard: "Off",
            keywords: "companion"),
        SettingsRowInfo(
            id: .monthlyLimit,
            title: "Monthly limit",
            oldTitle: "Monthly cap: $…",
            oldPlace: "Voice › Cost",
            page: .voice,
            section: "Cost",
            cost: .money("About $0.05 for each minute, paid to OpenAI with your key."),
            details:
                "The models that Rafu knows cost about $0.05 for each minute of open session. Rafu counts each model with this price, so the cost of another model can be different. At the limit, Rafu starts no new session. It never stops a session that runs.",
            standard: "$5, from $1 to $50",
            keywords: "money dollars budget spend"),
        SettingsRowInfo(
            id: .monthlyCost,
            title: "This month",
            oldPlace: "Voice › Cost",
            page: .voice,
            section: "Cost",
            keywords: "money dollars spend"),
        SettingsRowInfo(
            id: .liveModel,
            title: "Live model",
            oldPlace: "",
            page: .voice,
            section: "Voice and microphone",
            applies: "Next voice session",
            details:
                "The model that hears you and speaks. The price of about $0.05 for each minute is for GPT-Live 1.2, 1.1 and 1, the models that Rafu knows. Rafu gets the list of models from OpenAI at most once a day, when a voice session starts, or when you press the refresh button. The request sends your OpenAI key and no other data. After the button, macOS can ask you to permit the use of the key. GPT-Live 1.2: OpenAI says that it follows instructions better and hears better with noise or with more than one speaker. GPT-Live 1.1: OpenAI says that it writes your words more accurately and keeps one voice and accent. GPT-Live 1: the first model. OpenAI stops it on June 1, 2027. \(onlyModelTried)If OpenAI refuses a model, Rafu tells you and does not change the model.",
            standard: VoiceLiveModel.default.title,
            keywords: "gpt live gpt-live openai model speech 1.2 1.1 refresh list",
            isNew: true),
        SettingsRowInfo(
            id: .voice,
            title: "Voice",
            oldPlace: "Voice › Model and Voice",
            page: .voice,
            section: "Voice and microphone",
            applies: "Next voice session",
            standard: "Marin",
            keywords: "speaker sound"),
        SettingsRowInfo(
            id: .voiceMicrophone,
            title: "Microphone",
            oldTitle: "Access / Allow Microphone… / Open System Settings",
            oldPlace: "Voice › Microphone",
            page: .voice,
            section: "Voice and microphone",
            keywords: "permission input"),
        SettingsRowInfo(
            id: .backendModel,
            title: "Backend model",
            oldPlace: "Voice › Model and Voice",
            page: .voice,
            section: "Voice and microphone",
            isAdvanced: true,
            cost: .money("A larger model can cost more at OpenAI."),
            standard: "GPT-6.1 Terra",
            keywords: "gpt"),
        SettingsRowInfo(
            id: .personalization,
            title: "Personalization",
            oldTitle: "Personalization / View / Reset…",
            oldPlace: "Voice › Personalization",
            page: .voice,
            section: "Voice and microphone",
            isAdvanced: true,
            details:
                "Never audio or transcripts. Rafu stores it on this Mac only. Learning arrives in a later version. View shows the profile. Reset deletes it and cannot be undone.",
            standard: "Off",
            keywords: "profile"),
        SettingsRowInfo(
            id: .debugTranscript,
            title: "Keep a debug transcript",
            oldTitle: "Keep a debug transcript / Show in Finder",
            oldPlace: "Voice › Debugging",
            page: .voice,
            section: "Voice and microphone",
            isAdvanced: true,
            applies: "Next voice session",
            details:
                "The files are in the Voice folder in the logs of Rafu. They can hold text from your notes and terminals, what you say to Rafu, and what Rafu says about a meeting. Rafu never writes meeting tool data, the key or audio. Rafu keeps the newest 20 files.",
            standard: "Off",
            keywords: "log"),
    ]
}
