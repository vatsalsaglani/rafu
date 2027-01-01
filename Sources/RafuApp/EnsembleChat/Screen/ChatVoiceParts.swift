import AppKit
import RafuCore
import SwiftUI

/// The parts of the voice above the first line of the field: the question that
/// waits, then the messages that are not in the field.
struct ChatVoiceAbove: View {
    let voice: ChatVoice
    let agents: [ChatAgentEntry]
    let names: [CanvasCardID: String]
    let focusField: () -> Void

    static func isEmpty(_ voice: ChatVoice) -> Bool {
        voice.model.voice.waiting.isEmpty
            && (!voice.isHere || voice.session.pendingConfirm == nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if voice.isHere, let request = voice.session.pendingConfirm {
                ChatVoiceConfirmRow(request: request) { answer in
                    voice.session.answerConfirm(answer)
                    voice.model.noteVoice(
                        answer == .cancel ? "Cancelled. It did not happen." : "Allowed once.")
                }
                .transition(.opacity)
            }
            ForEach(voice.model.voice.waiting) { message in
                ChatWaitingRow(
                    message: message, agent: agents.first { $0.id == message.card },
                    name: names[message.card] ?? "an agent that is gone",
                    take: {
                        voice.model.take(message)
                        focusField()
                    },
                    remove: { voice.model.removeWaiting(message) })
            }
        }
        .rafuAnimateOnce(.easeOut(duration: 0.2), value: voice.session.pendingConfirm)
    }
}

/// The question of Rafu before it acts. It has no key: Return in the field sends
/// the message.
private struct ChatVoiceConfirmRow: View {
    let request: VoiceConfirmRequest
    let answer: (VoiceConfirmAnswer) -> Void
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    private var detail: String {
        let place = request.ensemble.isEmpty ? [] : ["Ensemble “\(request.ensemble)”"]
        let lines = place + request.summary
        // The user must read all of it, and this row has one line.
        return request.allowsQuickApproval
            ? lines.joined(separator: " · ") : "Read the question in its window first."
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        HStack(spacing: RafuMetrics.space2) {
            Image(systemName: "hand.raised").foregroundStyle(style.mark(.warning))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(request.title).fontWeight(.semibold)
                    .foregroundStyle(theme.palette.textPrimary)
                // The secondary colour is below 4.5:1 on the tint of some themes.
                Text(detail).foregroundStyle(theme.palette.textPrimary)
                    .help(request.summary.joined(separator: "\n"))
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if request.allowsQuickApproval {
                Button {
                    answer(.allowOnce)
                } label: {
                    Image(systemName: request.isDestructive ? "trash" : "checkmark")
                        .font(.rafu(11, weight: .bold))
                        .foregroundStyle(theme.palette.onAccent)
                        .rafuFrame(width: 24, height: 24)
                        .background(theme.palette.accent, in: .circle)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .help(request.actionTitle)
                .accessibilityLabel(request.actionTitle)
            }
            RafuIconButton("Cancel", icon: "xmark", tooltip: "Cancel", size: 24) {
                answer(.cancel)
            }
        }
        .font(.rafu(12))
        .padding(.leading, 9)
        .padding([.vertical, .trailing], 5)
        .background(shape.fill(style.fill(theme.palette.warning, 0.09)))
        .overlay(
            shape.strokeBorder(theme.palette.warning.opacity(style.isFlat ? 1 : 0.5))
                .allowsHitTesting(false)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Question from Rafu")
    }
}

/// A message of Rafu that is not in the text of the user.
private struct ChatWaitingRow: View {
    let message: ChatWaitingMessage
    let agent: ChatAgentEntry?
    let name: String
    let take: () -> Void
    let remove: () -> Void
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        let isHeld = message.kind == .held
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let tint = style.tint(agent?.cli)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                if let agent { ChatAgentMark(cli: agent.cli, size: 13) }
                Text(isHeld ? "Rafu wrote, for \(name)" : "Next, for \(name)")
                    .fontWeight(.semibold)
                    .foregroundStyle(theme.palette.textPrimary)
                    .layoutPriority(1)
                Text(isHeld ? "Not in your text." : message.text)
                    .foregroundStyle(theme.palette.textPrimary)
                    .help(isHeld ? "" : message.text)
                Spacer(minLength: 0)
                if isHeld {
                    RafuIconButton(
                        "Put the message of Rafu below your text", icon: "arrow.down.to.line",
                        tooltip: "Put it below your text", size: 22, action: take)
                }
                RafuIconButton(
                    "Remove the message of Rafu", icon: "xmark", tooltip: "Remove this message",
                    size: 22, action: remove)
            }
            .lineLimit(1)
            if isHeld {
                Text(message.text)
                    .font(.rafu(14))
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(6)
                    .help(message.text)
                    .padding(.leading, 20)
                    .padding(.bottom, 3)
            }
        }
        .font(.rafu(12))
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .padding(.vertical, 3)
        .background(shape.fill(style.fill(tint, 0.07)))
        .overlay(
            shape.strokeBorder(
                tint.opacity(style.isFlat ? 1 : 0.45),
                style: StrokeStyle(lineWidth: 1, dash: isHeld ? [3, 2.5] : [])
            )
            .allowsHitTesting(false)
        )
        .accessibilityElement(children: .contain)
    }
}

