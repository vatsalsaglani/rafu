import RafuCore
import SwiftUI

/// A video in the conversation: a still picture with a play mark, and its words
/// below. A press opens it beside the chat and starts it. The tile has the same
/// height before and after the picture comes, and also when it cannot play.
struct ChatMediaVideoTile: View {
    let request: ChatSharedFileRequest
    let size: CGSize
    let textHeight: CGFloat
    let isVisible: Bool
    let isSelected: Bool
    let isFocused: Bool
    let media: ChatMediaPlayback
    let open: () -> Void
    let show: () -> Void
    let notify: (String) -> Void

    @State private var poster: ChatAttachmentThumbnails.Tile?
    @State private var isHovering = false
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatAskAboutFile) private var ask

    private var file: ChatSharedFile { request.file }

    private var info: ChatMediaInfo? {
        if case .success(let info)? = ChatMediaInfoCache.shared.cachedInfo(request) {
            info
        } else {
            nil
        }
    }

    /// Why there is no still picture. A block of the app does not count: the panel
    /// says it.
    private var problem: ChatMediaRowState? {
        let state = ChatMediaRowState.state(
            refusal: request.refusal, info: ChatMediaInfoCache.shared.cachedInfo(request),
            hasFailed: false, block: nil)
        return state == .ok ? nil : state
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            picture
            words
                .frame(width: size.width, height: textHeight, alignment: .topLeading)
                .clipped()
        }
        .task(id: isVisible ? request : nil) { await load() }
    }

    private func load() async {
        guard isVisible else {
            poster = nil
            return
        }
        guard case .success? = await media.look(request),
            case .success(let tile)? = await ChatAttachmentThumbnails.shared.tile(
                request, side: ChatMediaPoster.side), !Task.isCancelled
        else { return }
        poster = tile
    }

    private var picture: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let problem = problem
        return Button(action: open) {
            ZStack {
                if let problem {
                    refused(problem)
                } else {
                    if let poster {
                        Image(decorative: poster.picture, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                    }
                    ChatMediaPlayMark(side: 44)
                }
            }
            .frame(width: size.width, height: size.height)
            .background(problem == nil ? ChatMediaColors.screen : theme.palette.hover)
            .overlay(alignment: .bottomTrailing) {
                if problem == nil, let info { length(info.length) }
            }
            .clipShape(shape)
            .contentShape(shape)
        }
        .buttonStyle(ChatSharedPressStyle())
        .overlay(alignment: .bottom) { if let problem { button(problem) } }
        .overlay {
            shape.strokeBorder(
                isFocused
                    ? theme.palette.focusRing
                    : isSelected
                        ? theme.palette.accent
                        : isHovering ? theme.palette.borderStrong : theme.palette.borderSubtle,
                lineWidth: isFocused || isSelected ? 2 : 1
            )
            .allowsHitTesting(false)
        }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(keys: [.space, .return]) { _ in
            open()
            return .handled
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Open Beside the Chat", action: open)
            Divider()
            ChatSharedFileMenu(request: request, notify: notify)
        }
        .help(file.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityHint(
            problem == nil ? "Opens beside the chat and plays" : "Opens beside the chat"
        )
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, open)
        .accessibilityActions {
            if let (title, action) = action(problem) { Button(title, action: action) }
        }
    }

    private func length(_ seconds: Double) -> some View {
        Text(ChatMediaTime.text(seconds))
            .font(.rafu(11, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(ChatSharedColors.mark, in: .rect(cornerRadius: 5))
            .padding(6)
    }

    private func refused(_ problem: ChatMediaRowState) -> some View {
        VStack(spacing: 6) {
            Image(systemName: problem == .notPlayable ? "film" : problem.symbol(isPlaying: false))
                .font(.rafu(18))
            Text(sentence(problem))
                .font(.rafu(12))
                .multilineTextAlignment(.center)
                .lineLimit(3)
        }
        .foregroundStyle(theme.palette.textSecondary)
        .padding(10)
    }

    private func sentence(_ problem: ChatMediaRowState) -> String {
        switch problem {
        case .notPlayable: "The file is not complete, or macOS cannot play it."
        case .refusal(.needsClick): "Outside the project, in \(ChatMediaText.folder(request))."
        default: problem.sentence
        }
    }

    private func action(_ problem: ChatMediaRowState?) -> (String, () -> Void)? {
        switch problem {
        case .refusal(.needsClick): ("Show", show)
        case .refusal(.gone):
            ask.map { ask in ("Ask the Agent", { ask(.makeAgain(name: file.name)) }) }
        default: nil
        }
    }

    @ViewBuilder private func button(_ problem: ChatMediaRowState) -> some View {
        if let (title, action) = action(problem) {
            Button(action: action) {
                Text(title)
                    .modifier(ChatMediaPill(isProminent: problem == .refusal(.needsClick)))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 14)
            .accessibilityHidden(true)
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(verbatim: file.name)
                    .fontWeight(.semibold)
                    .foregroundStyle(theme.palette.textPrimary)
                    .truncationMode(.middle)
                Text(verbatim: ChatMediaText.videoLine(file, info: info))
                    .foregroundStyle(theme.palette.textSecondary)
                    .layoutPriority(1)
            }
            .font(.rafu(12))
            if let caption = file.caption {
                // Text of an agent: never as Markdown.
                Text(verbatim: caption)
                    .font(.rafuReading(13))
                    .foregroundStyle(theme.palette.textSecondary)
                    .help(caption)
            }
        }
        .lineLimit(1)
        // The picture says it all to VoiceOver.
        .accessibilityHidden(true)
    }

    /// "Video: board-tour.mp4, 24 seconds, The tour of the board"
    private var label: String {
        [
            "Video: \(file.name)", info.map { ChatMediaText.spokenLength($0.length) },
            file.caption, problem.map(sentence),
        ].compactMap(\.self).joined(separator: ", ")
    }
}

/// The round mark on the still picture of a video. Its colours are the same in each
/// theme, because it is on a picture.
struct ChatMediaPlayMark: View {
    let side: Double

    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: side * 0.36))
            .foregroundStyle(.white)
            .offset(x: side * 0.03)
            .frame(width: side, height: side)
            .background(ChatSharedColors.cover, in: .circle)
            .overlay(Circle().strokeBorder(.white.opacity(0.28)))
            .accessibilityHidden(true)
    }
}

enum ChatMediaColors {
    /// Behind a video that does not fill its frame.
    static let screen = Color(red: 11 / 255, green: 14 / 255, blue: 20 / 255)
}
