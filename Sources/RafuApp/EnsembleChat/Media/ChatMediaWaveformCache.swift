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
    /// Above this, a file reads 72 spaced windows instead of every sample.
    static let longSeconds = 600.0
    static let longWindows = 72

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
        let isLong = Double(total) / format.sampleRate > longSeconds
        if isLong {
            let span = max(total - Int64(chunk), 0)
            for window in 0..<longWindows {
                try Task.checkCancellation()
                let start = Int64(
                    (Double(window) / Double(max(longWindows - 1, 1))) * Double(span))
                file.framePosition = start
                try file.read(into: buffer, frameCount: chunk)
                accumulate(buffer, at: start, total: total, into: &peaks)
            }
        } else {
            var position: Int64 = 0
            while position < total {
                try Task.checkCancellation()
                try file.read(into: buffer, frameCount: chunk)
                guard buffer.frameLength > 0 else { break }
                accumulate(buffer, at: position, total: total, into: &peaks)
                position += Int64(buffer.frameLength)
            }
        }
        let top = peaks.max() ?? 0
        guard top > 0 else { return peaks }
        return peaks.map { max(0.06, $0 / top) }
    }

    /// The loudest of all channels at each frame: a recording with sound on
    /// only one channel still draws a real shape, not a flat line.
    private static func accumulate(
        _ buffer: AVAudioPCMBuffer, at position: Int64, total: Int64, into peaks: inout [Double]
    ) {
        let count = Int(buffer.frameLength)
        guard count > 0, let channels = buffer.floatChannelData else { return }
        let channelCount = Int(buffer.format.channelCount)
        for i in 0..<count {
            var sample = 0.0
            for c in 0..<channelCount { sample = max(sample, Double(abs(channels[c][i]))) }
            let bucket = min(
                barCount - 1, Int(Double(position + Int64(i)) / Double(total) * Double(barCount)))
            peaks[bucket] = max(peaks[bucket], sample)
        }
    }
}

/// Keeps the peaks of each sound that a row has already shown, by path and the
/// stamp (size and time) it had then. A path with no entry yet, or whose
/// stamp changed, draws a flat line until this reads it again.
@MainActor
@Observable
final class ChatMediaWaveformCache {
    static let shared = ChatMediaWaveformCache()
    /// Entries in memory at once; the oldest leaves first.
    static let limit = 200

    private var cached: [String: (stamp: ChatAttachmentThumbnails.Stamp, peaks: [Double])] = [:]
    private var order: [String] = []

    /// Only when the file has not changed since this cached it: a stale entry
    /// never shows, even for a moment.
    func cachedPeaks(_ path: String) -> [Double]? { cached[path]?.peaks }

    /// Nil when the path refuses, the open failed, the file could not be read
    /// as audio, or the bytes are only on a network place (M15): a row then
    /// shows the name and the play button, and a press loads it instead.
    func peaks(_ request: ChatSharedFileRequest) async -> [Double]? {
        guard request.refusal == nil else { return nil }
        guard let held = try? await ChatMediaSource.opened(request) else { return nil }
        guard !held.isInCloudOnly, !ChatMediaReads.waitsForNetwork(request) else { return nil }
        if let existing = cached[request.file.path], existing.stamp == held.stamp {
            return existing.peaks
        }
        guard let result = try? await ChatMediaWaveformReader.read(held), !result.isEmpty else {
            forget(request.file.path)
            return nil
        }
        remember(request.file.path, stamp: held.stamp, peaks: result)
        return result
    }

    private func remember(
        _ path: String, stamp: ChatAttachmentThumbnails.Stamp, peaks: [Double]
    ) {
        cached[path] = (stamp, peaks)
        order.removeAll { $0 == path }
        order.append(path)
        while order.count > Self.limit { cached[order.removeFirst()] = nil }
    }

    private func forget(_ path: String) {
        cached[path] = nil
        order.removeAll { $0 == path }
    }
}

/// The one place that decides whether a read may wait for a network: a shared
/// folder that is itself on `/Volumes/` (M15). Never for a project or an
/// attachment, which are always local.
nonisolated enum ChatMediaReads {
    static func waitsForNetwork(_ request: ChatSharedFileRequest) -> Bool {
        request.place == .allowed && request.file.path.hasPrefix("/Volumes/")
    }
}
