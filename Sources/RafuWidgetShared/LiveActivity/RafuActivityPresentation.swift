import Foundation

/// The pure text and layout rules of the Live Activity, shared by the app
/// (the feeds build state with them) and the extension (the views draw with
/// them). No clock and no locale lookups: callers pass `now`.
public enum RafuActivityPresentation {
    /// A request summary: one line, at most 120 characters.
    public static let summaryLimit = 120
    /// A terminal title.
    public static let titleLimit = 40
    /// An agent or usage row name ("Antigravity · Personal" is 22).
    public static let nameLimit = 24
    /// The mark at the end of a cut line.
    public static let ellipsis = "…"

    // MARK: - One line of text

    /// Text made safe for one line in the island.
    public struct Line: Hashable, Sendable {
        public var text: String
        /// `true` when `text` is the whole input: one line, no character
        /// removed, not cut. Only then may a request offer Allow.
        public var isWhole: Bool

        public init(text: String, isWhole: Bool) {
            self.text = text
            self.isWhole = isWhole
        }
    }

    /// The first line of `text`, trimmed, with each tab changed to a space and
    /// every other control or format character (category Cc or Cf, for
    /// example U+0007 or the direction override U+202E) removed, cut to at
    /// most `limit` Unicode scalars (the last one `…` when cut). Counting
    /// scalars, not characters, bounds the bytes: a character with many
    /// combining marks cannot make the state large. A cut never splits a
    /// character.
    public static func oneLine(_ text: String, limit: Int) -> Line {
        let limit = max(limit, 1)
        var isWhole = true
        var clean = String.UnicodeScalarView()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for scalar in trimmed.unicodeScalars {
            if CharacterSet.newlines.contains(scalar) {
                isWhole = false
                break
            }
            if scalar == "\t" {
                clean.append(" ")
                continue
            }
            switch scalar.properties.generalCategory {
            case .control, .format:
                isWhole = false
            default:
                clean.append(scalar)
            }
        }
        let line = String(clean).trimmingCharacters(in: .whitespaces)
        if line.unicodeScalars.count <= limit { return Line(text: line, isWhole: isWhole) }
        var cut = ""
        var count = 0
        for character in line {
            let size = character.unicodeScalars.count
            guard count + size <= limit - 1 else { break }
            cut.append(character)
            count += size
        }
        let shortened = cut.trimmingCharacters(in: .whitespaces) + ellipsis
        return Line(text: shortened, isWhole: false)
    }

    /// A conservative estimate of the width of `text` in monospaced cells,
    /// for the whole-request rule. A character whose scalars are all Latin
    /// (below U+0370) or general punctuation (U+2000...U+206F) counts as 1
    /// cell; every other character (CJK, emoji, other scripts drawn from a
    /// fallback font) counts as 2. Each scalar after the first in a
    /// character adds 1 more. The estimate is never below the real width
    /// of the 11 pt monospaced summary.
    public static func displayWidth(_ text: String) -> Int {
        var width = 0
        for character in text {
            let scalars = character.unicodeScalars
            let isNarrow = scalars.allSatisfy { scalar in
                scalar.value < 0x370 || (0x2000...0x206F).contains(scalar.value)
            }
            width += (isNarrow ? 1 : 2) + max(scalars.count - 1, 0)
        }
        return width
    }

    /// `oneLine(text, limit: cells)`, then cut again until it is at most
    /// `cells` wide by `displayWidth` (the last character `…` when cut). For
    /// text the card must draw on few lines whatever its script: 120 CJK
    /// characters are 240 cells, so they are cut to about 60.
    public static func oneLine(_ text: String, cells: Int) -> Line {
        let cells = max(cells, 1)
        let line = oneLine(text, limit: cells)
        guard displayWidth(line.text) > cells else { return line }
        var cut = ""
        var width = 0
        let budget = cells - displayWidth(ellipsis)
        for character in line.text {
            let size = displayWidth(String(character))
            guard width + size <= budget else { break }
            cut.append(character)
            width += size
        }
        return Line(text: cut.trimmingCharacters(in: .whitespaces) + ellipsis, isWhole: false)
    }

    /// `true` when `line` may give Allow: the whole request, and at most
    /// `summaryLimit` cells wide by `displayWidth`, so the expanded card
    /// (at most about three lines of the 11 pt monospaced font in 344 pt)
    /// always draws all of it.
    public static func isWholeSummary(_ line: Line) -> Bool {
        line.isWhole && !line.text.isEmpty && displayWidth(line.text) <= summaryLimit
    }

    // MARK: - Agents

