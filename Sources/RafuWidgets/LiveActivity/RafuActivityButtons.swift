// The island's buttons. Each one names its own intent type (an intent
// cannot carry a parameter on macOS); a request answer uses the type of the
// slot in the state, so the app answers only the request that was on screen.
// The views draw these only when `state.showsControls` is true.
#if canImport(ActivityKit, _version: 313.3) && !RAFU_NO_LIVE_ACTIVITY
    import AppIntents
    import RafuWidgetShared
    import SwiftUI

    /// One answer button for the request in `slot`. Deny and Allow for
    /// session are quiet; Allow is the white pill.
    @available(macOS 27.3, *)
    struct RequestAnswerButton: View {
        let answer: RafuActivityRequestAnswer
        let slot: Int

        var body: some View {
            let label = PillLabel(
                text: RafuActivityIntentAction.answer(answer, slot: slot).title,
                strong: answer == .allow)
            Group {
                switch (answer, slot) {
                case (.allow, 0): Button(intent: RafuAllow0Intent()) { label }
                case (.allow, 1): Button(intent: RafuAllow1Intent()) { label }
                case (.allow, _): Button(intent: RafuAllow2Intent()) { label }
                case (.allowForSession, 0): Button(intent: RafuAllowSession0Intent()) { label }
                case (.allowForSession, 1): Button(intent: RafuAllowSession1Intent()) { label }
                case (.allowForSession, _): Button(intent: RafuAllowSession2Intent()) { label }
                case (.deny, 0): Button(intent: RafuDeny0Intent()) { label }
                case (.deny, 1): Button(intent: RafuDeny1Intent()) { label }
                case (.deny, _): Button(intent: RafuDeny2Intent()) { label }
                }
            }
            .buttonStyle(.plain)
        }
    }

    /// Pause or Resume (quiet) and Stop (white pill) for the recorder.
    @available(macOS 27.3, *)
    struct MeetingControlButtons: View {
        let paused: Bool

        var body: some View {
            HStack(spacing: 8) {
                if paused {
                    Button(intent: RafuResumeMeetingIntent()) {
                        PillLabel(text: "Resume", strong: false)
                    }
                } else {
                    Button(intent: RafuPauseMeetingIntent()) {
                        PillLabel(text: "Pause", strong: false)
                    }
                }
                Spacer(minLength: 0)
                Button(intent: RafuStopMeetingIntent()) {
                    PillLabel(text: "Stop", strong: true)
                }
            }
            .buttonStyle(.plain)
        }
    }

    /// One icon tab for each usage page: the rings icon for all agents,
    /// then each agent's mark. The current tab is white on a faint capsule.
    @available(macOS 27.3, *)
    struct UsagePageTabs: View {
        let page: Int
        let usage: RafuActivityState.UsagePart

        var body: some View {
            HStack(spacing: 2) {
                UsagePageTab(page: 0, selected: page == 0, label: "All agents") {
                    Image(systemName: "circle.circle")
                        .font(.system(size: 11, weight: .medium))
                }
                ForEach(Array(usage.agents.enumerated()), id: \.element.id) { index, agent in
                    UsagePageTab(page: index + 1, selected: page == index + 1, label: agent.name) {
                        AgentMark(agentID: agent.id, size: 12)
                    }
                }
            }
            .buttonStyle(.plain)
        }
    }

    /// One page tab. Each page has its own intent type (an intent cannot
    /// carry a parameter on macOS).
    @available(macOS 27.3, *)
    struct UsagePageTab<Icon: View>: View {
        let page: Int
        let selected: Bool
        let label: String
        @ViewBuilder let icon: Icon

        var body: some View {
            Group {
                switch page {
                case 0: Button(intent: RafuShowPage0Intent()) { tabLabel }
                case 1: Button(intent: RafuShowPage1Intent()) { tabLabel }
                case 2: Button(intent: RafuShowPage2Intent()) { tabLabel }
                case 3: Button(intent: RafuShowPage3Intent()) { tabLabel }
                default: Button(intent: RafuShowPage4Intent()) { tabLabel }
                }
            }
            .accessibilityLabel(label)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }

        private var tabLabel: some View {
            icon
                .foregroundStyle(selected ? Color.white : Color.secondary)
                .frame(width: 24, height: 18)
                .background {
                    if selected {
                        Capsule().fill(Color.white.opacity(0.16))
                    }
                }
                .contentShape(Rectangle())
        }
    }
#endif
