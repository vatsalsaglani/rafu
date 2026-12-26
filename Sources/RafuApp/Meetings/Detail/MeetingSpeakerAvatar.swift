import RafuCore
import SwiftUI

/// Turns a speaker's colour role into a colour of the theme. The far
/// speakers take the theme's syntax colours: each theme has them, they read
/// on the editor background, and they differ from each other. A hex string
/// is parsed one time and kept, so no view body parses colours.
enum MeetingSpeakerInk {
    private static var parsed: [String: Color] = [:]

    static func color(_ tone: MeetingSpeakerTone, theme: RafuTheme) -> Color {
        guard let key = tone.syntaxKey, let hex = theme.syntax[key]?.color else {
            return fallback(tone, palette: theme.palette)
        }
        if let known = parsed[hex] { return known }
        let color = Color(rafuHex: hex)
        parsed[hex] = color
        return color
    }

    /// A theme with no such syntax token takes a status colour.
    private static func fallback(_ tone: MeetingSpeakerTone, palette: RafuThemePalette) -> Color {
        switch tone {
        case .accent: palette.accent
        case .type: palette.info
        case .string: palette.success
        case .keyword: palette.gitConflict
        case .function: palette.remoteIndicator
        case .number: palette.warning
        }
    }
}

/// The avatar of one speaker: the initials on a soft wash of the speaker's
/// colour. A speaker with no name has a dashed edge. The name always shows
/// beside it, so the avatar is hidden from VoiceOver.
struct MeetingSpeakerAvatar: View {
    let badge: MeetingSpeakerBadge
    var size: CGFloat = 24

    @Environment(\.rafuTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let ink = MeetingSpeakerInk.color(badge.tone, theme: theme)
        Text(badge.initials)
            .font(.rafu(fontSize, weight: .semibold, design: .rounded))
            .foregroundStyle(ink)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .rafuFrame(width: size, height: size)
            .background(
                Circle().fill(reduceTransparency ? theme.palette.chipBackground : ink.opacity(0.16))
            )
            .overlay {
                if badge.isUnnamed {
                    Circle().strokeBorder(
                        ink.opacity(0.75), style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
                } else if reduceTransparency || contrast == .increased {
                    Circle().strokeBorder(ink, lineWidth: 1)
                }
            }
            .accessibilityHidden(true)
    }

    private var fontSize: CGFloat {
        badge.initials.count > 1 ? size * 0.38 : size * 0.46
    }
}

/// A small dot in the speaker's colour, for a citation chip.
struct MeetingSpeakerDot: View {
    let tone: MeetingSpeakerTone
    var size: CGFloat = 6

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Circle()
            .fill(MeetingSpeakerInk.color(tone, theme: theme))
            .rafuFrame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
