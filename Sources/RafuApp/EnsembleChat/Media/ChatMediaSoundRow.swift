import RafuCore
import SwiftUI

/// One row of the sound list: a play button, the name, its waveform (a flat
/// line until the real shape loads), its length, and the column that the
/// answer button of a later change will use. The row has the same height
/// before and after the file loads, and also when it cannot play.
struct ChatMediaSoundRow: View {
    let source: ChatSharedSource
    let file: ChatSharedFile
    let places: ChatSharedFilePlaces
    let isGranted: Bool
    /// Nil when the block has only one sound: no number shows.
    let number: Int?
    /// The longest sound of this block, for the width of the waveform.
    let longest: Double
    let height: Double
    let isNarrow: Bool
    let isMarked: Bool
    let show: () -> Void
    /// A double, for a test or a comparison picture: production never passes
    /// this, so every row keeps the one real player of the app.
    var playback: ChatMediaPlayback = .shared

    @State private var isHovering = false
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    @Environment(\.chatAskAboutFile) private var ask

    var request: ChatSharedFileRequest {
        ChatSharedFileRequest(file: file, places: places, isGranted: isGranted)
    }

    var key: ChatMediaKey { source.mediaKey(file.path) }

    private var state: ChatMediaRowState {
        ChatMediaRowAction.state(request, key: key, playback: playback)
    }

    private var length: Double {
        if case .success(let info) = ChatMediaInfoCache.shared.cachedInfo(request) {
            return info.length
        }
        return 0
    }

    private var isSelected: Bool { playback.current?.key == key }
    private var isPlaying: Bool { playback.isPlaying(key) }
    /// Only the selected row reads the ticking position: every other row
    /// would otherwise redraw 20 times a second for a file it does not play.
    private var position: Double {
        isSelected ? playback.position(of: key) : playback.keptPosition(of: key)
    }

