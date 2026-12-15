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

    /// Quiet chevrons around the page dots of the usage pages.
    @available(macOS 27.3, *)
    struct UsagePageControl: View {
        let page: Int
        let count: Int

        var body: some View {
            HStack(spacing: 2) {
                Button(intent: RafuPreviousPageIntent()) {
                    QuietButtonLabel(systemImage: "chevron.left")
                }
                .accessibilityLabel("Previous page")
                PageDots(page: page, count: count)
                Button(intent: RafuNextPageIntent()) {
                    QuietButtonLabel(systemImage: "chevron.right")
                }
                .accessibilityLabel("Next page")
            }
            .buttonStyle(.plain)
        }
    }

    /// The page position as dots: the current page is the bright one.
    struct PageDots: View {
        let page: Int
        let count: Int

        var body: some View {
            HStack(spacing: 5) {
                ForEach(0..<max(count, 1), id: \.self) { index in
                    Circle()
                        .fill(index == page ? Color.primary : Color.white.opacity(0.25))
                        .frame(width: 5, height: 5)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Page \(page + 1) of \(max(count, 1))")
        }
    }
#endif
