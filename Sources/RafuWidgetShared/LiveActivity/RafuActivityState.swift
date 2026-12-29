import Foundation

/// The content state of Rafu's one Live Activity: what the app pushes to
/// macOS and what the extension draws. The extension reads no file for the
/// activity; this value is all it has.
///
/// Privacy: the value leaves Rafu's memory (macOS keeps it in
/// `liveactivitiesd` and `chronod`). It holds no email, handle, path,
/// token, key, document text, diff, plan text, agent message text, meeting
/// title or transcript text, and no question text beyond the one line below.
/// The only free text is agent names, terminal titles (at most 40
/// characters), the user's name beside the mascot (at most 2 characters,
/// `RafuActivityWordmark.sanitized`) and, when the user's "Show the request text" setting is on,
/// one line of a request (at most 120 characters, control characters
/// removed). For a question set that line is the first question's header and
/// text ("Next work · What should I work on next?"), cut to at most 120
/// display cells; with the setting off the state holds only the question
/// count. See `RafuActivityPresentation`.
///
/// Size: ActivityKit allows about 4 KB for the attributes and the state
/// together. The tests keep the worst case (every field at its limit, every
/// character 4 bytes of UTF-8) below 3,000 bytes; the two row types that
/// repeat four times use short coding keys for that.
public struct RafuActivityState: Codable, Hashable, Sendable {
    /// The state the activity shows.
    public var scene: RafuActivityScene.Kind
    /// Sent whenever usage data exists and the usage state is on, also in
    /// other scenes (the compact bars). `nil` when the user turned usage off.
    public var usage: UsagePart?
    /// The request on screen, or `nil`.
    public var request: RequestPart?
    public var meeting: MeetingPart?
    public var runs: RunsPart?
    /// The usage page: 0 is Rings, 1... is the Focus page of each agent
    /// (`RafuActivityPresentation.usagePage(for:)`).
    public var page: Int
    /// `false` in a build that cannot run the buttons (no Team ID or no
    /// App Intents metadata): the view shows no button of any kind.
    public var showsControls: Bool
    /// The name beside the mascot (`RafuActivityWordmark`), or `nil` for no
    /// name (the default). A state from a build without this field decodes
    /// with `nil`.
    public var wordmark: String?
    public var writtenAt: Date

    public init(
        scene: RafuActivityScene.Kind, usage: UsagePart? = nil, request: RequestPart? = nil,
        meeting: MeetingPart? = nil, runs: RunsPart? = nil, page: Int = 0,
        showsControls: Bool = false, wordmark: String? = nil, writtenAt: Date
    ) {
        self.scene = scene
        self.usage = usage
        self.request = request
        self.meeting = meeting
        self.runs = runs
        self.page = page
        self.showsControls = showsControls
        self.wordmark = wordmark
        self.writtenAt = writtenAt
    }

    /// The quiet face that keeps the activity alive.
    public static func idle(writtenAt: Date, showsControls: Bool = false) -> RafuActivityState {
        RafuActivityState(scene: .idle, showsControls: showsControls, writtenAt: writtenAt)
    }

    /// Which of the four states have content in this value, for the resolver.
    public var inputs: RafuActivitySceneInputs {
        RafuActivitySceneInputs(request: request, meeting: meeting, runs: runs, usage: usage)
    }

    /// The number of usage pages: Rings, then one Focus page for each agent.
    /// 1 when there is no usage.
    public var pageCount: Int { 1 + (usage?.agents.count ?? 0) }

    /// The same state with `page` moved by `step`, wrapping at both ends.
    public func steppingPage(by step: Int) -> RafuActivityState {
        var copy = self
        let count = pageCount
        copy.page = ((page + step) % count + count) % count
        return copy
    }
}

// MARK: - Usage

extension RafuActivityState {
    /// Usage of at most `maxAgents` agents: percentages and reset dates only.
    public struct UsagePart: Codable, Hashable, Sendable {
        public static let maxAgents = 4

        public var agents: [Agent]
        /// The user's display mode is "remaining": the text shows what is
        /// left. The stored percentages are always the used percent.
        public var showsRemaining: Bool

        public init(agents: [Agent], showsRemaining: Bool = false) {
            self.agents = Array(agents.prefix(Self.maxAgents))
            self.showsRemaining = showsRemaining
        }

        /// `true` when at least one agent has a percentage.
        public var hasContent: Bool {
            agents.contains { $0.session != nil || $0.weekly != nil }
        }

