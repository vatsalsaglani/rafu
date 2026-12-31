import AppKit
import RafuCore
import SwiftUI
import Testing

@testable import RafuApp

/// Draws the sound list beside the design. It runs only with
/// `RAFU_PREVIEW_PICTURES`, the folder for the pictures.
@Suite("Pictures of the sound list, beside the design", .serialized)
@MainActor
struct ChatMediaListPictures {
    private nonisolated static let folder =
        ProcessInfo.processInfo.environment["RAFU_PREVIEW_PICTURES"]

    @MainActor private final class FakeEngine: ChatMediaEngine {
        var onEnd: (() -> Void)?
        var onFail: (() -> Void)?
        var onTick: ((Double) -> Void)?
        func start(from seconds: Double) -> Bool { true }
        func pause() {}
        func stop() {}
        func seek(to seconds: Double) {}
    }

    private struct Sound {
        let name: String
        let caption: String
        let seconds: Double
        let bursts: Int
    }

    private static let sounds: [Sound] = [
        Sound(name: "Amber", caption: "Amber", seconds: 10, bursts: 9),
        Sound(name: "Birch", caption: "Birch", seconds: 8, bursts: 7),
        Sound(name: "Cedar", caption: "Cedar", seconds: 11, bursts: 10),
        Sound(name: "Dune", caption: "Dune", seconds: 7, bursts: 8),
        Sound(name: "Ember", caption: "Ember", seconds: 5, bursts: 6),
    ]

    @Test("Draws the list", .enabled(if: folder != nil, "only with RAFU_PREVIEW_PICTURES"))
    func draw() async throws {
        let target = URL(filePath: try #require(Self.folder))
        let testFolder = try ChatSharedTestFolder()
        defer { testFolder.remove() }

        var files: [ChatSharedFile] = []
        for sound in Self.sounds {
            let data = ChatMediaFixtures.wav(seconds: sound.seconds) { fraction in
                let phase = fraction * Double(sound.bursts) * 2 * Double.pi
                return sin(phase) > 0.2 ? 1 : 0.02
            }
            let relative = "Code/app/\(sound.name.lowercased()).wav"
            try testFolder.write(relative, data)
            let file = try #require(
                ChatSharedFile(
                    path: testFolder.home.path(percentEncoded: false) + relative, kind: .file,
                    caption: sound.caption))
            files.append(file)
        }
        let places = testFolder.places()
        let panel = ChatPanelSelection()
        let source = ChatSharedSource(
            shared: ChatSharedFiles(callID: nil, caption: nil, files: files, pairs: []),
            row: .event(.init(sessionID: "trial", line: 3)),
            agent: ChatFixtures.agent("Claude Code", cli: .claudeCode, program: .claudeCode),
            panel: panel, session: WorkspaceSession(), actions: ChatReplyActions())
        let entries = files.enumerated().map { index, file in
            ChatMediaSoundList.Entry(id: index, file: file, number: index + 1)
        }

        // Reads every file's length and waveform once, as the real row does
        // the first time it shows.
        for file in files {
            let request = ChatSharedFileRequest(file: file, places: places, isGranted: false)
            _ = await ChatMediaInfoCache.shared.info(request)
            _ = await ChatMediaWaveformCache.shared.peaks(request)
        }

        // One row paused part-way through, with a double for the player: no
        // picture plays a real sound.
        let playback = ChatMediaPlayback(makeEngine: { _ in FakeEngine() })
        let selected = files[2]
        let request = ChatSharedFileRequest(file: selected, places: places, isGranted: false)
        let held = try ChatMediaSource.asset(request)
        let info = try await ChatMediaReader.read(held)
        playback.toggle(source.mediaKey(selected.path), held: held, length: info.length)
        playback.seek(4.2)

        for theme in [RafuThemeCatalog.indigo, RafuThemeCatalog.khadi] {
            for (name, width) in [("wide", 660.0), ("420", 380.0)] {
                let bitmap = try draw(
                    source: source, entries: entries, places: places, width: width,
                    playback: playback, theme: theme)
                let data = try #require(bitmap.representation(using: .png, properties: [:]))
                try data.write(
                    to: target.appending(path: "media-list-\(name)-\(theme.name.lowercased()).png")
                )
            }
        }
    }

    private struct Page: View {
        let source: ChatSharedSource
        let entries: [ChatMediaSoundList.Entry]
        let places: ChatSharedFilePlaces
        let width: Double
        let playback: ChatMediaPlayback
        let theme: RafuTheme

        var body: some View {
            let list = ChatMediaSoundList(
                source: source, title: "Five voices for the trial", entries: entries,
                places: places, width: width, playback: playback
            )
            .padding(16)
            .background(theme.palette.appBackground)
            .frame(width: width + 32)
            .fixedSize(horizontal: false, vertical: true)
            return list.rafuTheme(theme).environment(\.colorScheme, theme.colorScheme)
        }
    }

    private func draw(
        source: ChatSharedSource, entries: [ChatMediaSoundList.Entry],
        places: ChatSharedFilePlaces, width: Double, playback: ChatMediaPlayback, theme: RafuTheme
    ) throws -> NSBitmapImageRep {
        let page = Page(
            source: source, entries: entries, places: places, width: width, playback: playback,
            theme: theme)
        let hosting = NSHostingView(rootView: page)
        hosting.frame = CGRect(x: 0, y: 0, width: width + 32, height: 600)
        let window = NSWindow(
            contentRect: hosting.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = NSWindow.AnimationBehavior.none
        window.appearance = NSAppearance(named: theme.isDark ? .darkAqua : .aqua)
        window.contentView = hosting
        hosting.layoutSubtreeIfNeeded()
        let fit = hosting.fittingSize
        hosting.frame = CGRect(origin: .zero, size: fit)
        window.setContentSize(fit)
        hosting.layoutSubtreeIfNeeded()
        return try #require(PreviewRig.draw(hosting))
    }
}