    /// The provider part of a profile row id: `"codex"` for
    /// `"codex.1a2b3c4d"`.
    public static func baseAgentID(_ id: String) -> String {
        id.split(separator: ".", maxSplits: 1).first.map(String.init) ?? id
    }

    /// The agent's name: `"Claude Code"` for `"claudeCode"`, `"Grok Build"`
    /// for `"grokBuild"`. An unknown id reads as itself, made one line.
    public static func agentName(forID id: String) -> String {
        switch baseAgentID(id) {
        case "claudeCode": "Claude Code"
        case "claude": "Claude"
        case "codex": "Codex"
        case "grokBuild", "grok": "Grok Build"
        case "antigravity", "agy": "Antigravity"
        case "openCode": "OpenCode"
        case "cline": "Cline"
        case "kimi": "Kimi CLI"
        case "geminiCLI": "Gemini CLI"
        default: oneLine(id, limit: nameLimit).text
        }
    }

    /// The short name for the compact island: `"Claude"`, `"Grok"`.
    public static func agentShortName(forID id: String) -> String {
        switch baseAgentID(id) {
        case "claudeCode", "claude": "Claude"
        case "grokBuild", "grok": "Grok"
        case "kimi": "Kimi"
        case "geminiCLI": "Gemini"
        default: agentName(forID: id)
        }
    }

    // MARK: - Scenes and Settings

    /// The name of a state in Settings and in spoken labels.
    public static func sceneTitle(_ kind: RafuActivityScene.Kind) -> String {
        switch kind {
        case .request: "Agent requests"
        case .meeting: "Meeting recording"
        case .agents: "Agent activity"
        case .usage: "Usage"
        case .idle: "Rafu"
        }
    }

    /// The spoken label of a Settings row: "Agent requests, on, 1 of 4".
    /// `position` is 0-based.
    public static func settingsRowLabel(
        kind: RafuActivityScene.Kind, isOn: Bool, position: Int, count: Int
    ) -> String {
        "\(sceneTitle(kind)), \(isOn ? "on" : "off"), \(position + 1) of \(count)"
    }

    // MARK: - Requests

    /// What the app knows about one pending request, before the island's
    /// rules apply. `text` is the request's full text (for example the
    /// command); it never goes into the state whole.
    public struct RequestFacts: Hashable, Sendable {
        public var agentID: String
        public var terminalTitle: String
        public var kind: RafuActivityState.RequestPart.Kind
        public var text: String?
        /// Only the terminal can answer.
        public var terminalOnly: Bool
        public var permitsAccept: Bool
        public var permitsAcceptForSession: Bool
        public var permitsDecline: Bool
        /// The number of questions of a `questions` request.
        public var questionCount: Int?

        public init(
            agentID: String, terminalTitle: String, kind: RafuActivityState.RequestPart.Kind,
            text: String?, terminalOnly: Bool, permitsAccept: Bool,
            permitsAcceptForSession: Bool, permitsDecline: Bool, questionCount: Int? = nil
        ) {
            self.agentID = agentID
            self.terminalTitle = terminalTitle
            self.kind = kind
            self.text = text
            self.terminalOnly = terminalOnly
            self.permitsAccept = permitsAccept
            self.permitsAcceptForSession = permitsAcceptForSession
            self.permitsDecline = permitsDecline
            self.questionCount = questionCount
        }
    }

    /// The request part of the state, with the island's safety rules:
    ///
    /// - Answer buttons only when the request is not terminal-only, its kind
    ///   is command, file change, permissions or tool call, and it permits
    ///   accept or decline.
    /// - Whole-request rule: Allow (and Allow for session) only when
    ///   `showsText` is on and the one-line summary is the whole request.
    ///   Cut, multi-line or altered text gives Deny and "Open Rafu" only.
    ///   A line wider than `summaryLimit` cells (`displayWidth`, for example
    ///   70 CJK characters) is not whole either.
    /// - `showsText` off: no summary in the state, and no Allow.
    /// - `allowsAnswers` off (the slot rule: a different request used this
    ///   slot a short time ago): no answer button, "Open Rafu" only.
    /// - A question set: never an answer button. Its line (the first
    ///   question's header and text) is cut to `summaryLimit` display cells
    ///   (`oneLine(_:cells:)`), and its count is kept also with `showsText`
    ///   off.
    public static func requestPart(
        _ facts: RequestFacts, slot: Int, showsText: Bool, sending: Bool = false,
        allowsAnswers: Bool = true
    ) -> RafuActivityState.RequestPart {
        let count = RafuActivityState.RequestPart.slotCount
        let answerable =
            allowsAnswers && !facts.terminalOnly && facts.kind.canHaveButtons
            && (facts.permitsAccept || facts.permitsDecline)
        let isQuestions = facts.kind == .questions
        let line =
            isQuestions
            ? oneLine(facts.text ?? "", cells: summaryLimit)
            : oneLine(facts.text ?? "", limit: summaryLimit)
        let summary = showsText && !line.text.isEmpty ? line.text : nil
        let offersAllow =
            answerable && facts.permitsAccept && summary != nil && isWholeSummary(line)
        return RafuActivityState.RequestPart(
            slot: (slot % count + count) % count,
            agentID: facts.agentID,
            terminalTitle: oneLine(facts.terminalTitle, limit: titleLimit).text,
            kind: facts.kind,
            summary: summary,
            offersDeny: answerable && facts.permitsDecline,
            offersAllow: offersAllow,
            offersSession: offersAllow && facts.permitsAcceptForSession,
            sending: sending,
            questionCount: isQuestions ? max(facts.questionCount ?? 1, 1) : nil)
    }

