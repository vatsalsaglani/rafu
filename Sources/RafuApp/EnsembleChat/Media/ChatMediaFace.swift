import RafuCore
import SwiftUI

/// A press that starts a sound or a video in the side panel. Each press is a new one.
nonisolated struct ChatMediaStart: Equatable, Sendable {
    let path: String
    /// Space pauses what plays. A press on the tile never pauses.
    let canPause: Bool
    let id = UUID()
}

/// A sound or a video in the side panel. It starts only for a press of the user:
/// `ChatPanelSelection.mediaStart`, or its own play button. `ChatPanelSelection`
/// stops it when the panel shows something else.
struct ChatMediaFace: View {
    let kind: ChatMediaKind
    let request: ChatSharedFileRequest
    let sessionID: String
    /// Nil in a place with no window of its own: then nothing plays here.
    let panel: ChatPanelSelection?
    let keysRequest: Int
    let hold: ChatFileFace.Hold
    let leave: () -> Void

    @State private var keys = ChatFrameKeyFocus()
    @Environment(\.rafuTheme) private var theme

    private var media: ChatMediaPlayback { panel?.media ?? .shared }

    private var key: ChatMediaKey? { panel?.mediaKey(request.file.path, sessionID: sessionID) }

    private var state: ChatMediaRowState {
        guard let key else { return request.refusal.map(ChatMediaRowState.refusal) ?? .ok }
        return ChatMediaRowAction.state(request, key: key, playback: media)
    }

    var body: some View {
        content
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .background {
                // The tab "Shared Files" has its own keys, for the other files.
                if panel?.item == .file {
                    ChatFrameKeys(
                        focus: keys, label: request.file.name, canUndo: false, canRedo: false,
                        hasKeys: { _ in }, perform: { if $0 == .escape { leave() } },
                        play: { panel?.startMedia(request.file.path, canPause: true) })
                }
            }
            .task(id: request) { await follow() }
            .onChange(of: panel?.mediaStart, initial: true) { _, start in
                guard let start, start.path == request.file.path else { return }
                panel?.answerMediaStart()
                self.start(canPause: start.canPause)
            }
            .onChange(of: keysRequest, initial: true) {
                if panel?.item == .file { keys.takeWhenReady() }
            }
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .refusal(let refusal): holdView(refusal)
        case .notPlayable: holdView(nil)
        case .ok, .blocked:
            VStack(spacing: 10) {
                if let key {
                    switch kind {
                    case .video:
                        ChatMediaVideoFace(
                            request: request, key: key, media: media,
                            start: { start(canPause: false) }, leave: leave)
                    case .sound:
                        ChatMediaSoundFace(
                            request: request, key: key, media: media,
                            toggle: { start(canPause: true) })
                    }
                } else {
                    ChatMediaPosterView(request: request, hasMark: false)
                    Button {
                        ChatSharedFileActions.showInFinder(request, notify: hold.notify)
                    } label: {
                        Label("Show in Finder", systemImage: "folder")
                    }
                    .buttonStyle(RafuSecondaryButtonStyle())
                }
                if case .blocked(let block) = state { blocked(block) }
                if let caption = request.file.caption {
                    // Text of an agent: never as Markdown.
                    Text(verbatim: caption)
                        .font(.rafuReading(13))
                        .foregroundStyle(theme.palette.textSecondary)
                        .lineLimit(4)
                        .help(caption)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(14)
        }
    }

    private func blocked(_ block: VoiceSampleBlock) -> some View {
        Label(
            ChatMediaText.blocked(block, noun: kind == .video ? "Videos" : "Sounds"),
            systemImage: "exclamationmark.triangle"
        )
        .font(.rafu(12))
        .foregroundStyle(theme.palette.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func holdView(_ refusal: ChatSharedRefusal?) -> some View {
        ChatSharedHold(
            request: request, refusal: refusal, isNotPlayable: refusal == nil, show: hold.show,
            askAgain: hold.askAgain, notify: hold.notify)
    }

    private func start(canPause: Bool) {
        guard let key else { return }
        if canPause || !media.isPlaying(key) {
            ChatMediaRowAction.toggle(request, key: key, playback: media)
        }
    }

    /// Looks at the file now and after each change, until the view goes.
    private func follow() async {
        guard request.refusal == nil else { return }
        let changes = ChatFileChanges(path: request.file.path)
        while await changes.next() {
            _ = await media.look(request, stopping: key)
        }
    }
}

/// The still picture of a video in the panel, in the shape of the video.
struct ChatMediaPosterView: View {
    let request: ChatSharedFileRequest
    var hasMark = true

    @State private var poster: ChatAttachmentThumbnails.Tile?

    private struct Key: Equatable {
        let request: ChatSharedFileRequest
        /// Another file at the same path has another picture.
        let stamp: ChatAttachmentThumbnails.Stamp?
    }

    var body: some View {
        ZStack {
            ChatMediaColors.screen
            if let poster = poster ?? ChatAttachmentThumbnails.shared.cachedTile(request) {
                Image(decorative: poster.picture, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            }
            if hasMark { ChatMediaPlayMark(side: 60) }
        }
        .aspectRatio(ChatMediaVideoFace.shape(request), contentMode: .fit)
        .clipShape(.rect(cornerRadius: 8))
        .task(
            id: Key(
                request: request, stamp: ChatMediaInfoCache.shared.stamp(request.file.path))
        ) {
            if case .success(let tile)? = await ChatAttachmentThumbnails.shared.tile(
                request, side: ChatMediaPoster.side), !Task.isCancelled
            {
                poster = tile
            }
        }
    }
}
