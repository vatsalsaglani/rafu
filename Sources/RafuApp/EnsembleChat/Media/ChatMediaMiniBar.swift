import AppKit
import RafuCore
import SwiftUI

/// The row of the sound that plays, while nobody sees it.
struct ChatMediaAway {
    let key: ChatMediaKey
    /// Nil when the block has one sound.
    let number: Int?
    let title: String
    let anchor: ChatMediaRowAnchor

    /// "3 · Cedar"
    var name: String {
        [number.map(String.init), title].compactMap(\.self).joined(separator: " · ")
    }
}

/// Finds a row in the scroll view of the conversation again.
@MainActor
final class ChatMediaRowAnchor {
    fileprivate weak var view: NSView?

    /// Brings the row to the middle of the page.
    func show() {
        guard let view else { return }
        let page = view.enclosingScrollView?.contentView.bounds.height ?? 0
        view.scrollToVisible(
            view.bounds.insetBy(dx: 0, dy: -max((page - view.bounds.height) / 2 - 1, 0)))
    }
}

struct ChatMediaRowAnchorView: NSViewRepresentable {
    let anchor: ChatMediaRowAnchor

    func makeNSView(context: Context) -> NSView {
        let view = Host()
        anchor.view = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { anchor.view = view }

    private final class Host: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// The small player above the message field, while the row of the sound that plays is
/// scrolled away. A press on it shows the row again.
struct ChatMediaMiniBar: View {
    static let height = 32.0

    let away: ChatMediaAway
    let media: ChatMediaPlayback

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let isPlaying = media.isPlaying(away.key)
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        HStack(spacing: 8) {
            Button {
                isPlaying ? media.pause() : media.resume()
            } label: {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.rafu(10.5))
                    .foregroundStyle(theme.palette.onAccent)
                    .frame(width: 24, height: 24)
                    .background(theme.palette.accent, in: .circle)
            }
            .buttonStyle(.plain)
            .help(isPlaying ? "Pause" : "Play")
            .accessibilityLabel(isPlaying ? "Pause" : "Play")
            Button(action: away.anchor.show) {
                HStack(spacing: 6) {
                    Text(verbatim: away.name)
                        .font(.rafu(12.5, weight: .semibold))
                        .foregroundStyle(theme.palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    ChatMediaMiniTime(key: away.key, media: media)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Show the sound in the conversation")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(away.number.map { "Sound \($0), \(away.title)" } ?? away.title)
            .accessibilityHint("Shows the sound in the conversation")
            .accessibilityAddTraits(.isButton)
            Button {
                media.release(key: away.key)
            } label: {
                Image(systemName: "xmark")
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textSecondary)
                    .frame(width: 24, height: 24)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Stop")
            .accessibilityLabel("Stop")
        }
        .padding(.leading, 4)
        .padding(.trailing, 5)
        .frame(height: Self.height)
        .background(theme.palette.elevatedBackground)
        .overlay(alignment: .bottomLeading) { ChatMediaMiniProgress(key: away.key, media: media) }
        .clipShape(shape)
        .overlay { shape.strokeBorder(theme.palette.borderSubtle).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("The sound that plays")
    }
}

/// Only these two read the position, which changes 20 times a second.
private struct ChatMediaMiniTime: View {
    let key: ChatMediaKey
    let media: ChatMediaPlayback
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let length = media.current?.length ?? 0
        Text("\(ChatMediaTime.text(media.position(of: key))) / \(ChatMediaTime.text(length))")
            .font(.rafu(11.5).monospacedDigit())
            .foregroundStyle(theme.palette.textSecondary)
            .fixedSize()
    }
}

private struct ChatMediaMiniProgress: View {
    let key: ChatMediaKey
    let media: ChatMediaPlayback
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let length = media.current?.length ?? 0
        theme.palette.accent
            .frame(height: 2)
            .scaleEffect(
                x: length > 0 ? min(max(media.position(of: key) / length, 0), 1) : 0,
                anchor: .leading
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