    /// The card heading: the same words as the companion's request rows.
    public static func requestTitle(_ kind: RafuActivityState.RequestPart.Kind) -> String {
        switch kind {
        case .command: "Run command"
        case .fileChange: "Apply file changes"
        case .permissions: "Grant permissions"
        case .toolCall: "Use MCP tool"
        case .questions: "Answer questions"
        case .needsYou: "Needs you"
        }
    }

    /// The card heading of `part`: as `requestTitle(_:)`, but "Answer a
    /// question" for a set of one question (the words of the Up next row).
    public static func requestTitle(for part: RafuActivityState.RequestPart) -> String {
        part.kind == .questions && part.questionCount == 1
            ? "Answer a question" : requestTitle(part.kind)
    }

    /// "1 question", "3 questions", or `nil` for a request that is not a
    /// question set.
    public static func questionCountText(_ part: RafuActivityState.RequestPart) -> String? {
        guard part.kind == .questions else { return nil }
        let count = max(part.questionCount ?? 1, 1)
        return count == 1 ? "1 question" : "\(count) questions"
    }

    /// The words of the pill that opens Rafu's Up next: "Answer" for a
    /// question set, else "Open Rafu". Both open the same link.
    public static func openButtonTitle(for part: RafuActivityState.RequestPart) -> String {
        part.kind == .questions ? "Answer" : "Open Rafu"
    }

    /// The sentence the card shows without the request text:
    /// "Claude Code asks to run a command".
    public static func requestHeadline(_ part: RafuActivityState.RequestPart) -> String {
        let name = agentName(forID: part.agentID)
        return switch part.kind {
        case .command: "\(name) asks to run a command"
        case .fileChange: "\(name) asks to change files"
        case .permissions: "\(name) asks for permissions"
        case .toolCall: "\(name) asks to use a tool"
        case .questions:
            (part.questionCount ?? 1) > 1
                ? "\(name) asks \(part.questionCount ?? 1) questions" : "\(name) asks a question"
        case .needsYou: "\(name) needs you"
        }
    }

    /// The buttons a request card shows.
    public struct RequestButtons: Hashable, Sendable {
        public var deny: Bool
        public var allowForSession: Bool
        public var allow: Bool
        /// "Open Rafu": the island cannot take the accept answer.
        public var openRafu: Bool

        public init(deny: Bool, allowForSession: Bool, allow: Bool, openRafu: Bool) {
            self.deny = deny
            self.allowForSession = allowForSession
            self.allow = allow
            self.openRafu = openRafu
        }

        public static let none = RequestButtons(
            deny: false, allowForSession: false, allow: false, openRafu: false)
    }

    /// No button while sending or without `showsControls` (the note then
    /// says why). Otherwise what the part offers, plus "Open Rafu" when it
    /// offers no Allow or no Deny (a request that cannot be denied from the
    /// island, as some Grok Build requests, never shows Allow alone).
    public static func requestButtons(
        for part: RafuActivityState.RequestPart, showsControls: Bool
    ) -> RequestButtons {
        guard showsControls, !part.sending else { return .none }
        return RequestButtons(
            deny: part.offersDeny, allowForSession: part.offersAllow && part.offersSession,
            allow: part.offersAllow, openRafu: !part.offersAllow || !part.offersDeny)
    }

    /// The quiet line under a request card: "Sending" after an answer,
    /// "Open Rafu to answer" in a build without buttons, else `nil`.
    public static func requestNote(
        for part: RafuActivityState.RequestPart, showsControls: Bool
    ) -> String? {
        if part.sending { return "Sending" }
        return showsControls ? nil : "Open Rafu to answer"
    }

