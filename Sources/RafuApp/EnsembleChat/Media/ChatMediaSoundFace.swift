import RafuCore
import SwiftUI

/// A sound in the side panel: its waveform, large, and below it the play button and
/// the times.
struct ChatMediaSoundFace: View {
    let request: ChatSharedFileRequest
    let key: ChatMediaKey
    let media: ChatMediaPlayback
    let toggle: () -> Void

    @Environment(\.rafuTheme) private var theme

    private var length: Double {
        if case .success(let info)? = ChatMediaInfoCache.shared.cachedInfo(request) {
            return info.length
        }
        return 0
    }

    var body: some View {
        let isSelected = media.current?.key == key
        let isPlaying = media.isPlaying(key)
        let position = isSelected ? media.position(of: key) : media.keptPosition(of: key)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        VStack(spacing: 8) {
            ChatMediaWaveformArea(
                peaks: ChatMediaWaveformCache.shared.cachedPeaks(request.file.path),
                length: length, longest: length, position: position, isSelected: isSelected,
                height: 44, seek: { ChatMediaRowAction.seek($0, key: key, playback: media) })
            HStack(spacing: 8) {
                Button(action: toggle) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.rafu(12))
                        .foregroundStyle(theme.palette.onAccent)
                        .frame(width: 30, height: 30)
                        .background(theme.palette.accent, in: .circle)
                }
                .buttonStyle(.plain)
                .disabled(media.block != nil)
                .opacity(media.block == nil ? 1 : 0.5)
                .help(isPlaying ? "Pause" : "Play")
                .accessibilityLabel("\(isPlaying ? "Pause" : "Play") \(request.file.name)")
                Text(verbatim: request.file.name)
                    .font(.rafu(13, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Text("\(ChatMediaTime.text(position)) / \(ChatMediaTime.text(length))")
                    .font(.rafu(11.5).monospacedDigit())
                    .foregroundStyle(theme.palette.textSecondary)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(theme.palette.elevatedBackground, in: shape)
        .overlay(shape.strokeBorder(theme.palette.borderSubtle))
        .task(id: request) { _ = await ChatMediaWaveformCache.shared.peaks(request) }
    }
}
