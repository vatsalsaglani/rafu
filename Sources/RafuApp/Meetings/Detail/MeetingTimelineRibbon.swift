import RafuCore
import SwiftUI

/// The conversation map under the meeting header: who spoke when over the
/// whole meeting. Each slice of time is one bar in the speaker's colour,
/// taller when the slice has more speech. A diamond (decision) or a circle
/// (action item) above the bars marks a key moment of the summary.
///
/// The pointer reads the time and the speaker; a click goes to that line of
/// the transcript. The moments are real buttons, and the summary and the
/// citation chips give the same jumps, so the map is never the only path.
struct MeetingTimelineRibbon: View {
    let model: MeetingDetailModel
    let timeline: MeetingTimelineModel
    let onJump: (MeetingTurnID) -> Void

    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hoverFraction: Double?

    static let barsHeight: CGFloat = 26
    static let markersHeight: CGFloat = 12

    var body: some View {
        let badges = model.badges
        let moments = MeetingMoments.timed(model.moments)
        VStack(alignment: .leading, spacing: 3) {
            if !moments.isEmpty {
                MeetingTimelineMarkers(
                    moments: moments, timeline: timeline, onJump: onJump
                )
                .frame(height: Self.markersHeight)
            }
            bars(badges: badges)
                .frame(height: Self.barsHeight)
            footer
        }
        .accessibilityElement(children: .contain)
    }

    private func bars(badges: [MeetingSpeakerLabel: MeetingSpeakerBadge]) -> some View {
        // The colours are read here, on the main actor; the drawing closure
        // gets plain values.
        let inks = badges.mapValues { MeetingSpeakerInk.color($0.tone, theme: theme) }
        let columns = timeline.columns
        let quiet = contrast == .increased ? theme.palette.borderStrong : theme.palette.borderSubtle
        let cursor = theme.palette.textSecondary
        let mark = theme.palette.accent
        let hover = hoverFraction
        let marked = model.highlightedTime.flatMap {
            MeetingTimeline.fraction(of: $0, in: timeline)
        }
        return GeometryReader { proxy in
            Canvas { context, size in
                guard !columns.isEmpty else { return }
                let step = size.width / CGFloat(columns.count)
                let barWidth = max(1, step - 1.5)
                let middle = size.height / 2
                for (index, column) in columns.enumerated() {
                    let x = CGFloat(index) * step + (step - barWidth) / 2
                    guard let speaker = column.speaker, let ink = inks[speaker] else {
                        let rect = CGRect(x: x, y: middle - 0.75, width: barWidth, height: 1.5)
                        context.fill(
                            Path(roundedRect: rect, cornerRadius: 0.75), with: .color(quiet))
                        continue
                    }
                    let height = 4 + (size.height - 4) * CGFloat(column.density.squareRoot())
                    let rect = CGRect(
                        x: x, y: middle - height / 2, width: barWidth, height: height)
                    context.fill(
                        Path(roundedRect: rect, cornerRadius: min(barWidth / 2, 1.5)),
                        with: .color(ink))
                }
                if let marked {
                    let rect = CGRect(
                        x: min(max(size.width * marked - 1, 0), size.width - 2), y: 0, width: 2,
                        height: size.height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(mark))
                }
                if let hover {
                    let rect = CGRect(
                        x: min(max(size.width * hover - 0.5, 0), size.width - 1), y: 0, width: 1,
                        height: size.height)
                    context.fill(Path(rect), with: .color(cursor))
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    hoverFraction =
                        proxy.size.width > 0
                        ? min(max(point.x / proxy.size.width, 0), 1) : nil
                case .ended:
                    hoverFraction = nil
                }
            }
            .gesture(
                SpatialTapGesture().onEnded { value in
                    guard proxy.size.width > 0 else { return }
                    let fraction = min(max(value.location.x / proxy.size.width, 0), 1)
                    if let turn = MeetingTimeline.target(atFraction: fraction, in: timeline) {
                        onJump(turn)
                    }
                }
            )
        }
        .help("Who spoke when. Click to go to that line.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Conversation map")
        .accessibilityValue(
            MeetingTimeline.accessibilityValue(
                speakers: model.overview?.shownSpeakers ?? [], names: model.names))
    }

    /// The start, the pointer's time and speaker, and the length.
    private var footer: some View {
        HStack(spacing: RafuMetrics.space2) {
            Text(MeetingsFormat.clock(0))
            Spacer(minLength: RafuMetrics.space2)
            if let hoverFraction,
                let label = MeetingTimeline.hoverLabel(
                    atFraction: hoverFraction, in: timeline, names: model.names)
            {
                Text(label)
                    .foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: RafuMetrics.space2)
            }
            Text(MeetingsFormat.clock(timeline.duration))
        }
        .font(.rafu(10).monospacedDigit())
        .foregroundStyle(theme.palette.textMuted)
        .accessibilityHidden(true)
    }
}

/// The key moments above the map: one small button for each decision and
/// action item, at its time. The help tag and the spoken label give the
/// text.
private struct MeetingTimelineMarkers: View {
    let moments: [MeetingMoment]
    let timeline: MeetingTimelineModel
    let onJump: (MeetingTurnID) -> Void

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        GeometryReader { proxy in
            ForEach(moments) { moment in
                if let turn = moment.turn, let time = moment.time,
                    let fraction = MeetingTimeline.fraction(of: time, in: timeline)
                {
                    Button {
                        onJump(turn)
                    } label: {
                        Image(systemName: moment.kind.symbol)
                            .font(.rafu(moment.kind == .decision ? 7 : 6))
                            .foregroundStyle(
                                moment.kind == .decision
                                    ? theme.palette.accent : theme.palette.textSecondary
                            )
                            .frame(width: 14, height: proxy.size.height)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(MeetingMoments.helpText(moment))
                    .accessibilityLabel(MeetingMoments.accessibilityLabel(moment))
                    .position(
                        x: min(max(proxy.size.width * fraction, 7), max(proxy.size.width - 7, 7)),
                        y: proxy.size.height / 2)
                }
            }
        }
    }
}