/// The line below the field: a send that waits, why the voice is off, or that
/// Rafu heard nothing.
struct ChatVoiceNote: View {
    let voice: ChatVoice
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    @Environment(\.openSettings) private var openSettings

    static let silentText =
        "Rafu did not hear you. Hold ⌃⌥Space while you talk, or click the microphone."

    private struct Note: Equatable {
        let text: String
        var isWarning = false
        var symbol = "sparkle"
        var pane: SettingsPane?
    }

    private var note: Note? {
        if let text = voice.model.voice.note { return Note(text: text) }
        guard voice.isHere else { return nil }
        if case .error(let reason) = voice.state {
            return Self.error(reason)
        }
        guard let hint = voice.session.hint else { return nil }
        if hint == VoiceSession.silentTurnHint {
            return Note(text: Self.silentText)
        }
        if hint == VoiceSession.otherVoiceHint {
            return Note(text: hint, symbol: VoiceSession.otherVoiceSymbol)
        }
        return Note(text: hint, isWarning: voice.isBlocked)
    }

    private static func error(_ reason: String) -> Note {
        switch reason {
        case VoiceError.noOpenAIKey.blobReason:
            Note(text: reason, isWarning: true, pane: .providers)
        case VoiceError.monthlyCapReached.blobReason:
            Note(
                text: "\(reason). You can change the limit in Settings ▸ Voice.",
                isWarning: true, pane: .voice)
        case VoiceError.microphoneDenied.blobReason:
            Note(text: reason, isWarning: true, pane: .permissions)
        default: Note(text: reason, isWarning: true)
        }
    }

    var body: some View {
        let note = note
        Group {
            if let note {
                HStack(spacing: 6) {
                    Image(systemName: note.isWarning ? "exclamationmark.triangle" : note.symbol)
                        .foregroundStyle(
                            note.isWarning ? style.mark(.warning) : theme.palette.textSecondary
                        )
                        .accessibilityHidden(true)
                    Text(note.text)
                        .foregroundStyle(theme.palette.textPrimary)
                        .lineLimit(3)
                    if let pane = note.pane {
                        let title = pane == .voice ? "Open Voice Settings" : "Open Settings"
                        RafuIconButton(title, icon: "gearshape", tooltip: title, size: 22) {
                            SettingsPaneRouter.shared.request(pane)
                            openSettings()
                        }
                    }
                }
                .font(.rafu(12))
                .padding(.horizontal, RafuMetrics.space3)
            }
        }
        .onChange(of: note) { _, new in
            if let new { AccessibilityNotification.Announcement(new.text).post() }
        }
        // One time for each state, not for each level or word.
        .onChange(of: voice.state) { _, new in
            guard new != .idle else { return }
            AccessibilityNotification.Announcement(new.accessibilityLabel).post()
        }
    }
}

/// The coloured line of the field while a session is open. Its light follows
/// the level. It is alone in a view, so that the level does
/// not run the text field.
struct ChatVoiceThread: View {
    let voice: ChatVoice
    let cli: ConductorCLIID?
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    @Environment(\.rafuMotionAllowed) private var motionAllowed
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @State private var turn = 0.0

    private var isMoving: Bool { motionAllowed && !reduceMotion }

