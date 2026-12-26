import RafuCore
import SwiftUI

// The content of a meeting that is not ready: the live body while it
// records, the processing view after Stop, and the failed view when
// processing stopped. The Meetings window and the meeting tab both show
// these, so a tab never sends the user to the window.

/// The page header of a status view: the meeting title, 20 pt semibold.
private struct MeetingStatusTitle: View {
    let title: String
    var isCentred = false

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Text(title)
            .font(.rafu(20, weight: .semibold))
            .foregroundStyle(theme.palette.textPrimary)
            .lineLimit(2)
            .multilineTextAlignment(isCentred ? .center : .leading)
            .textSelection(.enabled)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A status card: card fill, a hairline border and the dense card radius.
private struct MeetingStatusCardSurface: ViewModifier {
    var padding: CGFloat = RafuMetrics.space4

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                theme.palette.cardBackground,
                in: RoundedRectangle(cornerRadius: RafuMetrics.radiusDenseCard, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusDenseCard, style: .continuous)
                    .strokeBorder(
                        contrast == .increased
                            ? theme.palette.borderStrong : theme.palette.borderSubtle,
                        lineWidth: RafuMetrics.hairline)
            )
    }
}

// MARK: - Live

/// The content for the meeting that records: the state and the large
/// timer with Pause and Stop, the Me and Them sound lanes, the microphone,
/// each warning, and the live lines. This is the only view that reads the
/// live turns; they stay in the session model.
struct MeetingLiveBody: View {
    let session: MeetingsSessionModel
    let commands: MeetingsWindowCommands
    /// The stored title, when the list has the meeting.
    let title: String?

    @Environment(\.rafuTheme) private var theme

