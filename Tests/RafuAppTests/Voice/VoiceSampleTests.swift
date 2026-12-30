import AVFoundation
import Foundation
import Observation
import RafuCore
import Testing

@testable import RafuApp

/// The recordings of the voices, and the rules of the player. No test plays a
/// sound.
@Suite("Voice samples")
@MainActor
struct VoiceSampleTests {
    @MainActor @Observable
    final class Block {
        var value: VoiceSampleBlock?
    }

    @MainActor final class FakeSound: VoiceSampleSound {
        let url: URL
        var onEnd: (() -> Void)?
        private(set) var isPlaying = false
        init(_ url: URL) { self.url = url }
        func start() -> Bool {
            isPlaying = true
            return true
        }
        func stop() { isPlaying = false }
        func end() {
            isPlaying = false
            onEnd?()
        }
    }

    @MainActor final class Rig {
        let block = Block()
        var isVoiceOverOn = false
        private(set) var sounds: [FakeSound] = []
        private(set) var player: VoiceSamplePlayer!

        init(assets: VoiceSampleAssets = .bundled) {
            player = VoiceSamplePlayer(
                assets: assets, block: { [block] in block.value },
                isVoiceOverOn: { [unowned self] in isVoiceOverOn },
                makeSound: { [unowned self] url in
                    let sound = FakeSound(url)
                    sounds.append(sound)
                    return sound
                })
        }

        var playing: [String] { sounds.filter(\.isPlaying).map(\.url.lastPathComponent) }
    }

    @Test("Each voice has a recording, each recording has a voice, and each is small")
    func files() throws {
        let folder = VoiceSampleAssets.bundled.folder
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(
            Set(names) == Set(VoiceVoice.allCases.map { "\($0.rawValue).m4a" } + ["README.md"]))
        #expect(VoiceSampleAssets.bundled.voices() == Set(VoiceVoice.allCases))
        for voice in VoiceVoice.allCases {
            let url = VoiceSampleAssets.bundled.url(voice)
            let size = try #require(url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
            #expect(size > 0 && size <= 60 * 1_024, "\(voice)")
            let file = try AVAudioFile(forReading: url)
            let seconds = Double(file.length) / file.processingFormat.sampleRate
            #expect((1.0...5.0).contains(seconds), "\(voice)")
        }
    }

    @Test("A selection plays, a new one replaces it, and the end stops the icon")
    func playAndReplace() {
        let rig = Rig()
        rig.player.selected(.yaz)
        #expect(rig.player.playing == .yaz && rig.playing == ["yaz.m4a"])
        rig.player.selected(.cedar)
        #expect(rig.player.playing == .cedar && rig.playing == ["cedar.m4a"])
        rig.sounds[1].end()
        #expect(rig.player.playing == nil && rig.playing.isEmpty)
    }

    @Test("The button plays, and stops while the voice plays")
    func toggle() {
        let rig = Rig()
        rig.player.toggle(.marin)
        #expect(rig.player.playing == .marin)
        rig.player.toggle(.marin)
        #expect(rig.player.playing == nil && rig.playing.isEmpty)
        rig.player.toggle(.marin)
        rig.player.stop()
        #expect(rig.player.playing == nil && rig.playing.isEmpty)
    }

    @Test(
        "A voice session or a meeting stops the recording, and no new one plays",
        arguments: [VoiceSampleBlock.voiceSession, .meeting])
    func blocked(_ block: VoiceSampleBlock) async throws {
        let rig = Rig()
        rig.player.toggle(.marin)
        // A second play must not lose the watch.
        rig.player.selected(.cedar)
        rig.block.value = block
        try await until("stopped") { rig.player.playing == nil }
        #expect(rig.playing.isEmpty && rig.player.block == block)
        rig.player.toggle(.marin)
        rig.player.selected(.yaz)
        #expect(rig.player.playing == nil && rig.sounds.count == 2)
        rig.block.value = nil
        rig.player.toggle(.marin)
        #expect(rig.player.playing == .marin)
        rig.block.value = block
        try await until("stopped again") { rig.player.playing == nil }
        #expect(!VoiceSettingsPresentation.sampleBlock(block).isEmpty)
    }

    @Test("With VoiceOver, a selection is silent and the button plays")
    func voiceOver() {
        let rig = Rig()
        rig.isVoiceOverOn = true
        rig.player.selected(.yaz)
        #expect(rig.sounds.isEmpty && rig.player.playing == nil)
        rig.player.toggle(.yaz)
        #expect(rig.player.playing == .yaz)
        // The old voice does not go on after a new selection.
        rig.player.selected(.cedar)
        #expect(rig.player.playing == nil && rig.playing.isEmpty)
    }

    @Test("No recording: no button, no sound and no error")
    func missingFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "rafu-voices-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("x".utf8).write(to: folder.appending(path: "marin.m4a"))
        try Data("x".utf8).write(to: folder.appending(path: "other.m4a"))
        let rig = Rig(assets: VoiceSampleAssets(folder: folder))
        #expect(rig.player.hasSample(.marin) && !rig.player.hasSample(.yaz))
        rig.player.toggle(.marin)
        rig.player.selected(.yaz)
        #expect(rig.player.playing == nil && rig.playing.isEmpty && rig.sounds.count == 1)
        // A broken file is silent too. Nothing plays: the file does not open.
        let real = VoiceSamplePlayer(
            assets: VoiceSampleAssets(folder: folder), block: { nil }, isVoiceOverOn: { false })
        real.toggle(.marin)
        #expect(real.playing == nil)
        let gone = VoiceSampleAssets(folder: folder.appending(path: "gone"))
        #expect(gone.voices().isEmpty)
    }

    @Test("The player names no input device, no microphone and no network")
    func source() throws {
        let source = try String(
            contentsOf: URL(filePath: FileManager.default.currentDirectoryPath)
                .appending(path: "Sources/RafuApp/Voice/VoiceSamplePlayer.swift"), encoding: .utf8)
        for word in ["VoiceAudioIO", "inputNode", "AVCapture", "requestAccess", "URLSession"] {
            #expect(!source.contains(word), Comment(rawValue: word))
        }
    }
}
