import Foundation
import RafuCore

/// Gives out the sound of the sentences at real speed. The voice of the Mac
/// makes sound about 60 times faster than that, and the playback ring of
/// `VoiceAudioIO` keeps only 2 s and drops the rest. Pure: sound and instants
/// go in, blocks come out. `VoiceTextEngine` calls `next` until it gives
/// nothing, then sets a timer for `nextDeadline`.
nonisolated struct VoiceSpeechPacer {
    enum Output: Equatable {
        case sound(Data)
        /// A short sound for the wait. It is no part of a reply.
        case fill(Data)
        /// The first sound of a sentence plays now.
        case started(Int)
        /// The last sound of a sentence played.
        case ended(Int)
    }

    static let block: Duration = .milliseconds(100)
    static let blockBytes = Int(VoiceAudioFormat.sampleRate / 10) * 2
    /// How far the sound goes ahead of the ear, so that a busy main thread
    /// makes no gap. A hold takes back what did not play.
    static let lead: Duration = .milliseconds(300)
    /// `VoiceSession` ends a reply when a silent block comes 600 ms after the
    /// last sound: 700 ms of silence.
    static let silentBlocks = 7
    /// A sound for the wait goes out in smaller steps and hardly ahead, so that
    /// the answer can end it: 80 ms at most, and then a fade-out of 40 ms.
    static let fillStep: Duration = .milliseconds(40)
    static let fillStepBytes = Int(VoiceAudioFormat.sampleRate / 25) * 2

    private struct Sentence {
        let id: Int
        var sound = Data()
        var isComplete = false
        var isStarted = false
        var isFill = false
        /// Only its fade-out is left.
        var isCut = false

        var blockBytes: Int {
            isFill ? VoiceSpeechPacer.fillStepBytes : VoiceSpeechPacer.blockBytes
        }
        var lead: Duration {
            isFill && !isCut ? VoiceSpeechPacer.fillStep : VoiceSpeechPacer.lead
        }
        var hasBlock: Bool {
            sound.count >= blockBytes || (isComplete && !sound.isEmpty)
        }
    }

    private var sentences: [Sentence] = []
    /// `started` and `ended`, at the instant at which the user hears it.
    private var marks: [(at: Duration, output: Output)] = []
    /// When the sound that went out has played.
    private var playedAt: Duration = .zero
    private var silenceLeft = 0
    /// The sound that went out and did not play yet, with its instants.
    private var sent: [(at: Duration, sound: Data)] = []
    private var heldAt: Duration?
    /// The next block comes after a hold, in the middle of a word.
    private var fadesIn = false
    /// What a hold took back. It goes out at once after the hold.
    private var replay: [(at: Duration, sound: Data)] = []

    /// The sound that is made and did not go out.
    var waiting: Duration {
        let bytes = sentences.reduce(0) { $0 + $1.sound.count }
        return Self.duration(bytes: bytes)
    }

    mutating func add(_ id: Int) { sentences.append(Sentence(id: id)) }

    /// A sound for the wait. The first sentence that has sound ends it.
    mutating func addFill(_ id: Int) { sentences.append(Sentence(id: id, isFill: true)) }

    /// There is no sound for it.
    mutating func remove(_ id: Int) { sentences.removeAll { $0.id == id } }

    /// Sound for a sentence that was cleared is dropped.
    mutating func add(sound: Data, to id: Int) {
        guard let index = sentences.firstIndex(where: { $0.id == id }) else { return }
        sentences[index].sound.append(sound)
    }

    mutating func complete(_ id: Int) {
        guard let index = sentences.firstIndex(where: { $0.id == id }) else { return }
        sentences[index].isComplete = true
    }

    /// Stop: nothing more goes out. The session empties its ring too, so the
    /// next sentence can start at once.
    mutating func clear() {
        sentences = []
        marks = []
        playedAt = .zero
        silenceLeft = 0
        sent = []
        heldAt = nil
        fadesIn = false
        replay = []
    }

    /// Flushed: the ring is empty too, so the next sound can start at once.
    /// Else the sound that plays fades out.
    mutating func dropFills(isFlushed: Bool) {
        guard isFlushed else { return cutFills() }
        guard sentences.first?.isFill == true else { return }
        let ids = sentences.filter(\.isFill).map(\.id)
        sentences.removeAll(where: \.isFill)
        marks.removeAll { mark in ids.contains { mark.output == .started($0) } }
        playedAt = .zero
    }

    private mutating func cutFills() {
        for index in sentences.indices where sentences[index].isFill && !sentences[index].isCut {
            let rest =
                sentences[index].isStarted
                ? Data(sentences[index].sound.prefix(Self.fillStepBytes)) : Data()
            sentences[index].sound = Self.scaled(rest, from: 1, to: 0)
            sentences[index].isComplete = true
            sentences[index].isCut = true
        }
    }

    /// Nothing comes out from now on: no sound, and no mark either. The caller
    /// also empties the ring of the session, so what did not play goes back.
    mutating func hold(at now: Duration) {
        guard heldAt == nil else { return }
        heldAt = now
        sent = sent.compactMap { at, sound in
            guard at < now else { return (at, sound) }
            let played =
                Int(((now - at) / .seconds(1) * VoiceAudioFormat.sampleRate).rounded()) * 2
            return played < sound.count ? (now, Data(sound.dropFirst(played))) : nil
        }
    }

    /// Goes on from the sample at which `hold` came, with the marks that are
    /// later than it. The first block fades in.
    mutating func resume(at now: Duration) {
        guard let heldAt else { return }
        self.heldAt = nil
        let wait = now - heldAt
        marks = marks.map { ($0.at + wait, $0.output) }
        fadesIn = true
        replay = sent.map { ($0.at + wait, $0.sound) }
        sent = []
        playedAt = max(playedAt, heldAt) + wait
    }

    mutating func next(at now: Duration) -> Output? {
        guard heldAt == nil else { return nil }
        if !replay.isEmpty {
            let block = replay.removeFirst()
            return .sound(goOut(block.sound, at: block.at))
        }
        if sentences.first?.isFill == true, sentences.first(where: { !$0.isFill })?.hasBlock == true
        {
            cutFills()
        }
        // A sentence with no sound left ends when its last block has played.
        while let first = sentences.first, first.isComplete, first.sound.isEmpty {
            let end = max(playedAt, now)
            if !first.isStarted, !first.isFill { marks.append((end, .started(first.id))) }
            marks.append((end, .ended(first.id)))
            sentences.removeFirst()
        }
        if let mark = marks.first, mark.at <= now {
            marks.removeFirst()
            return mark.output
        }
        if let first = sentences.first, first.hasBlock {
            return now >= playedAt - first.lead ? takeBlock(at: now) : nil
        }
        guard silenceLeft > 0, now >= playedAt else { return nil }
        silenceLeft -= 1
        playedAt = now + Self.block
        return .sound(Data(count: Self.blockBytes))
    }

    /// Always later than `now`, when `next(at: now)` gave nothing.
    var nextDeadline: Duration? {
        guard heldAt == nil else { return nil }
        var times = marks.prefix(1).map(\.at)
        if let first = sentences.first, first.hasBlock {
            times.append(playedAt - first.lead)
        } else if silenceLeft > 0 {
            times.append(playedAt)
        }
        return times.min()
    }

    private mutating func takeBlock(at now: Duration) -> Output {
        let start = max(playedAt, now)
        if !sentences[0].isStarted {
            sentences[0].isStarted = true
            marks.append((start, .started(sentences[0].id)))
        }
        let size = sentences[0].blockBytes
        let block = Data(sentences[0].sound.prefix(size))
        // A new value: `removeFirst` would keep the whole old storage.
        sentences[0].sound = Data(sentences[0].sound.dropFirst(size))
        playedAt = start + Self.duration(bytes: block.count)
        // No silence after it: the session has no reply to end.
        if sentences[0].isFill { return .fill(block) }
        silenceLeft = Self.silentBlocks
        return .sound(goOut(block, at: start))
    }

    /// Keeps the block: a hold can take it back.
    private mutating func goOut(_ block: Data, at start: Duration) -> Data {
        sent.append((start, block))
        // More than the lead and one block is never in the ring.
        if sent.count > 8 { sent.removeFirst() }
        defer { fadesIn = false }
        return fadesIn ? Self.scaled(block, from: 0, to: 1) : block
    }

    private static func duration(bytes: Int) -> Duration {
        .seconds(Double(bytes / 2) / VoiceAudioFormat.sampleRate)
    }

    /// A new level moves over the whole block, so that there is no click.
    static func scaled(_ pcm: Data, from: Double, to: Double) -> Data {
        let count = pcm.count / 2
        guard count > 0 else { return pcm }
        var result = Data(capacity: count * 2)
        pcm.withUnsafeBytes { raw in
            for index in 0..<count {
                let sample = Int16(
                    littleEndian: raw.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))
                let level = from + (to - from) * Double(index + 1) / Double(count)
                let value = Int16(max(-32_768, min(32_767, Double(sample) * level)))
                withUnsafeBytes(of: value.littleEndian) { result.append(contentsOf: $0) }
            }
        }
        return result
    }
}
