// The expanded island: one card for each scene in the center region and
// the footer in the bottom region. The leading and trailing expanded
// regions sit beside the camera with no width on a Mac, so they stay
// empty. No `ScrollView` (WidgetKit draws a "no" sign for it): every card
// has a fixed number of lines.
#if canImport(ActivityKit, _version: 313.3) && !RAFU_NO_LIVE_ACTIVITY
    import RafuWidgetShared
    import SwiftUI
    import WidgetKit

    /// The widest content of the expanded island, measured in the spike.
    enum ActivityLayout {
        static let contentWidth: CGFloat = 360
    }

    // MARK: - Center

    /// The card for the scene the app chose. The view never chooses a scene.
    @available(macOS 27.3, *)
    struct ExpandedSceneCard: View {
        let state: RafuActivityState

        var body: some View {
            Group {
                switch state.scene {
                case .request:
                    if let request = state.request {
                        RequestCard(part: request, showsControls: state.showsControls)
                    } else {
                        IdleCard(state: state)
                    }
                case .meeting:
                    if let meeting = state.meeting {
                        MeetingCard(meeting: meeting, showsControls: state.showsControls)
                    } else {
                        IdleCard(state: state)
                    }
                case .agents:
                    if let runs = state.runs {
                        AgentRunsCard(runs: runs)
                    } else {
                        IdleCard(state: state)
                    }
                case .usage:
                    if let usage = state.usage, !usage.agents.isEmpty {
                        UsageCard(state: state, usage: usage)
                    } else {
                        IdleCard(state: state)
                    }
                case .idle:
                    IdleCard(state: state)
                }
            }
            .frame(width: ActivityLayout.contentWidth)
        }
    }

    /// The quiet face: nothing needs the user.
    struct IdleCard: View {
        let state: RafuActivityState

        var body: some View {
            HStack(spacing: 10) {
                MascotFace(state: state, size: 28)
                Text("Nothing needs you now")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                RafuActivityPresentation.accessibilityLabel(for: state, now: .now))
        }
    }

    // MARK: Request

    @available(macOS 27.3, *)
    struct RequestCard: View {
        let part: RafuActivityState.RequestPart
        let showsControls: Bool

        var body: some View {
            let buttons = RafuActivityPresentation.requestButtons(
                for: part, showsControls: showsControls)
            VStack(alignment: .leading, spacing: 9) {
                RequestCardText(part: part, showsControls: showsControls)
                if buttons != .none {
                    HStack(spacing: 8) {
                        if buttons.deny {
                            RequestAnswerButton(answer: .deny, slot: part.slot)
                        }
                        Spacer(minLength: 0)
                        if buttons.openRafu {
                            // "Answer" for a question set: it opens Up
                            // next, as "Open Rafu" does; the island never
                            // answers questions.
                            Link(destination: WidgetHostApp.requestsURL) {
                                PillLabel(
                                    text: RafuActivityPresentation.openButtonTitle(for: part),
                                    strong: false)
                            }
                        }
                        if buttons.allowForSession {
                            RequestAnswerButton(answer: .allowForSession, slot: part.slot)
                        }
                        if buttons.allow {
                            RequestAnswerButton(answer: .allow, slot: part.slot)
                        }
                    }
                }
            }
        }
    }

    /// The heading, the summary (or the sentence without text), the question
    /// count of a question set and the note: one spoken element.
    struct RequestCardText: View {
        let part: RafuActivityState.RequestPart
        let showsControls: Bool

        var body: some View {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    AgentMark(agentID: part.agentID, size: 18).foregroundStyle(.white)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(heading)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Text(RafuActivityPresentation.requestTitle(for: part))
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 4) {
                        Circle().fill(Color.orange).frame(width: 6, height: 6)
                        Text("Needs you")
                    }
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.orange)
                }
                if let summary = part.summary {
                    // A summary that gives Allow has no line limit: the
                    // card grows, so all of what Allow allows is on screen
                    // (`isWholeSummary` keeps it to about three lines). A
                    // cut summary already ends in "…" and has no Allow.
                    // A question reads as prose; a command, a grant or a
                    // tool call reads as code.
                    Text(summary)
                        .font(
                            .system(
                                size: 11,
                                design: part.kind == .questions ? .default : .monospaced)
                        )
                        .lineLimit(part.offersAllow ? nil : 3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.08)))
                }
                if let count = RafuActivityPresentation.questionCountText(part) {
                    Text(count)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if part.summary == nil {
                    Text(RafuActivityPresentation.requestHeadline(part))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let note = RafuActivityPresentation.requestNote(
                    for: part, showsControls: showsControls)
                {
                    Text(note)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenLabel)
        }

        /// "Claude Code · rafu · main", or the name alone without a title.
        private var heading: String {
            let name = RafuActivityPresentation.agentName(forID: part.agentID)
            return part.terminalTitle.isEmpty ? name : "\(name) · \(part.terminalTitle)"
        }

        private var spokenLabel: String {
            let state = RafuActivityState(
                scene: .request, request: part, showsControls: showsControls, writtenAt: .now)
            return RafuActivityPresentation.accessibilityLabel(for: state, now: .now)
        }
    }

    // MARK: Meeting

    @available(macOS 27.3, *)
    struct MeetingCard: View {
        let meeting: RafuActivityState.MeetingPart
        let showsControls: Bool

        var body: some View {
            if let started = meeting.started {
                VStack(alignment: .leading, spacing: 9) {
                    MeetingRecorderText(meeting: meeting, started: started)
                    if showsControls {
                        MeetingControlButtons(paused: meeting.paused)
                    }
                }
            } else {
                HStack(spacing: 10) {
                    MascotFace(file: RafuActivityArt.mascotReplyReady, size: 28)
                    Text("Meeting summary ready")
                        .font(.system(size: 14, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(RafuActivityPresentation.summaryReadyAlert.title)
            }
        }
    }

    /// Recording or Paused, the timer and the two tracks: one spoken
    /// element.
    struct MeetingRecorderText: View {
        let meeting: RafuActivityState.MeetingPart
        let started: Date

        var body: some View {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(meeting.paused ? Color.secondary : Color.red)
                            .frame(width: 8, height: 8)
                        Text(meeting.paused ? "Paused" : "Recording")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(meeting.paused ? Color.secondary : Color.red)
                    }
                    Spacer(minLength: 0)
                    MeetingTimerText(meeting: meeting, started: started)
                        .font(.system(size: 22, weight: .semibold).monospacedDigit())
                        .multilineTextAlignment(.trailing)
                }
                HStack(spacing: 14) {
                    MeetingTrack(systemImage: "mic.fill", name: "You", isOn: !meeting.paused)
                    MeetingTrack(
                        systemImage: "speaker.wave.2.fill", name: "Others", isOn: !meeting.paused)
                    Spacer(minLength: 0)
                    Text("Transcribed on this Mac")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                RafuActivityPresentation.accessibilityLabel(
                    for: RafuActivityState(scene: .meeting, meeting: meeting, writtenAt: .now),
                    now: .now))
        }
    }

    /// The running timer, or the fixed recorded time while paused.
    struct MeetingTimerText: View {
        let meeting: RafuActivityState.MeetingPart
        let started: Date

        var body: some View {
            if meeting.paused {
                Text(
                    Duration.seconds(max(meeting.pausedElapsed, 0)).formatted(
                        .time(
                            pattern: meeting.pausedElapsed >= 3600
                                ? .hourMinuteSecond : .minuteSecond)
                    ))
            } else {
                Text(started, style: .timer)
            }
        }
    }

    struct MeetingTrack: View {
        let systemImage: String
        let name: String
        let isOn: Bool

        var body: some View {
            HStack(spacing: 4) {
                Image(systemName: systemImage).font(.system(size: 10))
                Text(name).font(.system(size: 11))
                Circle().fill(isOn ? Color.green : Color.secondary).frame(width: 5, height: 5)
            }
            .foregroundStyle(.secondary)
        }
    }

    // MARK: Agent activity

    struct AgentRunsCard: View {
        let runs: RafuActivityState.RunsPart

        var body: some View {
            VStack(alignment: .leading, spacing: 9) {
                if let finished = runs.finished {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                        Text("\(RafuActivityPresentation.agentName(forID: finished)) finished")
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.green)
                }
                ForEach(Array(runs.rows.enumerated()), id: \.offset) { _, row in
                    AgentRunRow(row: row)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                RafuActivityPresentation.accessibilityLabel(
                    for: RafuActivityState(scene: .agents, runs: runs, writtenAt: .now), now: .now))
        }
    }

    struct AgentRunRow: View {
        let row: RafuActivityState.RunsPart.Row

        var body: some View {
            HStack(spacing: 9) {
                AgentMark(agentID: row.agentID, size: 16)
                    .foregroundStyle(.white)
                    .frame(width: 18)
                Text(
                    row.terminalTitle.isEmpty
                        ? RafuActivityPresentation.agentName(forID: row.agentID) : row.terminalTitle
                )
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                Spacer(minLength: 4)
                RunPhaseChip(phase: row.phase)
                Text(row.since, style: .timer)
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 44, alignment: .trailing)
            }
        }
    }

    /// Working, In background, Waiting or Done: a glyph and the word, never colour only.
    struct RunPhaseChip: View {
        let phase: RafuActivityState.RunsPart.Phase

        var body: some View {
            let (systemImage, color): (String, Color) =
                switch phase {
                case .done: ("checkmark.circle.fill", .green)
                case .waiting: ("hourglass", .orange)
                case .working: ("arrow.triangle.2.circlepath", .white)
                case .background: ("circle.dotted", .white)
                }
            HStack(spacing: 3) {
                Image(systemName: systemImage)
                Text(RafuActivityPresentation.phaseWord(phase))
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
        }
    }

    // MARK: Usage

    /// Rings (page 0, and always without controls) or the Focus page of one
    /// agent.
    struct UsageCard: View {
        let state: RafuActivityState
        let usage: RafuActivityState.UsagePart

        var body: some View {
            Group {
                switch RafuActivityPresentation.usagePage(for: state) {
                case .rings:
                    UsageRingsPage(usage: usage, writtenAt: state.writtenAt)
                case .focus(let index):
                    if usage.agents.indices.contains(index) {
                        UsageFocusPage(
                            agent: usage.agents[index], showsRemaining: usage.showsRemaining,
                            writtenAt: state.writtenAt)
                    } else {
                        UsageRingsPage(usage: usage, writtenAt: state.writtenAt)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                RafuActivityPresentation.accessibilityLabel(for: state, now: .now))
        }
    }

    /// One ring pair for each agent (session outside, weekly inside), the
    /// agent's mark in the centre, the session percent and its countdown
    /// below.
    struct UsageRingsPage: View {
        let usage: RafuActivityState.UsagePart
        let writtenAt: Date

        var body: some View {
            HStack(alignment: .top, spacing: 10) {
                ForEach(usage.agents, id: \.id) { agent in
                    VStack(spacing: 4) {
                        ZStack {
                            UsageRingPair(agent: agent, size: 56)
                            AgentMark(agentID: agent.id, size: 17).foregroundStyle(.white)
                        }
                        UsagePercentText(
                            used: agent.session ?? agent.weekly,
                            showsRemaining: usage.showsRemaining, stale: agent.stale
                        )
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        ActivityResetCountdown(
                            reset: agent.session != nil ? agent.sessionReset : agent.weeklyReset,
                            writtenAt: writtenAt
                        )
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(width: 80)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// One agent: a large ring pair and a bar for each window.
    struct UsageFocusPage: View {
        let agent: RafuActivityState.UsagePart.Agent
        let showsRemaining: Bool
        let writtenAt: Date

        var body: some View {
            HStack(spacing: 14) {
                ZStack {
                    UsageRingPair(agent: agent, size: 74)
                    AgentMark(agentID: agent.id, size: 20).foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(agent.name)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                        if agent.stale {
                            Text("Old data")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let session = agent.session {
                        UsageFocusWindow(
                            title: "Session", used: session, showsRemaining: showsRemaining,
                            agentID: agent.id, reset: agent.sessionReset, writtenAt: writtenAt)
                    }
                    if let weekly = agent.weekly {
                        UsageFocusWindow(
                            title: "Week", used: weekly, showsRemaining: showsRemaining,
                            agentID: agent.id, reset: agent.weeklyReset, writtenAt: writtenAt)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    struct UsageFocusWindow: View {
        let title: String
        let used: Int
        let showsRemaining: Bool
        let agentID: String
        let reset: Date?
        let writtenAt: Date

        var body: some View {
            let level = RafuActivityPresentation.usageLevel(used: used)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(title)
                    UsageWarningGlyph(used: used)
                    Text(
                        RafuActivityPresentation.percentText(
                            used: used, showsRemaining: showsRemaining)
                    )
                    .monospacedDigit()
                    .foregroundStyle(ActivityInk.level(level, normal: .primary))
                    Spacer(minLength: 4)
                    if let reset, reset > writtenAt {
                        Text("Resets in")
                            .foregroundStyle(.secondary)
                        ActivityResetCountdown(reset: reset, writtenAt: writtenAt)
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 11))
                .lineLimit(1)
                UsageBar(
                    used: used,
                    color: ActivityInk.level(level, normal: ActivityInk.agent(agentID)),
                    height: 6)
            }
        }
    }

    /// A percentage with its warning glyph; secondary when the data is old.
    struct UsagePercentText: View {
        let used: Int?
        let showsRemaining: Bool
        let stale: Bool

        var body: some View {
            if let used {
                let level = RafuActivityPresentation.usageLevel(used: used)
                HStack(spacing: 2) {
                    UsageWarningGlyph(used: used).font(.system(size: 8))
                    Text(
                        RafuActivityPresentation.percentText(
                            used: used, showsRemaining: showsRemaining)
                    )
                    .foregroundStyle(
                        stale ? Color.secondary : ActivityInk.level(level, normal: .primary))
                }
            } else {
                Text("–").foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Bottom

    /// The app-icon seam, the user's name beside the mascot (when one is
    /// set), the scene's name and, on the usage scene with controls, one icon
    /// tab for each usage page. VoiceOver says "Rafu" one time: on the name,
    /// or on the seam when there is no name.
    @available(macOS 27.3, *)
    struct ExpandedFooter: View {
        let state: RafuActivityState

        var body: some View {
            HStack(spacing: 6) {
                if let name = RafuWordmark.text(for: state) {
                    RafuArtImage(file: RafuActivityArt.iconSeam, size: 16)
                    Text(name)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .accessibilityLabel("Rafu")
                } else {
                    RafuArtImage(file: RafuActivityArt.iconSeam, size: 16)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Rafu")
                }
                if state.scene != .idle {
                    Text(RafuActivityPresentation.sceneTitle(state.scene))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if showsPageControl, let usage = state.usage {
                    UsagePageTabs(page: normalizedPage, usage: usage)
                }
            }
            .frame(width: ActivityLayout.contentWidth)
        }

        private var showsPageControl: Bool {
            state.scene == .usage && state.showsControls && state.pageCount > 1
        }

        private var normalizedPage: Int {
            let count = state.pageCount
            return (state.page % count + count) % count
        }
    }
#endif
