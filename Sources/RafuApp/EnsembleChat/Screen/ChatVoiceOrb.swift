import RafuCore
import SwiftUI

/// The voice at the message field of one Ensemble.
@MainActor
struct ChatVoice {
    let session: VoiceSession
    let model: ChatScreenModel
    let board: CanvasBoardState
    let workspace: WorkspaceSession

    /// Agent control Off: the voice may not write here.
    var isOff: Bool { board.agentControlMode == .off }

    /// The voice talks to this field. A field of another Ensemble shows the
    /// orb at rest.
    var isHere: Bool { !isOff && session.isFor(board) }

    var state: VoiceBlobState { isHere ? session.blobState : .idle }

    /// No session opened, because a meeting records.
    var isBlocked: Bool { isHere && session.hint == VoiceMeetingGuard.hint }

    /// The marble in it is 24 points wide.
    static let orbSize: CGFloat = 29

    /// A session is open, so the coloured line of the field shows it.
    var isLive: Bool { state.isOpen }

    static let offText =
        "Agent control is Off for this Ensemble, so Rafu does not write or send here."

    var help: String {
        if isOff { return Self.offText }
        if isBlocked { return VoiceMeetingGuard.hint }
        return switch state {
        case .idle: "Talk to Rafu. Rafu writes the message here. (hold ⌃⌥Space)"
        case .listeningHeld, .listeningLatched, .checkIn: "Stop Listening"
        case .speaking: "Stop Speaking"
        case .paused: "Start Listening"
        case .needsConfirm: "Rafu needs your answer"
        case .error: "Rafu voice is off. Click to dismiss."
        case .connecting, .thinking: "Rafu voice: \(state.word)"
        }
    }

    func press() {
        guard !isOff else { return }
        session.talk(on: board, in: workspace)
    }

    /// The small sign on the orb, so that the state does not need a colour.
    var badge: String? {
        switch state {
        case .paused: "pause.fill"
        case .needsConfirm: "hand.raised.fill"
        case .error: "exclamationmark.triangle.fill"
        default: nil
        }
    }

    /// The microphone in the orb at rest.
    var glyph: String? {
        if isOff || isBlocked { return "mic.slash.fill" }
        return state == .idle ? "mic.fill" : nil
    }
}

/// The end of the first line of the field: the mark of a text that Rafu wrote,
/// the words, and the orb.
struct ChatVoiceLead: View {
    let voice: ChatVoice
    @State private var width: CGFloat = 600

    var body: some View {
        HStack(spacing: 8) {
            if voice.model.isVoiceDraft {
                ChatVoiceMark(isShort: width < 250) { voice.model.undoVoice() }
            }
            ChatVoiceWords(voice: voice)
                .frame(maxWidth: .infinity, alignment: .trailing)
            ChatVoiceOrb(voice: voice)
        }
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
    }
}

/// "By voice", until the user changes the text.
private struct ChatVoiceMark: View {
    let isShort: Bool
    let undo: () -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "sparkle")
                .font(.rafu(10, weight: .semibold))
                .foregroundStyle(theme.palette.accent)
                .accessibilityHidden(!isShort)
                .accessibilityLabel("By voice")
            if !isShort { Text("By voice").padding(.leading, 2) }
            RafuIconButton(
                "Undo the text of Rafu", icon: "arrow.uturn.backward",
                tooltip: "Undo: put back the text from before", shortcut: "⌘Z", size: 22,
                iconSize: 11, action: undo)
        }
        .font(.rafu(11))
        .foregroundStyle(theme.palette.textSecondary)
        .fixedSize()
    }
}

/// What the user says, or what Rafu says. The newest words stay in view. It
/// takes the room that is left, so the field never gets higher.
private struct ChatVoiceWords: View {
    let voice: ChatVoice
    @Environment(\.rafuTheme) private var theme
    @State private var room: CGFloat = 0
    @State private var textWidth: CGFloat = 0

    /// With less room only the state shows.
    private static let leastRoom: CGFloat = 80

    private enum Words {
        case state(String)
        case said(String, String)

        var spoken: String {
            switch self {
            case .state(let word): word
            case .said(let speaker, let text): "\(speaker) \(text)"
            }
        }
    }

