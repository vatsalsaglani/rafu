import RafuCore

/// The rows of Settings ▸ Voice.
nonisolated enum SettingsRowsVoice {
    static let all: [SettingsRowInfo] = [
        SettingsRowInfo(
            id: .voiceEngine,
            title: "Voice engine",
            oldPlace: "",
            page: .voice,
            section: "Engine",
            leavesThisMac:
                "With GPT-Live, the sound of your voice. With speech on this Mac, only text: the words of each request, and the board facts for the answer.",
            applies: "Next voice session",
            details:
                "Speech on this Mac: Rafu hears you on this Mac and speaks with a voice of this Mac. No sound leaves the Mac. When you go on after a short pause, Rafu asks again, so the first words can go to OpenAI two times. This engine knows only English and needs macOS 26. Rafu never changes the engine by itself.",
            standard: "GPT-Live",
            keywords:
                "local offline voice apple speech recognition private sound microphone gpt-live openai cheaper",
            isNew: true),
        SettingsRowInfo(
            id: .localHearing,
            title: "Recognition",
            oldPlace: "",
            page: .voice,
            section: "Engine",
            applies: "Next voice session",
            details:
                "What changes your speech into text with the engine of this Mac. No sound leaves the Mac. Automatic is Nemotron English when it is installed, and Apple speech until then. Nemotron English runs in a helper only while a voice session is open. While it loads, or when it fails, Apple speech listens, and no word is lost. Meetings uses the same files, and you remove them in Settings ▸ Meetings.",
            standard: "Automatic",
            keywords:
                "nemotron apple speech recognition hear listen microphone accent names model download local",
            isNew: true),
        SettingsRowInfo(
            id: .speechFiles,
            title: "Speech for English",
            oldPlace: "",
            page: .voice,
            section: "Engine",
            details:
                "The speech recognition of macOS, for the engine with speech on this Mac. Meetings uses the same files. Rafu downloads them only when you click.",
            keywords: "download files model local offline voice apple speech recognition install",
            isNew: true),
        SettingsRowInfo(
            id: .pushToTalk,
            title: "Push to talk",
            oldPlace: "Voice › Talking to Rafu",
            page: .voice,
            section: "Talk to Rafu",
            details:
                "Rafu checks in after 45 seconds of silence, pauses at 60, and closes the session after 90. When Rafu cannot take the keys in other apps, they work while Rafu is in front. With GPT-Live, your speech goes to OpenAI while a voice session is open. With speech on this Mac, only the words of each request go. Rafu writes a spoken message for an agent in the message field. Text that you type there does not go to OpenAI.",
            keywords: "shortcut hotkey keys"),
        SettingsRowInfo(
            id: .speakUpdates,
            title: "Speak when an agent finishes or needs you",
            oldPlace: "Voice › Agent Updates",
            page: .voice,
            section: "Talk to Rafu",
            leavesThisMac:
                "The first sentence of the reply goes to OpenAI: with GPT-Live to say it, and with speech on this Mac together with your next request.",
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
            cost: .money(
                "GPT-Live: about $0.05 for each minute. Speech on this Mac: only the text of each request. You pay OpenAI with your key."
            ),
            details:
                "One limit for the two engines together. The GPT-Live models that Rafu knows cost about $0.05 for each minute of open session. Rafu counts each model with this price, so the cost of another model can be different. With speech on this Mac, a request that you stop is not in Rafu's number, so the bill of OpenAI can be a little higher. At the limit, Rafu starts no new session. It never stops a session that runs.",
            standard: "$5, from $1 to $50",
            keywords: "money dollars budget spend tokens"),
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
                "The model that hears you and speaks. The price of about $0.05 for each minute is for GPT-Live 1.2, 1.1 and 1, the models that Rafu knows. Rafu gets the list of models from OpenAI at most once a day, when a voice session starts, or when you press the refresh button. The request sends your OpenAI key and no other data. After the button, macOS can ask you to permit the use of the key. GPT-Live 1.2: OpenAI says that it follows instructions better and hears better with noise or with more than one speaker. GPT-Live 1.1: OpenAI says that it writes your words more accurately and keeps one voice and accent. GPT-Live 1: the first model. OpenAI stops it on June 1, 2027. If OpenAI refuses a model, Rafu tells you and does not change the model.",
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
            keywords: "speaker sound hear play listen sample"),
        SettingsRowInfo(
            id: .macVoice,
            title: "Voice of this Mac",
            oldPlace: "",
            page: .voice,
            section: "Voice and microphone",
            applies: "Next voice session",
            standard: "The standard English voice of macOS",
            keywords:
                "apple voice system local offline speaker sound hear play listen sample mira zoe clara nina asha leo marcus adrian finn kabir",
            isNew: true),
        SettingsRowInfo(
            id: .naturalVoice,
            title: "Natural voice",
            oldPlace: "",
            page: .voice,
            section: "Voice and microphone",
            applies: "Next voice session",
            details:
                "Supertonic 3 makes the voice on this Mac, in a helper that runs only while a voice session is open or a sample plays. Rafu downloads the files from huggingface.co only after you agree to the licence. While the voice loads, or when it fails, the standard voice of macOS speaks. The voice is AI-generated.",
            standard: "Not installed",
            keywords:
                "supertonic neural human ai voice download model local offline licence remove mira",
            isNew: true),
        SettingsRowInfo(
            id: .soundEffects,
            title: "Sound effects",
            oldPlace: "",
            page: .voice,
            section: "Voice and microphone",
            applies: "Next voice session",
            details:
                "Only with a natural voice. The text model decides when: at most one in an answer, and most answers have none. Each sound is a short recording in Rafu that the voice model made. The sample of a voice has no effect.",
            standard: "On",
            keywords: "laugh sigh breath breathe emotion natural voice supertonic",
            isNew: true),
        SettingsRowInfo(
            id: .stopByVoice,
            title: "Stop when I speak",
            oldPlace: "",
            page: .voice,
            section: "Voice and microphone",
            details:
                "It needs the echo removal of macOS, so that Rafu does not stop at its own voice. When echo removal does not run, only the key and a click stop Rafu. Rafu stops after it understands a word, so a cough or a key does not stop it.",
            standard: "Off",
            keywords: "interrupt barge in talk over echo microphone local offline voice",
            isNew: true),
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
