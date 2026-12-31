import AVFoundation
import AppKit
import Foundation
import RafuCore

@testable import RafuApp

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

extension ChatMediaFixtures {
    /// A video with no sound track. `draw` gets the size and the time in seconds; the
    /// origin is at the top left.
    static func mp4(
        width: Int = 320, height: Int = 180, seconds: Double = 2, frames: Int = 4,
        draw: @escaping (CGContext, CGSize, Double) -> Void = { context, size, _ in
            context.setFillColor(red: 1, green: 0, blue: 1, alpha: 1)
            context.fill(CGRect(origin: .zero, size: size))
        }
    ) async throws -> Data {
        let url = FileManager.default.temporaryDirectory
            .appending(path: "rafu-media-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width,
                AVVideoHeightKey: height,
            ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
            ])
        writer.add(input)
        guard writer.startWriting() else { throw CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<frames {
            while !input.isReadyForMoreMediaData { await Task.yield() }
            let time = seconds * Double(frame) / Double(frames)
            var made: CVPixelBuffer?
            CVPixelBufferCreate(
                nil, width, height, kCVPixelFormatType_32ARGB,
                [kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &made)
            guard let buffer = made else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let context = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue)
            {
                context.translateBy(x: 0, y: Double(height))
                context.scaleBy(x: 1, y: -1)
                draw(context, CGSize(width: width, height: height), time)
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            guard
                adaptor.append(
                    buffer, withPresentationTime: CMTime(seconds: time, preferredTimescale: 600))
            else { throw CocoaError(.fileWriteUnknown) }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: seconds, preferredTimescale: 600))
        await writer.finishWriting()
        return try Data(contentsOf: url)
    }
}

/// An engine that makes no sound, and the player that uses it.
@MainActor
final class ChatMediaSilentPlayer {
    final class Engine: ChatMediaEngine {
        var onEnd: (() -> Void)?
        var onFail: (() -> Void)?
        var onTick: ((Double) -> Void)?
        private(set) var stopCount = 0
        func start(from seconds: Double) -> Bool { true }
        func pause() {}
        func stop() { stopCount += 1 }
        func seek(to seconds: Double) {}
    }

    private(set) var engines: [Engine] = []
    private(set) var playback: ChatMediaPlayback!

    init(block: @escaping @MainActor () -> VoiceSampleBlock? = { nil }) {
        playback = ChatMediaPlayback(
            block: block,
            makeEngine: { [weak self] _ in
                let engine = Engine()
                self?.engines.append(engine)
                return engine
            }, stopSamplePlayer: {})
    }
}
