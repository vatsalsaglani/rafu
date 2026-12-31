import AVFoundation
import Foundation
import RafuCore
import RafuObjCSupport

/// Changes the rate and the sample type of one mono sound that comes in
/// pieces. One converter for each sound, used by one task: it keeps the end of
/// a piece for the next one, so there is no click between them.
nonisolated final class VoicePCMConverter {
    /// Mono PCM16 at 24 kHz: the microphone frames and the voice of Rafu.
    static let voiceFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: VoiceAudioFormat.sampleRate, channels: 1,
        interleaved: true)

    private let input: AVAudioFormat
    private let output: AVAudioFormat
    /// `nil` when the formats are the same.
    private let converter: AVAudioConverter?

    init?(from input: AVAudioFormat, to output: AVAudioFormat) {
        guard input.channelCount == 1, output.channelCount == 1 else { return nil }
        self.input = input
        self.output = output
        if input == output {
            converter = nil
        } else if let converter = AVAudioConverter(from: input, to: output) {
            self.converter = converter
        } else {
            return nil
        }
    }

    /// The converted sound that is ready now, or `nil` when there is none.
    func convert(_ samples: Data) -> AVAudioPCMBuffer? {
        guard let buffer = Self.buffer(samples, format: input) else { return nil }
        guard converter != nil else { return buffer }
        return run(buffer)
    }

    /// The last samples, at the end of the sound.
    func finish() -> AVAudioPCMBuffer? {
        converter == nil ? nil : run(nil)
    }

    private func run(_ buffer: AVAudioPCMBuffer?) -> AVAudioPCMBuffer? {
        guard let converter else { return nil }
        let frames = Double(buffer?.frameLength ?? 0)
        let capacity = AVAudioFrameCount(
            (frames * output.sampleRate / input.sampleRate).rounded(.up) + 1_024)
        guard let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else {
            return nil
        }
        var isGiven = false
        var error: NSError?
        var status = AVAudioConverterOutputStatus.error
        // An NSException from the converter gives no sound, not the end of Rafu.
        do {
            try RafuObjCExceptionGuard.perform {
                status = converter.convert(to: result, error: &error) { _, inputStatus in
                    guard let buffer else {
                        inputStatus.pointee = .endOfStream
                        return nil
                    }
                    guard !isGiven else {
                        inputStatus.pointee = .noDataNow
                        return nil
                    }
                    isGiven = true
                    inputStatus.pointee = .haveData
                    return buffer
                }
            }
        } catch {
            return nil
        }
        guard status != .error, result.frameLength > 0 else { return nil }
        return result
    }

    private static func buffer(_ samples: Data, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let bytes = Int(format.streamDescription.pointee.mBytesPerFrame)
        guard bytes > 0, samples.count >= bytes,
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count / bytes)),
            let target = buffer.audioBufferList.pointee.mBuffers.mData
        else { return nil }
        buffer.frameLength = buffer.frameCapacity
        samples.withUnsafeBytes { raw in
            guard let source = raw.baseAddress else { return }
            target.copyMemory(from: source, byteCount: Int(buffer.frameLength) * bytes)
        }
        return buffer
    }

    /// The samples of a mono buffer.
    static func data(_ buffer: AVAudioPCMBuffer) -> Data {
        let bytes = Int(buffer.format.streamDescription.pointee.mBytesPerFrame)
        guard let source = buffer.audioBufferList.pointee.mBuffers.mData else { return Data() }
        return Data(bytes: source, count: Int(buffer.frameLength) * bytes)
    }
}
