import Foundation
import RafuCore

/// The checked recordings of `Resources/VoiceEffects/`, `<effect>-<voice>.wav`,
/// and the list of the sounds for the wait, `fills.json`.
/// In the app bundle, or in the checkout for `swift run` and `swift test`.
nonisolated struct VoiceEffectClips: Sendable {
    let folder: URL

    static let bundled = VoiceEffectClips(
        folder: {
            let name = "VoiceEffects"
            if let url = Bundle.main.url(forResource: name, withExtension: nil) { return url }
            return URL(filePath: FileManager.default.currentDirectoryPath)
                .appending(path: "Resources/\(name)", directoryHint: .isDirectory)
        }())

    /// The usual peak of the speech of each voice, as the helper sends it: the
    /// median of eight short sentences (measured on 2026-12-31). The peak in a clip counts against a speech peak of 1.
    static let speechPeaks: [String: Double] = [
        "F1": 0.285, "F2": 0.314, "F3": 0.233, "F4": 0.277, "F5": 0.288,
        "M1": 0.374, "M2": 0.423, "M3": 0.356, "M4": 0.293, "M5": 0.325,
    ]

    /// Silence between the effect and the words, as in the accepted samples.
    static let pause = Data(count: Int(VoiceAudioFormat.sampleRate * 0.08) * 2)

    /// 24 kHz mono PCM16 at the level of the voice, with the pause after it.
    /// Nil when there is no good file: the effect is only a decoration.
    func sound(_ effect: VoiceSoundEffect, voiceID: String) -> Data? {
        samples(file: effect.rawValue, voiceID: voiceID, level: 1).map { $0 + Self.pause }
    }

    /// The same with no pause: nothing waits for its end.
    func sound(_ fill: VoiceFill, voiceID: String) -> Data? {
        samples(file: fill.file, voiceID: voiceID, level: fill.level)
    }

    /// The sounds of the wait. None when the list cannot be read.
    func fills() -> [VoiceFill] {
        guard let file = try? Data(contentsOf: folder.appending(path: "fills.json")) else {
            return []
        }
        return (try? JSONDecoder().decode([VoiceFill].self, from: file)) ?? []
    }

    private func samples(file name: String, voiceID: String, level: Double) -> Data? {
        guard let speech = Self.speechPeaks[voiceID],
            let file = try? Data(contentsOf: folder.appending(path: "\(name)-\(voiceID).wav")),
            let sound = Self.samples(wave: file)
        else { return nil }
        return VoiceSpeechPacer.scaled(sound, from: speech * level, to: speech * level)
    }

    /// The samples of a WAV file in the one format of these clips.
    static func samples(wave file: Data) -> Data? {
        let file = Data(file)
        func number(_ offset: Int, _ bytes: Int) -> Int {
            file[offset..<offset + bytes].reversed().reduce(0) { $0 << 8 | Int($1) }
        }
        guard file.count > 12, file.prefix(4) == Data("RIFF".utf8),
            file[8..<12] == Data("WAVE".utf8)
        else { return nil }
        var offset = 12
        var isRightFormat = false
        while offset + 8 <= file.count {
            let name = file[offset..<offset + 4]
            let size = number(offset + 4, 4)
            let start = offset + 8
            guard size <= file.count - start else { return nil }
            if name == Data("fmt ".utf8), size >= 16 {
                isRightFormat =
                    number(start, 2) == 1 && number(start + 2, 2) == 1
                    && number(start + 4, 4) == Int(VoiceAudioFormat.sampleRate)
                    && number(start + 14, 2) == 16
            } else if name == Data("data".utf8) {
                return isRightFormat && size > 0 ? Data(file[start..<start + size / 2 * 2]) : nil
            }
            offset = start + size + size % 2
        }
        return nil
    }
}