    var body: some View {
        content
            .frame(height: height)
            // A text size that the layout did not foresee clips rather than
            // pushing into the next row: the chat page must not jump.
            .clipped()
            .padding(.leading, 6)
            .padding(.trailing, 8)
            .background(
                isSelected ? theme.palette.selection : isHovering ? theme.palette.hover : .clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay {
                if isMarked {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(theme.palette.focusRing, lineWidth: 2)
                }
            }
            .onHover { isHovering = $0 }
            // Two VoiceOver stops: the row (number, play, caption, time) and,
            // when it plays, the waveform as its own adjustable value.
            .accessibilityElement(children: .contain)
            .task(id: request) { _ = await ChatMediaInfoCache.shared.info(request) }
            .task(id: request) { _ = await ChatMediaWaveformCache.shared.peaks(request) }
    }

    /// Not private: a test measures its natural height against
    /// `ChatMediaLayout.soundRowHeight`, without the row's own fixed frame.
    @ViewBuilder var content: some View {
        if isNarrow { narrow } else { wide }
    }

    private var wide: some View {
        HStack(spacing: 8) {
            numberText.frame(width: 18, alignment: .trailing)
            playButton
            if state == .ok {
                caption.frame(minWidth: 84, maxWidth: 220, alignment: .leading)
                waveform().frame(maxWidth: .infinity)
                timeText.frame(minWidth: 34, alignment: .trailing)
            } else {
                why.frame(maxWidth: .infinity, alignment: .leading)
            }
            answerSlot
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { toggle() }
        .accessibilityActions {
            if let actionTitle, let action { Button(actionTitle, action: action) }
        }
    }

    private var narrow: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                numberText.frame(width: 18, alignment: .trailing)
                playButton
                if state == .ok {
                    caption.frame(maxWidth: .infinity, alignment: .leading)
                    timeText
                } else {
                    why.frame(maxWidth: .infinity, alignment: .leading)
                }
                answerSlot
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default) { toggle() }
            .accessibilityActions {
                if let actionTitle, let action { Button(actionTitle, action: action) }
            }
            if state == .ok {
                HStack(spacing: 8) {
                    Color.clear.frame(width: 18 + 28 + 8)
                    waveform(height: ChatMediaLayout.narrowWaveformHeight)
                }
            }
        }
    }

    private var numberText: some View {
        Text(number.map(String.init) ?? "")
            .font(.rafu(12, weight: .semibold))
            .foregroundStyle(isSelected ? theme.palette.accent : theme.palette.textMuted)
            .monospacedDigit()
    }

    private var playButton: some View {
        Button(action: toggle) {
            Image(systemName: state.symbol(isPlaying: isPlaying))
                .font(.rafu(12))
                .foregroundStyle(
                    state == .ok && (isSelected || isHovering)
                        ? theme.palette.onAccent : theme.palette.textPrimary
                )
                .frame(width: 28, height: 28)
                .background(
                    state == .ok && (isSelected || isHovering)
                        ? theme.palette.accent : theme.palette.hover,
                    in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(state != .ok)
        .help(isPlaying ? "Pause" : "Play")
        .accessibilityHidden(true)
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: file.caption ?? file.name)
                .font(.rafu(13, weight: .semibold))
                .foregroundStyle(theme.palette.textPrimary)
            if file.caption != nil {
                Text(verbatim: file.name)
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textMuted)
            }
        }
        .lineLimit(1)
        .truncationMode(.middle)
    }

    private func waveform(height: Double = 26) -> some View {
        ChatMediaWaveformArea(
            peaks: ChatMediaWaveformCache.shared.cachedPeaks(file.path), length: length,
            longest: longest, position: position,
            isSelected: isSelected, height: height,
            seek: { ChatMediaRowAction.seek($0, key: key, playback: playback) })
    }

    private var timeText: some View {
        Text(
            isSelected
                ? "\(ChatMediaTime.text(position)) / \(ChatMediaTime.text(length))"
                : ChatMediaTime.text(length)
        )
        .font(.rafu(11.5).monospacedDigit())
        .foregroundStyle(isSelected ? theme.palette.textPrimary : theme.palette.textSecondary)
    }

    /// Reserved now, so the row does not change shape when the answer button
    /// of a later change fills it.
    private var answerSlot: some View {
        Color.clear.frame(width: 22, height: 22)
    }

    @ViewBuilder private var why: some View {
        HStack(spacing: 6) {
            Image(systemName: state.whySymbol)
                .foregroundStyle(
                    state.isWarning ? style.mark(.warning) : theme.palette.textSecondary)
            Text(state.sentence).lineLimit(1)
            Spacer(minLength: 4)
            if let actionTitle {
                Button(actionTitle, action: action ?? {})
                    .buttonStyle(.plain)
                    .font(.rafu(11.5, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 18)
                    .background(theme.palette.hover, in: .capsule)
                    .overlay(Capsule().strokeBorder(theme.palette.borderStrong))
                    .accessibilityHidden(true)
            }
        }
        .font(.rafu(12))
        .foregroundStyle(theme.palette.textSecondary)
    }

    private var actionTitle: String? {
        switch state {
        case .refusal(.needsClick): "Show"
        case .refusal(.gone): ask != nil ? "Ask the Agent" : nil
        default: nil
        }
    }

    private var action: (() -> Void)? {
        switch state {
        case .refusal(.needsClick): show
        case .refusal(.gone): ask.map { ask in { ask(.makeAgain(name: file.name)) } }
        default: nil
        }
    }

    private var label: String {
        let count = number.map { "Sound \($0), " } ?? "Sound, "
        let rest = [
            file.caption ?? file.name, file.caption != nil ? file.name : nil,
            state == .ok ? ChatMediaTime.text(length) + " long" : state.sentence,
        ]
        return count + rest.compactMap(\.self).joined(separator: ", ")
    }

    private func toggle() { ChatMediaRowAction.toggle(request, key: key, playback: playback) }
}

extension ChatMediaRowState {
    fileprivate func symbol(isPlaying: Bool) -> String {
        switch self {
        case .ok: isPlaying ? "pause.fill" : "play.fill"
        case .refusal(let refusal): refusal.symbol
        case .notPlayable: "exclamationmark.triangle"
        case .blocked: "waveform"
        }
    }

    fileprivate var whySymbol: String {
        switch self {
        case .refusal(let refusal): refusal.symbol
        case .notPlayable: "exclamationmark.triangle"
        case .blocked: "waveform"
        case .ok: "circle"
        }
    }

    fileprivate var isWarning: Bool {
        switch self {
        case .notPlayable, .blocked: true
        case .refusal(let refusal): refusal.isProblem
        case .ok: false
        }
    }

    fileprivate var sentence: String {
        switch self {
        case .ok: ""
        case .refusal(let refusal): refusal.sentence
        case .notPlayable: "macOS cannot play this file."
        case .blocked(.voiceSession): "Rafu Voice is on. Sounds play when it is off."
        case .blocked(.meeting): "A meeting records. Sounds play when it stops."
        }
    }
}