    private var words: Words? {
        let state = voice.state
        guard state != .idle else { return nil }
        let session = voice.session
        let caption = session.liveCaption.flatMap { $0.text.isEmpty ? nil : $0 }
        switch state {
        case .speaking:
            if let caption, caption.speaker == .rafu { return .said("Rafu:", caption.text) }
            if let line = session.agentLine { return .said("Rafu:", line.text) }
        // The words stay until their message is in the field.
        case .listeningHeld, .listeningLatched, .thinking:
            if let caption, caption.speaker == .you, voice.model.voice.hold == nil,
                state != .thinking || !voice.model.isVoiceDraft
            {
                return .said("You:", caption.text)
            }
        default: break
        }
        return .state(state.word)
    }

    var body: some View {
        let words = words
        let isCut = textWidth > room + 0.5
        Color.clear
            .frame(height: 18)
            .overlay(alignment: .trailing) {
                if let words {
                    text(words)
                        .lineLimit(1)
                        .fixedSize()
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.width
                        } action: {
                            textWidth = $0
                        }
                }
            }
            .clipped()
            // A part of the state word says nothing; the orb and its badge do.
            .opacity(isCut && room < Self.leastRoom ? 0 : 1)
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: isCut ? .clear : .black, location: 0),
                        .init(color: .black, location: isCut ? 22 / max(room, 23) : 0),
                    ], startPoint: .leading, endPoint: .trailing)
            }
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                room = $0
            }
            .font(.rafu(12))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(words?.spoken ?? "")
            .accessibilityHidden(words == nil)
    }

    private func text(_ words: Words) -> Text {
        switch words {
        case .said(let speaker, let text) where room >= Self.leastRoom:
            let name = Text(speaker + " ").foregroundStyle(theme.palette.textMuted)
            return Text("\(name)\(text)").foregroundStyle(theme.palette.textSecondary)
        case .said: return state(voice.state.word)
        case .state(let word): return state(word)
        }
    }

    private func state(_ word: String) -> Text {
        Text(word).fontWeight(.semibold).foregroundStyle(theme.palette.textPrimary)
    }
}

/// The orb: one thing to look at and to click. Its small controls come with the
/// pointer or the keyboard focus, and only while a session is open.
private struct ChatVoiceOrb: View {
    private enum Focus: Hashable { case orb, controls }

    let voice: ChatVoice
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    @Environment(\.openSettings) private var openSettings
    @Environment(VoiceCompanionModel.self) private var companion: VoiceCompanionModel?
    @FocusState private var focus: Focus?
    @State private var isOver = false
    @State private var showsControls = false
    @State private var showsOwnTimeline = false

    /// This orb has the timeline of the menu command too. With two fields in the
    /// window, only the field of the voice does.
    private var showsTimeline: Binding<Bool> {
        let isMine = voice.isHere || companion?.fields.count == 1
        return Binding(
            get: { showsOwnTimeline || (isMine && companion?.showsTimeline == true) },
            set: {
                showsOwnTimeline = $0
                if !$0, isMine { companion?.showsTimeline = false }
            })
    }

    private var wantsControls: Bool { voice.isLive && (isOver || focus != nil) }

