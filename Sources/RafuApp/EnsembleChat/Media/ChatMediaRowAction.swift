import RafuCore
import SwiftUI

/// What a press on a row of the sound list does: the row's own play button
/// and the keys of the list call the same functions, so a number key starts
/// a row exactly as a press on it would.
///
/// `playback` defaults to the one app-wide player, but a test gives its own,
/// built with an engine double, so pressing a key here never plays a sound
/// through the speakers.
@MainActor
enum ChatMediaRowAction {
    /// The state of a row, from the refusal of its path, the cache, a mid-play
    /// failure and a block on the app. Reads no file.
    static func state(
        _ request: ChatSharedFileRequest, key: ChatMediaKey, playback: ChatMediaPlayback = .shared
    ) -> ChatMediaRowState {
        ChatMediaRowState.state(
            refusal: request.refusal, info: ChatMediaInfoCache.shared.cachedInfo(request),
            hasFailed: playback.failed == key, block: playback.block)
    }

    /// The play button, Space and Return: pauses or resumes the row that
    /// already plays without opening its file again; a row that is not the
    /// one playing opens its file and starts it.
    static func toggle(
        _ request: ChatSharedFileRequest, key: ChatMediaKey, playback: ChatMediaPlayback = .shared
    ) {
        guard state(request, key: key, playback: playback) == .ok else { return }
        if playback.current?.key == key {
            playback.isPlaying(key) ? playback.pause() : playback.resume()
            return
        }
        playback.open(key) { await start(request, key: key, playback: playback) }
    }

    /// A number key: always starts this row from its beginning, even when it
    /// already plays from another place.
    static func playFromStart(
        _ request: ChatSharedFileRequest, key: ChatMediaKey, playback: ChatMediaPlayback = .shared
    ) {
        guard state(request, key: key, playback: playback) == .ok else { return }
        if playback.current?.key == key {
            playback.seek(0)
            if !playback.isPlaying(key) { playback.resume() }
            return
        }
        playback.open(key) { await start(request, key: key, playback: playback, from: 0) }
    }

    /// The Left/Right keys and a drag on the waveform: only the row that
    /// already plays moves, so an arrow key near a row that is not playing
    /// never starts a sound by itself.
    static func seek(_ seconds: Double, key: ChatMediaKey, playback: ChatMediaPlayback = .shared) {
        guard playback.current?.key == key else { return }
        playback.seek(seconds)
    }

    /// Opens the file, reads its length when the cache does not already have
    /// it, and gives both to `ChatMediaPlayback`. `seconds` forces the start,
    /// for the number keys; nil keeps the place the file was left at.
    private static func start(
        _ request: ChatSharedFileRequest, key: ChatMediaKey, playback: ChatMediaPlayback,
        from seconds: Double? = nil
    ) async {
        // The press looks at the file again, and it may wait for a network place. A
        // refusal from here shows in the row.
        guard case .success(let info)? = await playback.look(request, waits: true),
            let held = try? await ChatMediaSource.opened(request), !Task.isCancelled,
            playback.current?.key != key
        else { return }
        playback.toggle(key, held: held, length: info.length)
        if let seconds { playback.seek(seconds) }
        // A start, not a resume: VoiceOver hears the name of what began, since
        // the row itself gives only a changed play/pause image.
        AccessibilityNotification.Announcement(
            "Playing \(request.file.caption ?? request.file.name)"
        ).post()
    }
}
