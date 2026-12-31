import Foundation

/// Small sound bytes that the tests write themselves: no file in Git.
enum ChatMediaFixtures {
    /// A mono, 16-bit WAV of `seconds`, a quiet sine so it is not pure silence.
    /// `amplitude` scales each sample by its fraction through the file (0 to
    /// 1), for a picture whose bars are not all the same height.
    static func wav(
        seconds: Double = 1, sampleRate: Int = 8_000, amplitude: (Double) -> Double = { _ in 1 }
    ) -> Data {
        let frameCount = max(1, Int(seconds * Double(sampleRate)))
        var samples = Data(capacity: frameCount * 2)
        for index in 0..<frameCount {
            let angle = Double(index) / Double(sampleRate) * 2 * Double.pi * 440
            let scale = amplitude(Double(index) / Double(frameCount))
            let value = Int16((sin(angle) * 3_000 * scale).rounded())
            withUnsafeBytes(of: value.littleEndian) { samples.append(contentsOf: $0) }
        }
        let byteRate = sampleRate * 2
        var header = Data()
        func u32(_ value: UInt32) {
            withUnsafeBytes(of: value.littleEndian) { header.append(contentsOf: $0) }
        }
        func u16(_ value: UInt16) {
            withUnsafeBytes(of: value.littleEndian) { header.append(contentsOf: $0) }
        }
        header.append(contentsOf: "RIFF".utf8)
        u32(UInt32(36 + samples.count))
        header.append(contentsOf: "WAVE".utf8)
        header.append(contentsOf: "fmt ".utf8)
        u32(16)
        u16(1)
        u16(1)
        u32(UInt32(sampleRate))
        u32(UInt32(byteRate))
        u16(2)
        u16(16)
        header.append(contentsOf: "data".utf8)
        u32(UInt32(samples.count))
        return header + samples
    }

    /// A stereo WAV with sound on the right channel only and silence on the
    /// left: a waveform that only looked at channel 0 would draw a flat line.
    static func stereoRightOnly(seconds: Double = 1, sampleRate: Int = 8_000) -> Data {
        let frameCount = max(1, Int(seconds * Double(sampleRate)))
        var samples = Data(capacity: frameCount * 4)
        for index in 0..<frameCount {
            let angle = Double(index) / Double(sampleRate) * 2 * Double.pi * 440
            let right = Int16((sin(angle) * 3_000).rounded())
            withUnsafeBytes(of: Int16(0).littleEndian) { samples.append(contentsOf: $0) }
            withUnsafeBytes(of: right.littleEndian) { samples.append(contentsOf: $0) }
        }
        let byteRate = sampleRate * 4
        var header = Data()
        func u32(_ value: UInt32) {
            withUnsafeBytes(of: value.littleEndian) { header.append(contentsOf: $0) }
        }
        func u16(_ value: UInt16) {
            withUnsafeBytes(of: value.littleEndian) { header.append(contentsOf: $0) }
        }
        header.append(contentsOf: "RIFF".utf8)
        u32(UInt32(36 + samples.count))
        header.append(contentsOf: "WAVE".utf8)
        header.append(contentsOf: "fmt ".utf8)
        u32(16)
        u16(1)
        u16(2)
        u32(UInt32(sampleRate))
        u32(UInt32(byteRate))
        u16(4)
        u16(16)
        header.append(contentsOf: "data".utf8)
        u32(UInt32(samples.count))
        return header + samples
    }
}