    // MARK: - Agent runs

    public static func phaseWord(_ phase: RafuActivityState.RunsPart.Phase) -> String {
        switch phase {
        case .working: "Working"
        case .background: "In background"
        case .waiting: "Waiting"
        case .done: "Done"
        }
    }

    // MARK: - Usage

    /// The warning level of a used percent. `critical` (95 or more) also
    /// draws a cap mark, so the state is never colour only.
    public enum UsageLevel: Hashable, Sendable {
        case normal
        case warning
        case critical

        public var hasCapMark: Bool { self == .critical }
    }

    public static func usageLevel(used: Int) -> UsageLevel {
        used >= 95 ? .critical : used >= 80 ? .warning : .normal
    }

    /// The percent to show: the used percent, or what is left in
    /// "remaining" mode.
    public static func displayPercent(used: Int, showsRemaining: Bool) -> Int {
        let used = min(max(used, 0), 100)
        return showsRemaining ? 100 - used : used
    }

    /// `"63%"`.
    public static func percentText(used: Int, showsRemaining: Bool) -> String {
        "\(displayPercent(used: used, showsRemaining: showsRemaining))%"
    }

    /// One compact mini bar: the agent's session window (its weekly window
    /// when it has no session).
    public struct CompactBar: Hashable, Sendable {
        public var agentID: String
        /// 0...1 of the used percent.
        public var fraction: Double
        public var level: UsageLevel

        public init(agentID: String, fraction: Double, level: UsageLevel) {
            self.agentID = agentID
            self.fraction = fraction
            self.level = level
        }
    }

    /// One bar for each agent with a percentage, at most four.
    public static func compactBars(for usage: RafuActivityState.UsagePart) -> [CompactBar] {
        usage.agents.prefix(RafuActivityState.UsagePart.maxAgents).compactMap { agent in
            guard let used = agent.session ?? agent.weekly else { return nil }
            let clamped = min(max(used, 0), 100)
            return CompactBar(
                agentID: agent.id, fraction: Double(clamped) / 100, level: usageLevel(used: clamped)
            )
        }
    }

    /// The fill height of one compact bar in a track `height` points tall:
    /// at least 4 pt, so a small percentage still shows as a bar and not a
    /// dot, and never taller than the track.
    public static func compactBarFillHeight(fraction: Double, height: Double) -> Double {
        let track = max(height, 0)
        let clamped = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        return min(track, max(4, track * clamped))
    }

    /// The expanded usage page.
    public enum UsagePage: Hashable, Sendable {
        case rings
        /// The Focus page of `usage.agents[index]`.
        case focus(index: Int)
    }

    /// Rings for page 0 and without `showsControls` (no chevrons to page
    /// with), else the Focus page of agent `page - 1`.
    public static func usagePage(for state: RafuActivityState) -> UsagePage {
        guard state.showsControls, let usage = state.usage, !usage.agents.isEmpty else {
            return .rings
        }
        let count = state.pageCount
        let page = (state.page % count + count) % count
        return page == 0 ? .rings : .focus(index: page - 1)
    }

    // MARK: - Compact island

    /// The compact trailing text, or `nil` when the view draws something
    /// else there (the meeting timer, the usage bars, nothing).
    public static func compactText(for state: RafuActivityState) -> String? {
        switch state.scene {
        case .request:
            return "Needs you"
        case .meeting:
            guard let meeting = state.meeting, !meeting.isRecording, meeting.summaryReady else {
                return nil
            }
            return "Summary ready"
        case .agents:
            guard let runs = state.runs else { return nil }
            if let finished = runs.finished { return "\(agentShortName(forID: finished)) done" }
            return runs.workingCount == 0 && runs.backgroundCount > 0
                ? "\(runs.backgroundCount) in background" : "\(runs.workingCount) working"
        case .usage, .idle:
            return nil
        }
    }

    // MARK: - Alerts

    /// A new request: "Claude Code needs you", with the request heading and
    /// the terminal title. No request text.
    public static func requestAlert(_ part: RafuActivityState.RequestPart) -> RafuActivityAlert {
        let body =
            part.terminalTitle.isEmpty
            ? requestTitle(for: part) : "\(requestTitle(for: part)) · \(part.terminalTitle)"
        return RafuActivityAlert(title: "\(agentName(forID: part.agentID)) needs you", body: body)
    }