    var body: some View {
        if voice.isLive {
            let shape = RoundedRectangle(
                cornerRadius: RafuMetrics.radiusPanel + 1, style: .continuous)
            let line = line
            ZStack {
                if isMoving, !style.isFlat, level > 0.02 {
                    shape.strokeBorder(line, lineWidth: 3)
                        .blur(radius: 8)
                        .opacity(level * 0.5)
                }
                shape.strokeBorder(line, lineWidth: 2).opacity(strength)
            }
            .padding(-1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: isMoving && voice.state == .thinking) { await turnLight() }
        }
    }

    private var level: Double {
        switch voice.state {
        case .listeningHeld, .listeningLatched: min(1, voice.session.inputLevel)
        case .speaking: min(1, voice.session.outputLevel)
        default: 0
        }
    }

    private var strength: Double {
        if style.isFlat { return 1 }
        return switch voice.state {
        case .connecting: 0.3
        case .needsConfirm: 0.8
        case .paused, .checkIn: 0.25
        case .thinking: 1
        default: isMoving ? 0.4 + level * 0.6 : 0.7
        }
    }

    private var line: AnyShapeStyle {
        let colors = [theme.palette.accent, style.tint(cli), style.subagentDot]
        switch voice.state {
        case .needsConfirm: return AnyShapeStyle(theme.palette.warning)
        case .paused, .checkIn: return AnyShapeStyle(theme.palette.borderStrong)
        case .thinking where isMoving:
            return AnyShapeStyle(
                AngularGradient(
                    colors: colors + [colors[0]], center: .center, angle: .degrees(turn)))
        default:
            return AnyShapeStyle(
                LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
        }
    }

    /// One turn in 1.8 s, only while Rafu thinks and a person can see it. The
    /// angle goes in steps, as the orb does.
    private func turnLight() async {
        guard isMoving, voice.state == .thinking else { return }
        while !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
            turn = (turn + 6.6).truncatingRemainder(dividingBy: 360)
        }
    }
}

/// The ring on Send: it fills in the time that the user has to stop the send.
struct ChatVoiceSendRing: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuMotionAllowed) private var motionAllowed
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @State private var part = 0.0

    var body: some View {
        ZStack {
            Circle().stroke(theme.palette.accent.opacity(0.22), lineWidth: 2.5)
            Circle().trim(from: 0, to: part)
                .stroke(theme.palette.accent, lineWidth: 2.5)
                .rotationEffect(.degrees(-90))
        }
        .padding(-2.75)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            guard motionAllowed, !reduceMotion else {
                part = 1
                return
            }
            withAnimation(.linear(duration: 1.5)) { part = 1 }
        }
    }
}

/// A text of Rafu fades in. A key of the user starts no motion.
private struct ChatVoiceLanding: ViewModifier {
    let landing: Int
    @Environment(\.rafuMotionLevel) private var level
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @State private var opacity = 1.0

    func body(content: Content) -> some View {
        content.opacity(opacity)
            .onChange(of: landing) {
                let animation = level.limited(reduceMotion: reduceMotion)
                    .once(.easeOut(duration: 0.3), reduced: nil)
                guard let animation else { return }
                opacity = 0
                withAnimation(animation) { opacity = 1 }
            }
    }
}

extension View {
    func chatVoiceLanding(_ landing: Int) -> some View {
        modifier(ChatVoiceLanding(landing: landing))
    }
}

/// Escape stops a send that waits, also when the keyboard is not in the field.
/// It is there only while a send waits.
struct ChatVoiceStopKey: NSViewRepresentable {
    let stop: () -> Void

    func makeNSView(context: Context) -> Host { Host() }

    func updateNSView(_ view: Host, context: Context) { view.stop = stop }

    static func dismantleNSView(_ view: Host, coordinator: ()) { view.detach() }

    final class Host: NSView {
        var stop: (() -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, takes(event) else { return event }
                stop?()
                return nil
            }
        }

        func takes(_ event: NSEvent) -> Bool {
            event.keyCode == 53 && event.window === window
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        isolated deinit { detach() }
    }
}

nonisolated extension VerticalAlignment {
    private enum ChatFirstLine: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[.top] }
    }

    /// The middle of the "To" line of the composer. The board puts its own line
    /// there, whatever is above it.
    static let chatFirstLine = VerticalAlignment(ChatFirstLine.self)
}
