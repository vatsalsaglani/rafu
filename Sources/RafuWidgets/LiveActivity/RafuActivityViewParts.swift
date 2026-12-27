// Small view parts of the Live Activity: art, agent marks, rings, bars and
// button labels. Plain shapes and small bitmaps only, so the extension
// stays far under its memory limit. Compiled only with the macOS 27.3 SDK
// and not with `-Xswiftc -DRAFU_NO_LIVE_ACTIVITY`.
#if canImport(ActivityKit, _version: 313.3) && !RAFU_NO_LIVE_ACTIVITY
    import ImageIO
    import RafuWidgetShared
    import SwiftUI

    // MARK: - Art

    /// Reads the PNG files that the build puts in
    /// `RafuWidgets.appex/Contents/Resources` (names in `RafuActivityArt`).
    /// WidgetKit shows an SVG drawn through `NSImage` as a grey
    /// placeholder, so the views draw these bitmaps as a `CGImage`. No cache:
    /// each file is 96 px and read only when a view draws it.
    enum WidgetArt {
        static func image(named name: String) -> CGImage? {
            guard
                let url = Bundle.main.url(
                    forResource: name, withExtension: RafuActivityArt.fileExtension),
                let source = CGImageSourceCreateWithURL(url as CFURL, nil)
            else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
    }

    /// Full-colour Rafu art (a mascot face, the app icon seam). Draws the
    /// first file that is there, or nothing.
    struct RafuArtImage: View {
        let files: [String]
        let size: CGFloat

        init(file: String, size: CGFloat) { self.init(files: [file], size: size) }

        init(files: [String], size: CGFloat) {
            self.files = files
            self.size = size
        }

        var body: some View {
            if let image = files.lazy.compactMap(WidgetArt.image(named:)).first {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
            } else {
                Color.clear.frame(width: size, height: size)
            }
        }
    }

    /// The mascot face for the state on screen: the ball of yarn, or the
    /// vector art with Increase Contrast or without its picture.
    struct MascotFace: View {
        let file: String
        let size: CGFloat
        @Environment(\.colorSchemeContrast) private var contrast

        init(state: RafuActivityState, size: CGFloat = 20) {
            self.init(file: RafuActivityArt.mascotFile(for: state), size: size)
        }

        init(file: String, size: CGFloat) {
            self.file = file
            self.size = size
        }

        var body: some View {
            RafuArtImage(
                files: RafuActivityArt.mascotChoices(
                    for: file, increasedContrast: contrast == .increased), size: size)
        }
    }

    /// A monochrome agent mark (template image, takes the foreground
    /// style), or the first letter of the agent's name when the agent has
    /// no mark or the file is missing.
    struct AgentMark: View {
        let agentID: String
        let size: CGFloat

        var body: some View {
            if let file = RafuActivityArt.markFile(forAgentID: agentID),
                let image = WidgetArt.image(named: file)
            {
                Image(decorative: image, scale: 2)
                    .resizable()
                    .renderingMode(.template)
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: size, height: size)
            } else {
                Text(RafuActivityArt.fallbackLetter(forAgentID: agentID))
                    .font(.system(size: size * 0.8, weight: .bold))
                    .frame(width: size, height: size)
            }
        }
    }

    /// The user's name beside the mascot face, or `nil` for no name (the
    /// default). The extension applies the app's rule again.
    enum RafuWordmark {
        static func text(for state: RafuActivityState) -> String? {
            RafuActivityWordmark.sanitized(state.wordmark ?? "")
        }
    }

    // MARK: - Colour

    enum ActivityInk {
        /// The agent's colour for rings and bars.
        static func agent(_ id: String) -> Color {
            switch RafuActivityPresentation.baseAgentID(id) {
            case "claudeCode", "claude": Color(red: 0.85, green: 0.47, blue: 0.34)
            case "codex": Color(red: 0.25, green: 0.72, blue: 0.55)
            case "grokBuild", "grok": Color(red: 0.62, green: 0.56, blue: 0.98)
            default: Color(red: 0.35, green: 0.60, blue: 0.98)
            }
        }

        /// The colour of a percentage text or bar at a warning level.
        static func level(_ level: RafuActivityPresentation.UsageLevel, normal: Color) -> Color {
            switch level {
            case .normal: normal
            case .warning: .orange
            case .critical: .red
            }
        }
    }

    // MARK: - Usage shapes

    /// One ring: a quiet track and the used part.
    struct UsageRing: View {
        let used: Int?
        let color: Color
        let width: CGFloat

        var body: some View {
            ZStack {
                Circle().stroke(Color.white.opacity(0.14), lineWidth: width)
                if let used {
                    Circle()
                        .trim(from: 0, to: CGFloat(min(max(used, 0), 100)) / 100)
                        .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
        }
    }

    /// The session ring outside and the weekly ring inside.
    struct UsageRingPair: View {
        let agent: RafuActivityState.UsagePart.Agent
        let size: CGFloat

        var body: some View {
            let ink = ActivityInk.agent(agent.id)
            ZStack {
                UsageRing(used: agent.session, color: ink, width: size * 0.11)
                UsageRing(used: agent.weekly, color: ink.opacity(0.55), width: size * 0.11)
                    .padding(size * 0.17)
            }
            .frame(width: size, height: size)
            .opacity(agent.stale ? 0.5 : 1)
        }
    }

    /// A horizontal bar for one window on the Focus page.
    struct UsageBar: View {
        let used: Int
        let color: Color
        let height: CGFloat

        var body: some View {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(color).frame(
                        width: max(
                            height, geometry.size.width * CGFloat(min(max(used, 0), 100)) / 100))
                }
            }
            .frame(height: height)
        }
    }

    /// The warning glyph beside a percentage: a triangle at 80, an octagon
    /// at 95. The level is never colour only.
    struct UsageWarningGlyph: View {
        let used: Int?

        var body: some View {
            if let used {
                let level = RafuActivityPresentation.usageLevel(used: used)
                switch level {
                case .normal: EmptyView()
                case .warning:
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(ActivityInk.level(level, normal: .primary))
                case .critical:
                    Image(systemName: "exclamationmark.octagon.fill")
                        .foregroundStyle(ActivityInk.level(level, normal: .primary))
                }
            }
        }
    }

    /// The four mini session bars of the compact island. At 95 or more a bar
    /// is red and has a cap mark on top.
    struct CompactUsageBars: View {
        let usage: RafuActivityState.UsagePart
        var height: CGFloat = 16

        private let barWidth: CGFloat = 4

        var body: some View {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(RafuActivityPresentation.compactBars(for: usage), id: \.agentID) { bar in
                    ZStack(alignment: .bottom) {
                        Capsule().fill(Color.white.opacity(0.35))
                            .frame(width: barWidth, height: height)
                        Capsule()
                            .fill(
                                ActivityInk.level(bar.level, normal: ActivityInk.agent(bar.agentID))
                            )
                            .frame(
                                width: barWidth,
                                height: RafuActivityPresentation.compactBarFillHeight(
                                    fraction: bar.fraction, height: height))
                    }
                    .overlay(alignment: .top) {
                        if bar.level.hasCapMark {
                            Capsule().fill(Color.white).frame(width: 7, height: 2).offset(y: -2)
                        }
                    }
                }
            }
            .frame(height: height + 2, alignment: .bottom)
        }
    }

    /// The time to a reset in words, at most two fields and no seconds
    /// ("5 days, 9 hours", "4 hours, 12 minutes", "45 minutes"). The system
    /// updates it live. Nothing when the reset is unknown or already passed
    /// at `writtenAt`. (`Text(timerInterval:)` showed "129:11:25".)
    struct ActivityResetCountdown: View {
        let reset: Date?
        let writtenAt: Date

        var body: some View {
            if let reset, reset > writtenAt {
                Text(
                    .currentDate,
                    format: SystemFormatStyle.DateOffset(
                        to: reset, allowedFields: [.day, .hour, .minute], maxFieldCount: 2,
                        sign: .never))
            }
        }
    }

    // MARK: - Buttons

    /// A quiet grey label for a plain button: text, an icon, or both.
    struct QuietButtonLabel: View {
        var text: String?
        var systemImage: String?

        var body: some View {
            HStack(spacing: 4) {
                if let text { Text(text) }
                if let systemImage { Image(systemName: systemImage) }
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
    }

    /// A pill label. `strong` is the white pill (Allow and Stop only);
    /// otherwise a quiet grey pill. Never a blue filled button.
    struct PillLabel: View {
        let text: String
        let strong: Bool

        var body: some View {
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(strong ? Color.black : Color.white.opacity(0.85))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(strong ? Color.white : Color.white.opacity(0.12)))
                .contentShape(Capsule())
        }
    }
#endif