        public struct Agent: Codable, Hashable, Sendable {
            /// The usage provider id (`"claude"`, `"codex"`), or
            /// `"<provider>.<8 characters>"` for an agent profile row.
            public var id: String
            /// `"Claude"`, or `"Codex · Personal"` for a profile row; at most
            /// `RafuActivityPresentation.nameLimit` characters.
            public var name: String
            /// Used percent of the 5-hour session window, 0...100.
            public var session: Int?
            /// Used percent of the weekly window, 0...100.
            public var weekly: Int?
            public var sessionReset: Date?
            public var weeklyReset: Date?
            public var stale: Bool

            public init(
                id: String, name: String, session: Int?, weekly: Int?, sessionReset: Date? = nil,
                weeklyReset: Date? = nil, stale: Bool = false
            ) {
                self.id = id
                self.name = name
                self.session = session
                self.weekly = weekly
                self.sessionReset = sessionReset
                self.weeklyReset = weeklyReset
                self.stale = stale
            }

            /// The higher of the two percentages, for the warning level.
            public var highest: Int? {
                [session, weekly].compactMap { $0 }.max()
            }

            // Short keys: this type repeats four times in a state that must
            // stay well below ActivityKit's 4 KB limit.
            private enum CodingKeys: String, CodingKey {
                case id = "i"
                case name = "n"
                case session = "s"
                case weekly = "w"
                case sessionReset = "sr"
                case weeklyReset = "wr"
                case stale = "x"
            }
        }

        /// The usage part of the widget snapshot, or `nil` when it has no
        /// agent with a session or weekly percentage, or when it is demo data
        /// (`isSample`; the island never shows sample numbers).
        ///
        /// Rows: providers with a percentage, through the snapshot's own
        /// `rows(forSlots:)` choice (the most constrained accounts when the
        /// Mac has agent profiles). Session window: 300 minutes or label
        /// `"5h"`. Weekly window: 10,080 minutes or label `"7d"` (the first
        /// one). A provider with neither uses its first window as the
        /// session. `stale`: the provider says so, or it was observed more
        /// than `UsagePace.maximumObservationAge` before `now`.
        public static func make(snapshot: WidgetUsageSnapshot, now: Date) -> UsagePart? {
            guard !snapshot.isSample else { return nil }
            var withPercent = snapshot
            withPercent.providers = snapshot.providers.filter { provider in
                provider.windows.contains { $0.usedPercent.isFinite }
            }
            let agents = withPercent.rows(forSlots: maxAgents).compactMap { provider in
                agent(from: provider, now: now)
            }
            let part = UsagePart(
                agents: agents, showsRemaining: snapshot.resolvedDisplayMode == .remaining)
            return part.hasContent ? part : nil
        }

        private static func agent(
            from provider: WidgetUsageSnapshot.Provider, now: Date
        ) -> Agent? {
            let windows = provider.windows.filter { $0.usedPercent.isFinite }
            var session = windows.first { $0.windowMinutes == 300 || $0.label == "5h" }
            let weekly = windows.first { $0.windowMinutes == 10_080 || $0.label == "7d" }
            if session == nil, weekly == nil { session = windows.first }
            guard session != nil || weekly != nil else { return nil }
            let stale =
                provider.isStale
                || now.timeIntervalSince(provider.observedAt) > UsagePace.maximumObservationAge
            return Agent(
                id: provider.id,
                name: RafuActivityPresentation.oneLine(
                    provider.title, limit: RafuActivityPresentation.nameLimit
                ).text,
                session: session.map { percent($0.usedPercent) },
                weekly: weekly.map { percent($0.usedPercent) },
                sessionReset: session?.resetsAt, weeklyReset: weekly?.resetsAt, stale: stale)
        }

        private static func percent(_ value: Double) -> Int {
            Int(min(max(value, 0), 100).rounded())
        }
    }
}

// MARK: - Request

extension RafuActivityState {
    /// The one request on screen. Build it with
    /// `RafuActivityPresentation.requestPart(_:slot:showsText:sending:)`, which
    /// applies the safety rules; do not set `offersAllow` by hand.
    public struct RequestPart: Codable, Hashable, Sendable {
        /// Three slots: each answer has one intent type for each slot
        /// (`RafuActivityIntentNames`).
        public static let slotCount = 3

        /// What the request asks for. Only `command`, `fileChange`,
        /// `permissions` and `toolCall` can get answer buttons; `questions`
        /// (a question set) shows "Answer" and `needsYou` (a plan, a notice)
        /// shows "Open Rafu". Both only open Rafu; the island never answers
        /// them.
        public enum Kind: String, Codable, Hashable, Sendable {
            case command
            case fileChange
            case permissions
            case toolCall
            case questions
            case needsYou

            public var canHaveButtons: Bool {
                switch self {
                case .command, .fileChange, .permissions, .toolCall: true
                case .questions, .needsYou: false
                }
            }
        }