    static let textColumnWidth: CGFloat = 680

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space4) {
            header
            lanes
            let warnings = MeetingsWindowPresentation.warningRows(session.warnings)
            if !warnings.isEmpty {
                VStack(alignment: .leading, spacing: RafuMetrics.space2) {
                    ForEach(warnings) { row in
                        MeetingLiveWarningRow(row: row)
                    }
                }
                .frame(maxWidth: Self.textColumnWidth, alignment: .leading)
            }
            HStack(spacing: RafuMetrics.space2) {
                MeetingSectionLabel(
                    title: MeetingsWindowPresentation.liveTextLine(
                        engine: session.liveTextEngine, note: session.liveTextNote
                    ).uppercased())
                Spacer(minLength: RafuMetrics.space2)
                Text("Preview. Rafu writes the final text after you stop.")
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textMuted)
                    .lineLimit(1)
            }
            .frame(maxWidth: Self.textColumnWidth, alignment: .leading)
            .padding(.top, RafuMetrics.space1)
            MeetingLiveTurnList(turns: session.liveTurns)
                .frame(maxWidth: Self.textColumnWidth, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(RafuMetrics.space5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// The state word, the large timer and the title on the left; Pause and
    /// Stop on the right.
    private var header: some View {
        HStack(alignment: .center, spacing: RafuMetrics.space4) {
            VStack(alignment: .leading, spacing: RafuMetrics.space1) {
                if let header = MeetingsWindowPresentation.liveHeader(session.recorderState) {
                    MeetingLiveStateBadge(header: header)
                }
                Text(MeetingsFormat.clock(session.liveElapsed))
                    .font(.rafu(40, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(theme.palette.textPrimary)
                    .accessibilityLabel(
                        "Recorded time \(MeetingsFormat.spokenDuration(session.liveElapsed))")
                Text(displayTitle)
                    .font(.rafu(13, weight: .medium))
                    .foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: RafuMetrics.space2)
            controls
        }
        .frame(maxWidth: Self.textColumnWidth, alignment: .leading)
    }

    /// The two sound lanes and the microphone in one card.
    private var lanes: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space3) {
            MeetingLiveLane(
                levels: session.levels, track: .me, isRunning: isRecording)
            MeetingLiveLane(
                levels: session.levels, track: .them, isRunning: isRecording)
            Label {
                Text("Microphone: \(session.microphoneName ?? "None found")")
            } icon: {
                Image(systemName: "mic")
            }
            .font(.rafu(11))
            .foregroundStyle(theme.palette.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(MeetingStatusCardSurface(padding: RafuMetrics.space3))
        .frame(maxWidth: Self.textColumnWidth, alignment: .leading)
    }

    private var isRecording: Bool {
        if case .recording = session.recorderState { return true }
        return false
    }

    private var displayTitle: String {
        if !session.liveTitle.isEmpty { return session.liveTitle }
        if let title, !title.isEmpty { return title }
        return "New recording"
    }

    @ViewBuilder
    private var controls: some View {
        switch session.recorderState {
        case .recording:
            HStack(spacing: RafuMetrics.space2) {
                pauseOrResume("Pause", "pause.fill", help: "Pause the recording", commands.pause)
                stopButton
            }
        case .paused:
            HStack(spacing: RafuMetrics.space2) {
                pauseOrResume(
                    "Resume", "play.fill", help: "Resume the recording", commands.resume)
                stopButton
            }
        case .idle, .starting, .stopping, .problem:
            EmptyView()
        }
    }

    private var stopButton: some View {
        Button(action: commands.stop) {
            Label("Stop", systemImage: "stop.fill")
        }
        .buttonStyle(RafuProminentButtonStyle())
        .help("Stop the recording. Rafu then writes the final text.")
    }

    private func pauseOrResume(
        _ title: String, _ symbol: String, help: String, _ action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
        }
        .buttonStyle(RafuSecondaryButtonStyle())
        .help(help)
    }
}

/// "● Recording", "❚❚ Paused", "Starting…", "Stopping…". The dot pulses
/// only while it records, and never with Reduce Motion.
private struct MeetingLiveStateBadge: View {
    let header: MeetingsLiveHeader

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Label {
            Text(header.word.uppercased())
                .kerning(0.5)
        } icon: {
            Image(systemName: header.symbol)
                .foregroundStyle(
                    header.isRecording ? theme.palette.error : theme.palette.textSecondary
                )
                .symbolEffect(
                    .pulse, options: .repeating, isActive: header.isRecording && !reduceMotion)
        }
        .font(.rafu(11, weight: .semibold))
        .foregroundStyle(theme.palette.textSecondary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(header.word)
    }
}

/// One sound lane: the avatar, the word, and the last six seconds of the
/// level as bars that move left while the recording runs. Only this view
/// reads the levels, so the rest of the view does not redraw ten times a
/// second. With Reduce Motion it is one still level bar.
private struct MeetingLiveLane: View {
    let levels: MeetingsLevelsModel
    let track: MeetingTrack
    /// True while the recording runs (not paused): the lane moves.
    let isRunning: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.rafuTheme) private var theme
    @State private var history = MeetingLevelHistory()

    static let laneHeight: CGFloat = 26
    /// The level is read this often, as the session writes it.
    static let sampleInterval: Duration = .milliseconds(100)

    private var level: Double {
        min(max(track == .me ? levels.me : levels.them, 0), 1)
    }

    private var badge: MeetingSpeakerBadge {
        MeetingLiveBadge.badge(for: track == .me ? .me : .them)
    }

    var body: some View {
        let badge = badge
        let ink = MeetingSpeakerInk.color(badge.tone, theme: theme)
        HStack(spacing: RafuMetrics.space2) {
            MeetingSpeakerAvatar(badge: badge, size: 22)
            Text(MeetingsWindowPresentation.speakerWord(track))
                .font(.rafu(12, weight: .semibold))
                .foregroundStyle(theme.palette.textSecondary)
                .frame(width: 38, alignment: .leading)
            if reduceMotion {
                stillMeter(ink: ink)
            } else {
                bars(ink: ink)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(MeetingsWindowPresentation.speakerWord(track)) level")
        .accessibilityValue(
            MeetingsWindowPresentation.meterAccessibilityValue(track: track, level: level)
        )
        .task(id: isRunning && !reduceMotion) {
            guard isRunning, !reduceMotion else { return }
            while !Task.isCancelled {
                history.push(track == .me ? levels.me : levels.them)
                try? await Task.sleep(for: Self.sampleInterval)
            }
        }
    }

    /// The moving bars: the newest level is the last bar on the right, and
    /// older bars fade.
    private func bars(ink: Color) -> some View {
        let values = history.padded
        let quiet = theme.palette.borderSubtle
        return Canvas { context, size in
            guard !values.isEmpty else { return }
            let step = size.width / CGFloat(values.count)
            let barWidth = max(1.5, min(step - 2, 4))
            let middle = size.height / 2
            for (index, value) in values.enumerated() {
                let height = MeetingLevelHistory.barHeight(
                    level: value, maximum: size.height, minimum: 2)
                let rect = CGRect(
                    x: CGFloat(index) * step + (step - barWidth) / 2, y: middle - height / 2,
                    width: barWidth, height: height)
                let age = Double(index + 1) / Double(values.count)
                let color = value > 0.01 ? ink.opacity(0.3 + 0.7 * age) : quiet
                context.fill(
                    Path(roundedRect: rect, cornerRadius: barWidth / 2), with: .color(color))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.laneHeight)
    }

    /// Reduce Motion: one bar that shows the level now.
    private func stillMeter(ink: Color) -> some View {
        Capsule()
            .fill(theme.palette.chipBackground)
            .frame(maxWidth: .infinity)
            .frame(height: 6)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    Capsule().fill(ink).frame(width: proxy.size.width * level)
                }
            }
            .frame(height: Self.laneHeight)
    }
}

/// The avatars of the live view. The live text cannot tell the far speakers
/// apart, so "Them" is a track here, not a speaker that waits for a name:
/// its avatar has no dashed edge.
private enum MeetingLiveBadge {
    static func badge(for label: MeetingSpeakerLabel) -> MeetingSpeakerBadge {
        var badge = MeetingSpeakerIdentity.badge(
            for: label, in: [.me, .them], names: MeetingSpeakerNames())
        badge.isUnnamed = false
        return badge
    }
}

/// One warning: its symbol and message, always visible.
private struct MeetingLiveWarningRow: View {
    let row: MeetingsWarningRow

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Label {
            Text(row.message)
                .foregroundStyle(theme.palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: row.symbol)
                .foregroundStyle(theme.palette.warning)
        }
        .font(.rafu(13))
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(MeetingStatusCardSurface(padding: RafuMetrics.space3))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Warning: \(row.message)")
    }
}

/// The live lines. It follows the newest line unless the user scrolled up.
/// Before the first line it says that the text comes.
private struct MeetingLiveTurnList: View {
    let turns: [MeetingLiveTurn]

    @Environment(\.rafuTheme) private var theme
    @State private var followsNewest = true

    var body: some View {
        if turns.isEmpty {
            Text("The words show here when someone speaks.")
                .font(.rafu(13))
                .foregroundStyle(theme.palette.textMuted)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            list
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: RafuMetrics.space4) {
                    ForEach(turns) { turn in
                        MeetingLiveTurnRow(turn: turn)
                            .id(turn.id)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, RafuMetrics.space1)
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height
                    >= geometry.contentSize.height - 24
            } action: { _, atBottom in
                followsNewest = atBottom
            }
            .onChange(of: turns.last) { _, last in
                guard followsNewest, let last else { return }
                proxy.scrollTo(last.id, anchor: .bottom)
            }
        }
    }
}

