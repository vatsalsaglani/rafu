import AVFoundation
import Observation
import RafuCore

/// The shape of a sound, read one time with the file it already opened, and
/// kept for the life of the app. Reads every sample, so it runs only once a
/// row is visible and never on the path that starts playing.
nonisolated enum ChatMediaWaveformReader {
    /// Bars across the row, whatever its width on the screen: the view
    /// stretches them, as the prototype's waveform does.
    static let barCount = 100

    @concurrent
    static func read(_ held: ChatMediaSource.Held) async throws -> [Double] {
        guard held.kind == .sound else { return [] }
        let file = try AVAudioFile(
            forReading: held.asset.url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let total = file.length
        guard total > 0 else { return [] }
        let format = file.processingFormat
        let chunk: AVAudioFrameCount = 8_192
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else {
            return []
        }
        var peaks = [Double](repeating: 0, count: barCount)
        var position: Int64 = 0
        while position < total {
            try Task.checkCancellation()
            try file.read(into: buffer, frameCount: chunk)
            let count = Int(buffer.frameLength)
            guard count > 0, let data = buffer.floatChannelData?[0] else { break }
            for i in 0..<count {
                let bucket = min(
                    barCount - 1,
                    Int(Double(position + Int64(i)) / Double(total) * Double(barCount)))
                peaks[bucket] = max(peaks[bucket], Double(abs(data[i])))
            }
            position += Int64(count)
        }
        let top = peaks.max() ?? 0
        guard top > 0 else { return peaks }
        return peaks.map { max(0.06, $0 / top) }
    }
}

/// Keeps the peaks of each sound that a row has already shown. A path with no
/// entry yet draws a flat line until this fills in.
@MainActor
@Observable
final class ChatMediaWaveformCache {
    static let shared = ChatMediaWaveformCache()

    private var cached: [String: [Double]] = [:]

    func cachedPeaks(_ path: String) -> [Double]? { cached[path] }

    /// Nil when the path refuses, the open failed, or the file could not be
    /// read as audio. A sound with no shape worth drawing (silence) still
    /// gives an array, so the row keeps its real, if flat, line.
    func peaks(_ request: ChatSharedFileRequest) async -> [Double]? {
        guard request.refusal == nil, cached[request.file.path] == nil else {
            return cached[request.file.path]
        }
        guard let held = try? await ChatMediaSource.opened(request),
            let result = try? await ChatMediaWaveformReader.read(held), !result.isEmpty
        else { return nil }
        cached[request.file.path] = result
        return result
    }
}