    /// "Codex finished", with the terminal title.
    public static func finishedAlert(agentID: String, terminalTitle: String) -> RafuActivityAlert {
        RafuActivityAlert(
            title: "\(agentName(forID: agentID)) finished",
            body: oneLine(terminalTitle, limit: titleLimit).text)
    }

    /// "Meeting summary ready", with no meeting title.
    public static let summaryReadyAlert = RafuActivityAlert(
        title: "Meeting summary ready", body: "")

    // MARK: - Spoken labels

    /// One sentence for the whole presentation, read by VoiceOver.
    public static func accessibilityLabel(for state: RafuActivityState, now: Date) -> String {
        switch state.scene {
        case .idle:
            return "Rafu"
        case .request:
            guard let part = state.request else { return "Rafu. An agent needs you" }
            return requestSpoken(part, showsControls: state.showsControls)
        case .meeting:
            guard let meeting = state.meeting else { return "Rafu" }
            return meetingSpoken(meeting, now: now)
        case .agents:
            guard let runs = state.runs else { return "Rafu" }
            return runsSpoken(runs, now: now)
        case .usage:
            guard let usage = state.usage else { return "Rafu" }
            return usageSpoken(usage)
        }
    }

    private static func requestSpoken(
        _ part: RafuActivityState.RequestPart, showsControls: Bool
    ) -> String {
        var sentences = ["\(agentName(forID: part.agentID)) needs you"]
        if !part.terminalTitle.isEmpty { sentences[0] += " in \(part.terminalTitle)" }
        if let summary = part.summary, part.kind == .questions {
            // "Claude Code asks 3 questions: Next work · What should I ...?"
            sentences.append("\(requestHeadline(part)): \(summary)")
        } else if let summary = part.summary {
            sentences.append("\(requestTitle(for: part)): \(summary)")
        } else {
            sentences.append(requestHeadline(part))
        }
        if let note = requestNote(for: part, showsControls: showsControls) {
            sentences.append(note)
        }
        return sentences.joined(separator: ". ")
    }

    private static func meetingSpoken(_ meeting: RafuActivityState.MeetingPart, now: Date)
        -> String
    {
        if let started = meeting.started {
            if meeting.paused {
                return
                    "Meeting recording paused at \(spokenDuration(seconds: meeting.pausedElapsed))"
            }
            let seconds = Int(max(0, now.timeIntervalSince(started)))
            return "Recording a meeting, \(spokenDuration(seconds: seconds))"
        }
        return meeting.summaryReady ? "Meeting summary ready" : "Rafu"
    }

    private static func runsSpoken(_ runs: RafuActivityState.RunsPart, now: Date) -> String {
        var sentences: [String] = []
        if let finished = runs.finished {
            sentences.append("\(agentName(forID: finished)) finished")
        }
        if runs.workingCount > 0 || runs.backgroundCount == 0 {
            sentences.append(
                runs.workingCount == 1
                    ? "1 agent working" : "\(runs.workingCount) agents working")
        }
        for row in runs.rows {
            let seconds = Int(max(0, now.timeIntervalSince(row.since)))
            let place = row.terminalTitle.isEmpty ? "" : " in \(row.terminalTitle)"
            sentences.append(
                "\(agentName(forID: row.agentID))\(place), \(phaseWord(row.phase).lowercased()) for \(spokenDuration(seconds: seconds))"
            )
        }
        return sentences.joined(separator: ". ")
    }

    private static func usageSpoken(_ usage: RafuActivityState.UsagePart) -> String {
        let word = usage.showsRemaining ? "left" : "used"
        let agents = usage.agents.map { agent in
            var parts: [String] = []
            if let session = agent.session {
                parts.append(
                    "session \(percentText(used: session, showsRemaining: usage.showsRemaining)) \(word)"
                )
            }
            if let weekly = agent.weekly {
                parts.append(
                    "week \(percentText(used: weekly, showsRemaining: usage.showsRemaining)) \(word)"
                )
            }
            if agent.stale { parts.append("the data is old") }
            return "\(agent.name): \(parts.joined(separator: ", "))"
        }
        return (["Usage"] + agents).joined(separator: ". ")
    }

    /// "less than a minute", "1 minute", "12 minutes", "1 hour 5 minutes".
    public static func spokenDuration(seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        if minutes == 0 { return "less than a minute" }
        func unit(_ value: Int, _ word: String) -> String {
            value == 1 ? "1 \(word)" : "\(value) \(word)s"
        }
        let hours = minutes / 60
        let rest = minutes % 60
        if hours == 0 { return unit(rest, "minute") }
        return rest == 0 ? unit(hours, "hour") : "\(unit(hours, "hour")) \(unit(rest, "minute"))"
    }
}
