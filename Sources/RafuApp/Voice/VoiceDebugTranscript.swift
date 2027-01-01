import Foundation
import RafuCore

/// The opt-in debug transcript (Settings ▸ Voice ▸ Debugging; ADR 0035
/// amendment). One JSONL file per voice session: what the user said, what
/// Rafu said, and every tool call with its arguments and result. It never
/// receives the key, request headers or audio.
///
/// `record` only yields to one ordered stream, so the main actor never
/// waits for the disk. One drain task owns the file: it creates the folder
/// (0700) and the file (0600), keeps the newest `keptFiles` files, redacts
/// secret shapes, bounds every field and the whole file, and closes the file
/// when the stream ends.
nonisolated struct VoiceDebugTranscript: Sendable {
    enum Entry: Sendable {
        case sessionOpened(persona: String, liveModel: String, backend: String, voice: String)
        /// `model` is the live model that the server echoes.
        case sessionStarted(id: String, model: String?)
        case sessionClosed(reason: String)
        case sessionFailed(reason: String)
        case serverError(code: String?, message: String?)
        case userSaid(String)
        case rafuSaid(String)
        /// The sentence Rafu composed for an agent that finished or waits.
        case agentUpdate(String)
        case delegation(id: String, target: String?)
        case call(callID: String, name: String, arguments: String)
        case callResult(
            callID: String, name: String, summary: String, message: String?, output: String,
            isError: Bool)
        case confirm(tool: String, answer: String)
        // Audio diagnostics: numbers and type names only, never audio or text.
        case audioEngine(VoiceEngineFacts)
        case turnAudio(TurnAudio)
        case silentTurn(frames: Int, maxRMS: Int, heldMS: Int)
        case noResponse(afterMS: Int, hadDelegation: Bool)
        case captureFailed(domain: String, code: Int)
        /// The user, or a noise, over the voice of Rafu.
        case bargeIn(VoiceHearingFacts)
        /// A sound that gave no words of the user.
        case utteranceDropped(VoiceHearingFacts)
        /// A sound that gave words of the user: how loud it was.
        case utteranceHeard(VoiceHearingFacts)
        /// Sound that is too quiet to be the user.
        case quietSound(VoiceHearingFacts)

        init(_ facts: VoiceHearingFacts) {
            self =
                switch facts.decision {
                case .heard: .utteranceHeard(facts)
                case .quietSound: .quietSound(facts)
                default: facts.isBargeIn ? .bargeIn(facts) : .utteranceDropped(facts)
                }
        }
    }

    /// One capture stream as its sender saw it. Offsets are milliseconds
    /// from the session open; -1 means "did not happen".
    struct TurnAudio: Equatable, Sendable {
        var held = false
        var frames = 0
        var maxRMS = 0
        /// Frames at or above `VoiceAudioFormat.localSpeechRMS`.
        var loudFrames = 0
        var heardSpeech = false
        /// Frames the capture yielded before `session.started`.
        var bufferedBeforeStart = 0
        var dropped = 0
        var unmuteMS = -1
        var muteMS = -1
    }

    /// One entry with the time it was recorded, not the time it was written.
    struct Line: Sendable {
        let date: Date
        let entry: Entry
    }

    static let maximumFileBytes = 2 * 1_024 * 1_024
    static let maximumFieldBytes = 16 * 1_024
    static let keptFiles = 20
    /// Entries waiting for the disk. Only a stalled disk fills it; the
    /// oldest entries then go.
    static let bufferedEntries = 1_024
    static let filePrefix = "voice-"
    static let fileExtension = "jsonl"

    /// `~/Library/Logs/<app name>/Voice`, so Rafu and Rafu Lightning never
    /// share a folder.
    static func defaultDirectory(identity: RafuAppIdentity = .current) -> URL {
        let library =
            FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library")
        return library.appending(path: "Logs", directoryHint: .isDirectory)
            .appending(path: identity.displayName, directoryHint: .isDirectory)
            .appending(path: "Voice", directoryHint: .isDirectory)
    }

    /// The folder as the Settings footer shows it.
    static func displayPath(identity: RafuAppIdentity = .current) -> String {
        "~/Library/Logs/\(identity.displayName)/Voice"
    }

    let fileURL: URL
    private let continuation: AsyncStream<Line>.Continuation
    private let drainTask: Task<Void, Never>

    init(directory: URL, now: Date = .now) {
        let fileURL = directory.appending(path: Self.fileName(for: now))
        let (stream, continuation) = AsyncStream.makeStream(
            of: Line.self, bufferingPolicy: .bufferingNewest(Self.bufferedEntries))
        self.fileURL = fileURL
        self.continuation = continuation
        drainTask = Task {
            await Self.drain(stream, directory: directory, fileURL: fileURL)
        }
    }

    /// Synchronous and ordered; never waits for the disk.
    func record(_ entry: Entry) {
        continuation.yield(Line(date: .now, entry: entry))
    }

    /// Ends the stream; the drain writes what is left and closes the file.
    func finish() { continuation.finish() }

    /// Waits until the drain closed the file. Tests use it after `finish`.
    func drained() async { await drainTask.value }

    // MARK: File

    static func fileName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let suffix = String(format: "%04x", UInt16.random(in: .min ... .max))
        return "\(filePrefix)\(formatter.string(from: date))-\(suffix).\(fileExtension)"
    }

    @concurrent
    static func drain(_ stream: AsyncStream<Line>, directory: URL, fileURL: URL) async {
        guard let handle = openFile(directory: directory, fileURL: fileURL) else {
            for await _ in stream {}
            return
        }
        defer { try? handle.close() }
        // Room for the `truncated` line is reserved, so it always fits.
        let reserved = truncatedLine(at: .now)?.count ?? 0
        var written = 0
        var isFull = false
        for await line in stream {
            guard !isFull, let data = encode(line) else { continue }
            if written + data.count + reserved > maximumFileBytes {
                isFull = true
                if let truncated = truncatedLine(at: line.date) {
                    try? handle.write(contentsOf: truncated)
                }
                continue
            }
            do {
                try handle.write(contentsOf: data)
                written += data.count
            } catch {
                isFull = true
            }
        }
    }

    /// Creates the folder (0700) and the file (0600), after pruning old
    /// files so that, with the new one, `keptFiles` remain.
    private static func openFile(directory: URL, fileURL: URL) -> FileHandle? {
        let manager = FileManager.default
        do {
            try manager.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        } catch {
            return nil
        }
        prune(directory: directory, keeping: keptFiles - 1)
        guard
            manager.createFile(
                atPath: fileURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
        else { return nil }
        return try? FileHandle(forWritingTo: fileURL)
    }

    /// Deletes all but the newest `count` transcript files. Names start with
    /// the date, so name order is age order.
    static func prune(directory: URL, keeping count: Int) {
        let manager = FileManager.default
        guard
            let names = try? manager.contentsOfDirectory(atPath: directory.path)
        else { return }
        let transcripts =
            names
            .filter { $0.hasPrefix(filePrefix) && $0.hasSuffix(".\(fileExtension)") }
            .sorted(by: >)
        for name in transcripts.dropFirst(max(0, count)) {
            try? manager.removeItem(at: directory.appending(path: name))
        }
    }

    // MARK: Encoding

    private static func truncatedLine(at date: Date) -> Data? {
        line(["t": timestamp(date), "type": "truncated"])
    }

    static func encode(_ line: Line) -> Data? {
        var object = fields(line.entry)
        object["t"] = timestamp(line.date)
        return Self.line(object)
    }

    private static func line(_ object: [String: Any]) -> Data? {
        guard
            var data = try? JSONSerialization.data(
                withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return nil }
        data.append(0x0A)
        return data
    }

    private static func timestamp(_ date: Date) -> String {
        Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(date)
    }

    /// The meeting tools carry meeting titles, dates, text and names. The
    /// debug transcript never writes their arguments or output to disk.
    static let omittedMeetingData = "[meeting data omitted]"

    /// The text that Rafu writes in the message field.
    static let omittedDraft = "[message omitted]"

    private static func arguments(_ text: String, of name: String) -> String {
        if readsMeeting(name) { return omittedMeetingData }
        return VoiceChatTools.area.declares(name) ? omittedDraft : clean(text)
    }

    static func readsMeeting(_ name: String) -> Bool {
        VoiceMeetingTools.readingNames.contains(name)
    }

    private static func fields(_ entry: Entry) -> [String: Any] {
        var object: [String: Any]
        switch entry {
        case .sessionOpened(let persona, let liveModel, let backend, let voice):
            object = [
                "type": "session_opened", "persona": clean(persona),
                "live_model": clean(liveModel), "backend": clean(backend), "voice": clean(voice),
            ]
        case .sessionStarted(let id, let model):
            object = ["type": "session_started", "session_id": clean(id)]
            object["model"] = model.map(clean)
        case .sessionClosed(let reason):
            object = ["type": "session_closed", "reason": clean(reason)]
        case .sessionFailed(let reason):
            object = ["type": "session_failed", "reason": clean(reason)]
        case .serverError(let code, let message):
            object = ["type": "server_error"]
            object["code"] = code.map(clean)
            object["message"] = message.map(clean)
        case .userSaid(let text):
            object = ["type": "user_said", "text": clean(text)]
        case .rafuSaid(let text):
            object = ["type": "rafu_said", "text": clean(text)]
        case .agentUpdate(let text):
            object = ["type": "agent_update", "text": clean(text)]
        case .delegation(let id, let target):
            object = ["type": "delegation", "delegation_id": clean(id)]
            object["target"] = target.map(clean)
        case .call(let callID, let name, let arguments):
            object = [
                "type": "call", "call_id": clean(callID), "name": clean(name),
                "arguments": Self.arguments(arguments, of: name),
            ]
        case .callResult(let callID, let name, let summary, let message, let output, let isError):
            object = [
                "type": "call_result", "call_id": clean(callID), "name": clean(name),
                "summary": clean(summary),
                "output": readsMeeting(name) ? omittedMeetingData : clean(output),
                "is_error": isError,
            ]
            object["message"] = message.map(clean)
        case .confirm(let tool, let answer):
            object = ["type": "confirm", "tool": clean(tool), "answer": clean(answer)]
        case .audioEngine(let facts):
            object = [
                "type": "audio_engine", "voice_processing": facts.voiceProcessing,
                "fallback": facts.fallbackUsed, "start_ms": facts.startMS,
                "input_channels": facts.inputChannels, "sample_rate": facts.sampleRate,
                "agc": facts.agc, "mic_mode_preferred": facts.preferredMicMode,
                "mic_mode_active": facts.activeMicMode,
            ]
        case .turnAudio(let turn):
            object = [
                "type": "turn_audio", "held": turn.held, "frames": turn.frames,
                "max_rms": turn.maxRMS, "loud_frames": turn.loudFrames,
                "heard_speech": turn.heardSpeech,
                "buffered_before_start": turn.bufferedBeforeStart, "dropped": turn.dropped,
                "unmute_ms": turn.unmuteMS, "mute_ms": turn.muteMS,
            ]
        case .silentTurn(let frames, let maxRMS, let heldMS):
            object = [
                "type": "silent_turn", "frames": frames, "max_rms": maxRMS, "held_ms": heldMS,
            ]
        case .noResponse(let afterMS, let hadDelegation):
            object = [
                "type": "no_response", "after_ms": afterMS, "had_delegation": hadDelegation,
            ]
        case .captureFailed(let domain, let code):
            object = ["type": "capture_failed", "domain": clean(domain), "code": code]
        case .bargeIn(let facts):
            object = numbers(of: facts)
            object["type"] = "barge_in"
        case .utteranceDropped(let facts):
            object = numbers(of: facts)
            object["type"] = "utterance_dropped"
        case .utteranceHeard(let facts):
            object = numbers(of: facts)
            object["type"] = "utterance_heard"
        case .quietSound(let facts):
            object = numbers(of: facts)
            object["type"] = "quiet_sound"
        }
        return object
    }

    private static func numbers(of facts: VoiceHearingFacts) -> [String: Any] {
        [
            "decision": facts.decision.rawValue, "recognizer": facts.recognizer.rawValue,
            "second_look": facts.secondLook.rawValue,
            "loud_ms": facts.loudMS, "loud_after_hold_ms": facts.loudAfterHoldMS,
            "max_rms": facts.maxRMS, "level": facts.level, "user_level": facts.userLevel,
            "gate": facts.gate, "hold_after_ms": facts.holdAfterMS,
            "decided_after_ms": facts.decidedAfterMS, "words": facts.words,
            "own_words": facts.ownWords, "own_share": (facts.ownShare * 100).rounded() / 100,
        ]
    }

    /// Secret shapes become `[redacted]`; then the field is cut to
    /// `maximumFieldBytes` of UTF-8 with a marker that says how much went.
    static func clean(_ text: String) -> String {
        let redacted = VoiceOutputScrubber.redactSecrets(text)
        let total = redacted.utf8.count
        guard total > maximumFieldBytes else { return redacted }
        var kept = String.UnicodeScalarView()
        var bytes = 0
        for scalar in redacted.unicodeScalars {
            let size = String(scalar).utf8.count
            if bytes + size > maximumFieldBytes { break }
            kept.append(scalar)
            bytes += size
        }
        return String(kept) + "…[truncated \(total - bytes) bytes]"
    }
}