        /// 0...2. A tap answers only when its slot is the slot on screen.
        public var slot: Int
        /// The terminal agent id (`"claudeCode"`, `"codex"`, `"grokBuild"`).
        public var agentID: String
        /// At most `RafuActivityPresentation.titleLimit` characters.
        public var terminalTitle: String
        public var kind: Kind
        /// One line, at most `RafuActivityPresentation.summaryLimit`
        /// characters. `nil` when "Show the request text" is off.
        public var summary: String?
        /// The island may show Deny.
        public var offersDeny: Bool
        /// The island may show Allow: the summary is the whole request.
        public var offersAllow: Bool
        /// The island may show Allow for session (only with `offersAllow`).
        public var offersSession: Bool
        /// The user answered; the card shows "Sending" until the agent closes
        /// the request.
        public var sending: Bool
        /// The number of questions of a `questions` request, 1...; `nil` for
        /// every other kind. Sent also with "Show the request text" off.
        public var questionCount: Int?

        public init(
            slot: Int, agentID: String, terminalTitle: String, kind: Kind, summary: String?,
            offersDeny: Bool, offersAllow: Bool, offersSession: Bool, sending: Bool = false,
            questionCount: Int? = nil
        ) {
            self.slot = slot
            self.agentID = agentID
            self.terminalTitle = terminalTitle
            self.kind = kind
            self.summary = summary
            self.offersDeny = offersDeny
            self.offersAllow = offersAllow
            self.offersSession = offersSession
            self.sending = sending
            self.questionCount = questionCount
        }

        // `questionCount` has a short key, like the repeated row types; the
        // other names stay as they were.
        private enum CodingKeys: String, CodingKey {
            case slot, agentID, terminalTitle, kind, summary, offersDeny, offersAllow
            case offersSession, sending
            case questionCount = "qn"
        }

        /// The slot of the next request shown after one in `slot`:
        /// 0, 1, 2, 0, ...
        public static func nextSlot(after slot: Int) -> Int {
            ((slot + 1) % slotCount + slotCount) % slotCount
        }
    }
}

// MARK: - Meeting

extension RafuActivityState {
    /// The meeting recorder. No title and no transcript text.
    public struct MeetingPart: Codable, Hashable, Sendable {
        /// When the running timer started (now minus the recorded time), or
        /// `nil` when nothing records.
        public var started: Date?
        public var paused: Bool
        /// The recorded seconds while paused (a fixed time on the card).
        public var pausedElapsed: Int
        /// A summary was written in the last 60 seconds.
        public var summaryReady: Bool

        public init(
            started: Date?, paused: Bool = false, pausedElapsed: Int = 0,
            summaryReady: Bool = false
        ) {
            self.started = started
            self.paused = paused
            self.pausedElapsed = pausedElapsed
            self.summaryReady = summaryReady
        }

        public var isRecording: Bool { started != nil }

        public var hasContent: Bool { isRecording || summaryReady }
    }
}

// MARK: - Agent runs

extension RafuActivityState {
    /// The agents in Rafu terminals. Fixed state words only: no folder, no
    /// file name, no agent message.
    public struct RunsPart: Codable, Hashable, Sendable {
        public static let maxRows = 4

        public enum Phase: String, Codable, Hashable, Sendable {
            case working
            /// The turn is over and a part of the work goes on.
            case background
            case waiting
            case done
        }

        public struct Row: Codable, Hashable, Sendable {
            public var agentID: String
            /// At most `RafuActivityPresentation.titleLimit` characters.
            public var terminalTitle: String
            public var phase: Phase
            /// When the phase started.
            public var since: Date

            public init(agentID: String, terminalTitle: String, phase: Phase, since: Date) {
                self.agentID = agentID
                self.terminalTitle = terminalTitle
                self.phase = phase
                self.since = since
            }

            // Short keys: this type repeats four times (see `UsagePart.Agent`).
            private enum CodingKeys: String, CodingKey {
                case agentID = "a"
                case terminalTitle = "t"
                case phase = "p"
                case since = "d"
            }
        }

        public var rows: [Row]
        /// The agent id of a run that finished in the last 60 seconds.
        public var finished: String?

        public init(rows: [Row], finished: String? = nil) {
            self.rows = Array(rows.prefix(Self.maxRows))
            self.finished = finished
        }

        public var workingCount: Int { rows.count { $0.phase == .working } }

        public var backgroundCount: Int { rows.count { $0.phase == .background } }

        public var hasContent: Bool {
            workingCount > 0 || backgroundCount > 0 || finished != nil
        }
    }
}
