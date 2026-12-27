import Foundation

/// An answer the island can give to a request. "Remember" answers stay in
/// Rafu.
public enum RafuActivityRequestAnswer: String, CaseIterable, Codable, Hashable, Sendable {
    case allow
    case allowForSession
    case deny
}

/// What one island button asks the app to do. An App Intent cannot carry a
/// parameter on macOS (the spike: an `Int` parameter arrived `nil`), so each
/// action is its own intent type (`RafuActivityIntentNames`), and a request
/// answer names the slot of the card it was drawn on.
public enum RafuActivityIntentAction: Hashable, Sendable {
    case answer(RafuActivityRequestAnswer, slot: Int)
    case pauseMeeting
    case resumeMeeting
    case stopMeeting
    /// Show one usage page: 0 is the rings of all agents, 1 ... 4 the
    /// focus page of one agent.
    case showPage(Int)

    /// The usage pages that have an intent: the rings page and one page for
    /// each agent (`RafuActivityState.UsagePart.maxAgents`).
    public static let pageCount = 1 + RafuActivityState.UsagePart.maxAgents

    /// Every action that has an intent type: 3 answers x 3 slots, 3 meeting
    /// actions, 5 page tabs.
    public static let all: [RafuActivityIntentAction] =
        RafuActivityRequestAnswer.allCases.flatMap { answer in
            (0..<RafuActivityState.RequestPart.slotCount).map { .answer(answer, slot: $0) }
        } + [.pauseMeeting, .resumeMeeting, .stopMeeting]
        + (0..<pageCount).map { .showPage($0) }

    /// The Swift type name of the intent for this action. The app and the
    /// extension each declare a type with exactly this name; the build
    /// compares the two metadata files.
    public var intentTypeName: String {
        switch self {
        case .answer(let answer, let slot):
            let word =
                switch answer {
                case .allow: "Allow"
                case .allowForSession: "AllowSession"
                case .deny: "Deny"
                }
            return "Rafu\(word)\(slot)Intent"
        case .pauseMeeting: return "RafuPauseMeetingIntent"
        case .resumeMeeting: return "RafuResumeMeetingIntent"
        case .stopMeeting: return "RafuStopMeetingIntent"
        case .showPage(let page): return "RafuShowPage\(page)Intent"
        }
    }

    /// The intent's title (`static let title`). Not shown in Shortcuts:
    /// every intent is `isDiscoverable = false`.
    public var title: String {
        switch self {
        case .answer(.allow, _): "Allow"
        case .answer(.allowForSession, _): "Allow for session"
        case .answer(.deny, _): "Deny"
        case .pauseMeeting: "Pause recording"
        case .resumeMeeting: "Resume recording"
        case .stopMeeting: "Stop recording"
        case .showPage: "Show page"
        }
    }
}

/// The intent type names, as one list, for the build's metadata comparison
/// and for tests.
public enum RafuActivityIntentNames {
    /// 17 names: `RafuAllow0Intent` ... `RafuDeny2Intent`, the three meeting
    /// intents and `RafuShowPage0Intent` ... `RafuShowPage4Intent`.
    public static let all: [String] = RafuActivityIntentAction.all.map(\.intentTypeName)

    /// The action of an intent type name, or `nil` for an unknown name.
    public static func action(forIntentTypeName name: String) -> RafuActivityIntentAction? {
        RafuActivityIntentAction.all.first { $0.intentTypeName == name }
    }
}

/// The PNG files that the build puts in `RafuWidgets.appex/Contents/Resources`:
/// it copies the pictures of the yarn mascot, and draws the others from the
/// vendored SVG files. WidgetKit shows an SVG drawn
/// through `NSImage` as a grey placeholder, so the view draws these as a
/// `CGImage`.
public enum RafuActivityArt {
    public static let fileExtension = "png"
    /// Pixel size of each file (drawn at scale 2).
    public static let pixelSize = 96

    public static let mascotIdle = "rafu-idle-still"
    public static let mascotWorking = "rafu-working-still"
    public static let mascotNeedsYou = "rafu-needs-you-still"
    public static let mascotReplyReady = "rafu-reply-ready-still"
    /// The app icon seam in the expanded footer.
    public static let iconSeam = "rafu-icon-seam"

    /// From `Resources/Mascot/<name>.svg`, in colour.
    public static let mascotFiles = [mascotIdle, mascotWorking, mascotNeedsYou, mascotReplyReady]

    /// The ball of yarn for each mascot file, from
    /// `Resources/Mascot/Stills/<name>.png`. The extension cannot use the
    /// renderer of the app, so the app's renderer drew them in the colours of
    /// Indigo (`LiveActivityYarnStillTests`). The SVG art is what shows with
    /// Increase Contrast, or when a picture is missing.
    public static func yarnFile(forMascot file: String) -> String? {
        switch file {
        case mascotIdle: "rafu-yarn-idle"
        case mascotWorking: "rafu-yarn-working"
        case mascotNeedsYou: "rafu-yarn-needs-you"
        case mascotReplyReady: "rafu-yarn-reply-ready"
        default: nil
        }
    }

    public static let yarnFiles = mascotFiles.compactMap(yarnFile(forMascot:))

    /// The mascot files to try, the best one first.
    public static func mascotChoices(for file: String, increasedContrast: Bool) -> [String] {
        ((increasedContrast ? nil : yarnFile(forMascot: file)).map { [$0] } ?? []) + [file]
    }

    /// From `Resources/FileIcons/<name>.svg`, drawn white (template).
    public static let agentMarkFiles = [
        "agent-claude-code", "agent-codex", "agent-grok", "agent-antigravity",
    ]

    /// Every file name, without the extension.
    public static let allFiles = mascotFiles + yarnFiles + [iconSeam] + agentMarkFiles

    /// The mark file of a front-line agent, or `nil` (the view then draws
    /// `fallbackLetter`). Takes a terminal agent id (`"claudeCode"`,
    /// `"grokBuild"`) or a usage provider id (`"claude"`), also a profile row
    /// id (`"codex.1a2b3c4d"`).
    public static func markFile(forAgentID id: String) -> String? {
        switch RafuActivityPresentation.baseAgentID(id) {
        case "claudeCode", "claude": "agent-claude-code"
        case "codex": "agent-codex"
        case "grokBuild", "grok": "agent-grok"
        case "antigravity", "agy": "agent-antigravity"
        default: nil
        }
    }

    /// The first letter of the agent's name, upper case.
    public static func fallbackLetter(forAgentID id: String) -> String {
        RafuActivityPresentation.agentName(forID: id).first.map { String($0).uppercased() } ?? "?"
    }

    /// The mascot face for a state: needs-you for a request, reply-ready for
    /// a finished run or a ready summary, working while recording or while
    /// an agent works, idle otherwise.
    public static func mascotFile(for state: RafuActivityState) -> String {
        switch state.scene {
        case .request: return mascotNeedsYou
        case .meeting:
            return state.meeting?.isRecording == true ? mascotWorking : mascotReplyReady
        case .agents:
            return state.runs?.finished != nil ? mascotReplyReady : mascotWorking
        case .usage, .idle: return mascotIdle
        }
    }
}
