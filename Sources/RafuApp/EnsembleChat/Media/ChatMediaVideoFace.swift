import AVKit
import RafuCore
import SwiftUI

/// A video in the side panel: the still picture with a play button, and the player
/// of macOS after the press.
struct ChatMediaVideoFace: View {
    let request: ChatSharedFileRequest
    let key: ChatMediaKey
    let media: ChatMediaPlayback
    let start: () -> Void
    let leave: () -> Void

    /// The shape of the video, or 16∶9 before Rafu knows it.
    static func shape(_ request: ChatSharedFileRequest) -> Double {
        guard case .success(let info)? = ChatMediaInfoCache.shared.cachedInfo(request),
            let size = info.pixelSize, size.width > 0, size.height > 0
        else { return 16.0 / 9 }
        return size.width / size.height
    }

    var body: some View {
        if let player = media.videoPlayer(for: key) {
            ChatMediaPlayerView(player: player, name: request.file.name, leave: leave)
                .aspectRatio(Self.shape(request), contentMode: .fit)
                .clipShape(.rect(cornerRadius: 8))
        } else {
            Button(action: start) { ChatMediaPosterView(request: request) }
                .buttonStyle(.plain)
                .disabled(media.block != nil)
                .help("Play")
                .accessibilityLabel("Play \(request.file.name)")
        }
    }
}

/// `AVPlayerView` with its own controls. It never makes a player.
struct ChatMediaPlayerView: NSViewRepresentable {
    let player: AVPlayer
    let name: String
    let leave: () -> Void

    func makeNSView(context: Context) -> Host {
        let view = Host()
        view.controlsStyle = .inline
        // The name of a file must not show in Now Playing, and the media keys must not
        // start it. A floating window would stay after the panel closes.
        view.updatesNowPlayingInfoCenter = false
        view.allowsPictureInPicturePlayback = false
        view.showsFullScreenToggleButton = false
        view.showsSharingServiceButton = false
        view.videoGravity = .resizeAspect
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: Host, context: Context) {
        if view.player !== player { view.player = player }
        view.leave = leave
        view.setAccessibilityLabel("Video player, \(name)")
    }

    static func dismantleNSView(_ view: Host, coordinator: ()) { view.player = nil }

    final class Host: AVPlayerView {
        var leave: (() -> Void)?

        override var acceptsFirstResponder: Bool { true }

        /// The user just pressed Play, so Space, Left and Right are for the video.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            // Not in the middle of the update that adds the view.
            Task { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeFirstResponder(self)
            }
        }

        override func keyDown(with event: NSEvent) {
            if event.keyCode == 53 { leave?() } else { super.keyDown(with: event) }
        }
    }
}