    var body: some View {
        Button(action: voice.press) {
            drawing
                .rafuFrame(width: 28, height: 26)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .focused($focus, equals: .orb)
        .disabled(voice.isOff)
        .help(voice.help)
        .accessibilityLabel(voice.isLive ? "Rafu voice: \(voice.state.word)" : "Talk to Rafu")
        .accessibilityValue(voice.state.accessibilityLabel)
        .accessibilityHint(voice.help)
        .accessibilityAction(named: "Show Voice Timeline") { showsTimeline.wrappedValue = true }
        .accessibilityAction(named: "Voice Settings", settings)
        .accessibilityAction(named: "End Voice Session", end)
        .contextMenu { menu }
        .popover(isPresented: showsTimeline, arrowEdge: .top) {
            VoiceTimelinePopover(session: voice.session).rafuTypeScope()
        }
        .onHover { isOver = $0 }
        .overlay(alignment: .bottomTrailing) {
            if showsControls {
                controls
                    .fixedSize()
                    .offset(x: 4, y: -28)
                    .transition(.opacity)
            }
        }
        .task(id: wantsControls) { await settle() }
        .rafuAnimateOnce(.easeOut(duration: 0.12), value: showsControls)
    }

    @ViewBuilder
    private var drawing: some View {
        ZStack {
            if voice.isLive { ChatVoiceLevelRing(voice: voice) }
            if voice.isHere, voice.state != .idle {
                VoiceLiveOrb(session: voice.session, size: ChatVoice.orbSize, isCompact: true)
                    .offset(y: 1)
            } else {
                ChatVoiceRestingOrb().offset(y: 1)
            }
            if let glyph = voice.glyph {
                Image(systemName: glyph)
                    .font(.rafu(10, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let badge = voice.badge {
                Image(systemName: badge)
                    .font(.rafu(7, weight: .bold))
                    .foregroundStyle(
                        voice.state == .paused ? theme.palette.textPrimary : style.mark(.warning)
                    )
                    .frame(width: 13, height: 13)
                    .background(theme.palette.elevatedBackground, in: .circle)
                    .overlay(Circle().strokeBorder(theme.palette.borderStrong))
                    .offset(x: 2, y: 2)
            }
        }
        .opacity(voice.isOff ? 0.55 : 1)
    }

    /// 150 ms after the pointer arrives, and 300 ms after it leaves.
    private func settle() async {
        let isWanted = wantsControls
        let delay: Duration = isWanted ? .milliseconds(150) : .milliseconds(300)
        do { try await Task.sleep(for: delay) } catch { return }
        showsControls = isWanted
    }

    private var controls: some View {
        HStack(spacing: 0) {
            if voice.state == .speaking {
                RafuIconButton(
                    "Stop Speaking", icon: "speaker.slash", tooltip: "Stop Speaking", size: 24
                ) { voice.session.stopSpeaking() }
            }
            RafuIconButton(
                "Show Voice Timeline", icon: "list.bullet.rectangle",
                tooltip: "Show Voice Timeline", size: 24
            ) { showsTimeline.wrappedValue = true }
            RafuIconButton(
                "Voice Settings", icon: "gearshape", tooltip: "Voice Settings", size: 24,
                action: settings)
            RafuIconButton(
                "End Voice Session", icon: "xmark", tooltip: "End Voice Session", size: 24,
                action: end)
        }
        .focused($focus, equals: .controls)
        .padding(3)
        .background(theme.palette.elevatedBackground, in: .capsule)
        .overlay(Capsule().strokeBorder(theme.palette.borderStrong).allowsHitTesting(false))
        .onHover { isOver = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rafu voice controls")
    }

    @ViewBuilder
    private var menu: some View {
        if !voice.isOff {
            Button(voice.isLive ? voice.help : "Start Listening", action: voice.press)
        }
        Button("Show Voice Timeline") { showsTimeline.wrappedValue = true }
        Button("Voice Settings…", action: settings)
        if voice.isLive { Button("End Voice Session", action: end) }
    }

    private func settings() {
        SettingsPaneRouter.shared.request(.voice)
        openSettings()
    }

    private func end() {
        let session = voice.session
        Task { await session.close(reason: .user) }
    }
}

/// The orb with no session: one still frame.
private struct ChatVoiceRestingOrb: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// Clear glass: the microphone in front of it must be easy to read.
    private static let pose: VoiceOrbFrame = {
        var frame = VoiceOrbFrame()
        var expression = VoiceOrbExpression()
        expression.glow = 0.15
        frame.drawn.expression = expression
        return frame
    }()

    var body: some View {
        VoiceOrbView(
            frame: Self.pose,
            palette: VoiceOrbPalette(
                theme: theme, increaseContrast: contrast == .increased,
                reduceTransparency: reduceTransparency),
            size: ChatVoice.orbSize, showsFace: false, showsBadge: false)
    }
}

/// The ring follows the voice. It is alone in a view, because the level changes
/// about 17 times each second.
private struct ChatVoiceLevelRing: View {
    let voice: ChatVoice
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuMotionAllowed) private var motionAllowed
    @Environment(\.rafuReduceMotion) private var reduceMotion

    var body: some View {
        let level = level
        let isMoving = motionAllowed && !reduceMotion
        Circle()
            .strokeBorder(
                VoiceOrbPalette.seaGlass.mix(with: theme.palette.info, by: 0.25), lineWidth: 1.5
            )
            .frame(width: 26, height: 26)
            .scaleEffect(isMoving ? 1.05 + level * 0.25 : 1.05)
            .opacity(isMoving ? level * 0.85 : voice.session.isMicOpen ? 0.6 : 0)
            .accessibilityHidden(true)
    }

    private var level: Double {
        switch voice.state {
        case .listeningHeld, .listeningLatched: min(1, voice.session.inputLevel)
        default: 0
        }
    }
}
