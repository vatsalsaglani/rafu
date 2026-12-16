// Rafu's one Live Activity. The app pushes a `RafuActivityState`; this
// widget only draws it. Compiled only with the macOS 27.3 SDK (ActivityKit
// 313.3) and not with `-Xswiftc -DRAFU_NO_LIVE_ACTIVITY`, and added to the
// bundle only on macOS 27.3 or later, so the extension still builds and
// runs on macOS 15.
#if canImport(ActivityKit, _version: 313.3) && !RAFU_NO_LIVE_ACTIVITY
    import ActivityKit
    import RafuWidgetShared
    import SwiftUI
    import WidgetKit

    @available(macOS 27.3, *)
    struct RafuLiveActivity: Widget {
        var body: some WidgetConfiguration {
            ActivityConfiguration(for: RafuActivityAttributes.self) { context in
                ActivityBanner(state: context.state)
                    .widgetURL(WidgetHostApp.url(for: context.state))
            } dynamicIsland: { context in
                let state = context.state
                return DynamicIsland {
                    DynamicIslandExpandedRegion(.center) {
                        ExpandedSceneCard(state: state)
                    }
                    DynamicIslandExpandedRegion(.bottom) {
                        ExpandedFooter(state: state).padding(.top, 4)
                    }
                } compactLeading: {
                    CompactLeading(state: state)
                } compactTrailing: {
                    CompactTrailing(state: state)
                } minimal: {
                    MinimalFace(state: state)
                }
                .widgetURL(WidgetHostApp.url(for: state))
            }
        }
    }

    extension WidgetHostApp {
        /// A tap on the compact island or the banner: the waiting requests
        /// while the request card shows, else the usage surface.
        static func url(for state: RafuActivityState) -> URL {
            state.scene == .request ? requestsURL : usageURL
        }
    }

    // MARK: - Compact

    /// The mascot face for the state, then: the agent's mark (request), a
    /// recording dot (meeting), the marks of the agents that work or are
    /// done (agents), or the user's name beside the mascot, when one is set
    /// (usage and idle; no name by default).
    struct CompactLeading: View {
        let state: RafuActivityState

        var body: some View {
            HStack(spacing: 4) {
                MascotFace(state: state, size: 20)
                switch state.scene {
                case .request:
                    if let request = state.request {
                        AgentMark(agentID: request.agentID, size: 13).foregroundStyle(.white)
                    }
                case .meeting:
                    if let meeting = state.meeting, meeting.isRecording {
                        Circle()
                            .fill(meeting.paused ? Color.secondary : Color.red)
                            .frame(width: 8, height: 8)
                    }
                case .agents:
                    if let runs = state.runs {
                        ForEach(
                            Array(runs.rows.filter { $0.phase != .waiting }.prefix(3).enumerated()),
                            id: \.offset
                        ) { _, row in
                            AgentMark(agentID: row.agentID, size: 12)
                                .foregroundStyle(row.phase == .done ? Color.green : Color.white)
                        }
                    }
                case .usage, .idle:
                    if let name = RafuWordmark.text(for: state) {
                        Text(name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                RafuActivityPresentation.accessibilityLabel(for: state, now: .now))
        }
    }

    /// "Needs you" (request), the timer (meeting), "2 working" or "Codex
    /// done" (agents), or the four mini session bars (usage). The leading
    /// side already speaks the whole state, so this side is hidden from
    /// VoiceOver.
    struct CompactTrailing: View {
        let state: RafuActivityState

        var body: some View {
            Group {
                switch state.scene {
                case .request:
                    HStack(spacing: 4) {
                        Circle().fill(Color.orange).frame(width: 6, height: 6)
                        Text(RafuActivityPresentation.compactText(for: state) ?? "Needs you")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.orange)
                case .meeting:
                    if let meeting = state.meeting, let started = meeting.started {
                        MeetingTimerText(meeting: meeting, started: started)
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundStyle(meeting.paused ? Color.secondary : Color.red)
                            .frame(maxWidth: 64)
                    } else if let text = RafuActivityPresentation.compactText(for: state) {
                        Text(text)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.green)
                    }
                case .agents:
                    if let text = RafuActivityPresentation.compactText(for: state) {
                        Text(text)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(
                                state.runs?.finished != nil ? Color.green : Color.primary
                            )
                            .lineLimit(1)
                    }
                case .usage:
                    if let usage = state.usage {
                        CompactUsageBars(usage: usage)
                    }
                case .idle:
                    EmptyView()
                }
            }
            .accessibilityHidden(true)
        }
    }

    /// The mascot face, with a red dot while a meeting records.
    struct MinimalFace: View {
        let state: RafuActivityState

        var body: some View {
            MascotFace(state: state, size: 18)
                .overlay(alignment: .bottomTrailing) {
                    if state.scene == .meeting, let meeting = state.meeting, meeting.isRecording,
                        !meeting.paused
                    {
                        Circle().fill(Color.red).frame(width: 7, height: 7)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    RafuActivityPresentation.accessibilityLabel(for: state, now: .now))
        }
    }

    // MARK: - Banner

    /// The banner (and the menu bar presentation on a Mac without an
    /// island), 260 x 60: the compact content in one row, plus the percent
    /// text of up to three agents on the usage scene. No buttons.
    struct ActivityBanner: View {
        let state: RafuActivityState

        var body: some View {
            HStack(spacing: 8) {
                CompactLeading(state: state)
                Spacer(minLength: 4)
                if state.scene == .usage, let usage = state.usage {
                    BannerUsage(usage: usage)
                } else {
                    CompactTrailing(state: state)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    /// Up to three agents: mark, percent and a short bar.
    struct BannerUsage: View {
        let usage: RafuActivityState.UsagePart

        var body: some View {
            HStack(spacing: 10) {
                ForEach(usage.agents.prefix(3), id: \.id) { agent in
                    if let used = agent.session ?? agent.weekly {
                        let level = RafuActivityPresentation.usageLevel(used: used)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 4) {
                                AgentMark(agentID: agent.id, size: 10)
                                UsageWarningGlyph(used: used).font(.system(size: 8))
                                Text(
                                    RafuActivityPresentation.percentText(
                                        used: used, showsRemaining: usage.showsRemaining)
                                )
                                .font(.system(size: 10).monospacedDigit())
                            }
                            UsageBar(
                                used: used,
                                color: ActivityInk.level(
                                    level, normal: ActivityInk.agent(agent.id)),
                                height: 5)
                        }
                        .frame(width: 46)
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }
#endif