/// One live line in the transcript style: the avatar in the margin, the
/// speaker and the time on one line, the text below.
private struct MeetingLiveTurnRow: View {
    let turn: MeetingLiveTurn

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let badge = MeetingLiveBadge.badge(for: turn.speaker)
        HStack(alignment: .top, spacing: RafuMetrics.space3) {
            MeetingSpeakerAvatar(badge: badge, size: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space2) {
                    Text(MeetingsWindowPresentation.speakerWord(turn.track))
                        .font(.rafu(13, weight: .semibold))
                        .foregroundStyle(MeetingSpeakerInk.color(badge.tone, theme: theme))
                    Text(MeetingsFormat.clock(turn.start))
                        .font(.rafu(11).monospacedDigit())
                        .foregroundStyle(theme.palette.textMuted)
                }
                Text(turn.text)
                    .font(.rafu(14))
                    .lineSpacing(5)
                    .foregroundStyle(
                        turn.isVolatile ? theme.palette.textSecondary : theme.palette.textPrimary
                    )
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Processing

/// The content after Stop, in the middle of the view: the title, the step
/// in words, the bar, the three steps joined by a line, one line that says
/// the user can go on, and Cancel.
struct MeetingProcessingCard: View {
    let title: String
    let progress: MeetingsProcessingProgress
    let onCancel: () -> Void

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(spacing: RafuMetrics.space5) {
            VStack(spacing: RafuMetrics.space2) {
                MeetingStatusTitle(title: title, isCentred: true)
                Text(progress.label)
                    .font(.rafu(13, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.palette.textSecondary)
                    .accessibilityHidden(true)
            }
            VStack(spacing: RafuMetrics.space4) {
                bar
                MeetingProcessingStepper(stages: progress.stages)
                if progress.showsModelNote {
                    Text(MeetingsStatePresentation.modelNote)
                        .font(.rafu(12))
                        .foregroundStyle(theme.palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity)
            .modifier(MeetingStatusCardSurface(padding: RafuMetrics.space5))
            VStack(spacing: RafuMetrics.space3) {
                Text("You can start a new recording while Rafu writes this one.")
                    .font(.rafu(12))
                    .foregroundStyle(theme.palette.textMuted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Cancel", action: onCancel)
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .help("Stop processing. The audio is kept.")
            }
        }
        .frame(maxWidth: 460)
        .padding(RafuMetrics.space5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var bar: some View {
        if let fraction = progress.fraction {
            ProgressView(value: fraction)
                .progressViewStyle(.linear)
                .tint(theme.palette.accent)
                .accessibilityLabel(progress.stepTitle)
                .accessibilityValue(MeetingsFormat.spokenPercent(fraction))
        } else {
            ProgressView()
                .progressViewStyle(.linear)
                .tint(theme.palette.accent)
                .accessibilityLabel(progress.label)
        }
    }
}

/// The three steps side by side, joined by a line. A check is a done step,
/// a turning ring is the step that runs, an empty circle is a step to
/// come. The words say the same, so colour is never the only cue.
private struct MeetingProcessingStepper: View {
    let stages: [MeetingsProcessingStage]

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(stages.enumerated()), id: \.element.id) { index, stage in
                VStack(spacing: RafuMetrics.space2) {
                    HStack(spacing: 0) {
                        connector(
                            isShown: index > 0,
                            isDone: index > 0 && stages[index - 1].progress == .done)
                        MeetingProcessingStageMark(stage: stage)
                            .padding(.horizontal, RafuMetrics.space1)
                        connector(
                            isShown: index < stages.count - 1, isDone: stage.progress == .done)
                    }
                    Text(stage.title)
                        .font(
                            .rafu(12, weight: stage.progress == .current ? .semibold : .regular)
                        )
                        .foregroundStyle(
                            stage.progress == .waiting
                                ? theme.palette.textMuted : theme.palette.textPrimary
                        )
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(stage.title), \(Self.spokenProgress(stage.progress))")
            }
        }
    }

    /// A square-ended line, so the two halves between two steps join with
    /// no seam.
    private func connector(isShown: Bool, isDone: Bool) -> some View {
        Rectangle()
            .fill(isDone ? theme.palette.success : theme.palette.borderSubtle)
            .frame(height: 2)
            .frame(maxWidth: .infinity)
            .opacity(isShown ? 1 : 0)
    }

    static func spokenProgress(_ progress: MeetingsProcessingStage.Progress) -> String {
        switch progress {
        case .done: "done"
        case .current: "in progress"
        case .waiting: "waiting"
        }
    }
}

/// The mark of one step.
private struct MeetingProcessingStageMark: View {
    let stage: MeetingsProcessingStage

    @Environment(\.rafuTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: stage.symbol)
            .font(.rafu(17, weight: .medium))
            .foregroundStyle(color)
            .symbolEffect(
                .rotate, options: .repeating, isActive: stage.progress == .current && !reduceMotion
            )
            .frame(width: 22, height: 22)
    }

    private var color: Color {
        switch stage.progress {
        case .done: theme.palette.success
        case .current: theme.palette.accent
        case .waiting: theme.palette.textMuted
        }
    }
}

// MARK: - Failed

/// The content when processing stopped, in the middle of the view: the
/// title, the reason, "The audio is kept.", "Try Again" and "Delete…".
struct MeetingFailedCard: View {
    let title: String
    let reason: MeetingsFailureReason
    let canDelete: Bool
    let onRetry: () -> Void
    let onDelete: () -> Void

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(spacing: RafuMetrics.space5) {
            MeetingStatusTitle(title: title, isCentred: true)
            VStack(spacing: RafuMetrics.space3) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.rafu(22))
                    .foregroundStyle(theme.palette.warning)
                    .accessibilityHidden(true)
                VStack(spacing: RafuMetrics.space1) {
                    Text(MeetingsStatePresentation.failedTitle)
                        .font(.rafu(14, weight: .semibold))
                        .foregroundStyle(theme.palette.textPrimary)
                    Text(reason.sentence + " " + MeetingsStatePresentation.audioKept)
                        .font(.rafu(13))
                        .foregroundStyle(theme.palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                HStack(spacing: RafuMetrics.space2) {
                    Button("Delete…", action: onDelete)
                        .buttonStyle(RafuSecondaryButtonStyle())
                        .disabled(!canDelete)
                        .help("Delete this meeting")
                    Button("Try Again", action: onRetry)
                        .buttonStyle(RafuProminentButtonStyle())
                        .help("Write the text from the kept audio again")
                }
                .padding(.top, RafuMetrics.space1)
            }
            .frame(maxWidth: .infinity)
            .modifier(MeetingStatusCardSurface(padding: RafuMetrics.space5))
        }
        .frame(maxWidth: 460)
        .padding(RafuMetrics.space5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
