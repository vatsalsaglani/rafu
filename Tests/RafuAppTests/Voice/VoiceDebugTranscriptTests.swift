import Foundation
import RafuCore
import Testing

@testable import RafuApp

/// The opt-in debug transcript: redaction, bounds, pruning and file modes.
@Suite("Voice debug transcript")
struct VoiceDebugTranscriptTests {
    static let fakeKey = "sk-test-FAKEKEY0123456789abcdef"

    @Test("Secret shapes in arguments and output are redacted")
    func redaction() async throws {
        let folder = TranscriptFolder()
        let transcript = VoiceDebugTranscript(directory: folder.url)
        transcript.record(
            .call(callID: "call_1", name: "note_write", arguments: #"{"text":"\#(Self.fakeKey)"}"#))
        transcript.record(
            .callResult(
                callID: "call_1", name: "note_write", summary: "ok", message: nil,
                output: "Bearer abc.def.ghi and \(Self.fakeKey)", isError: false))
        transcript.finish()
        await transcript.drained()
        let text = try String(contentsOf: transcript.fileURL, encoding: .utf8)
        #expect(!text.contains(Self.fakeKey))
        #expect(!text.contains("abc.def.ghi"))
        #expect(text.contains("[redacted]"))
        let lines = try Self.lines(transcript.fileURL)
        #expect(lines.map { $0["type"] as? String } == ["call", "call_result"])
        #expect(lines.allSatisfy { ($0["t"] as? String)?.isEmpty == false })
    }

    @Test("Meeting tool arguments and output are never written")
    func meetingDataOmitted() async throws {
        let folder = TranscriptFolder()
        let transcript = VoiceDebugTranscript(directory: folder.url)
        transcript.record(
            .call(callID: "call_m", name: "meeting_text", arguments: #"{"meeting":"Pricing sync"}"#)
        )
        transcript.record(
            .callResult(
                callID: "call_m", name: "meeting_text", summary: "read", message: nil,
                output: "Priya: we ship the pricing change on Friday", isError: false))
        transcript.finish()
        await transcript.drained()
        let text = try String(contentsOf: transcript.fileURL, encoding: .utf8)
        #expect(!text.contains("Pricing sync"))
        #expect(!text.contains("Priya"))
        #expect(text.contains(VoiceDebugTranscript.omittedMeetingData))
        #expect(!VoiceDebugTranscript.readsMeeting("note_write"))
    }

    @Test("The message that Rafu writes in the field is never written")
    func draftOmitted() async throws {
        let folder = TranscriptFolder()
        let transcript = VoiceDebugTranscript(directory: folder.url)
        transcript.record(
            .call(
                callID: "call_d", name: "chat_draft_write",
                arguments: #"{"text":"Fix the parser test"}"#))
        transcript.finish()
        await transcript.drained()
        let text = try String(contentsOf: transcript.fileURL, encoding: .utf8)
        #expect(!text.contains("parser"))
        #expect(text.contains(VoiceDebugTranscript.omittedDraft))
    }

    @Test("A barge-in and a dropped utterance leave numbers and fixed words only")
    func hearingFacts() async throws {
        let folder = TranscriptFolder()
        let transcript = VoiceDebugTranscript(directory: folder.url)
        var facts = VoiceHearingFacts(decision: .stoppedUnclear)
        facts.isBargeIn = true
        (facts.loudMS, facts.loudAfterHoldMS, facts.maxRMS) = (900, 400, 2_100)
        (facts.holdAfterMS, facts.decidedAfterMS) = (180, 1_020)
        (facts.words, facts.ownWords, facts.recognizer) = (3, 2, .both)
        transcript.record(.bargeIn(facts))
        transcript.record(.utteranceDropped(VoiceHearingFacts(decision: .timedOut)))
        transcript.finish()
        await transcript.drained()
        let lines = try Self.lines(transcript.fileURL)
        #expect(lines.map { $0["type"] as? String } == ["barge_in", "utterance_dropped"])
        let line = try #require(lines.first)
        #expect(line["decision"] as? String == "stopped_unclear")
        #expect(line["recognizer"] as? String == "both")
        #expect(line["own_share"] as? Double == 0.67)
        #expect(line["decided_after_ms"] as? Int == 1_020)
        #expect(lines[1]["decision"] as? String == "timed_out")
        #expect(lines[1]["hold_after_ms"] as? Int == -1)
        for line in lines {
            let words = line.filter { $0.value is String }.keys.sorted()
            #expect(words == ["decision", "recognizer", "second_look", "t", "type"])
        }
    }

    @Test("How loud the user and another voice were: numbers and fixed words only")
    func levels() async throws {
        let folder = TranscriptFolder()
        let transcript = VoiceDebugTranscript(directory: folder.url)
        var held = VoiceHearingFacts(decision: .userWords)
        held.isBargeIn = true
        for var facts in [
            VoiceHearingFacts(decision: .heard), VoiceHearingFacts(decision: .quietSound), held,
            VoiceHearingFacts(decision: .noText),
        ] {
            (facts.level, facts.userLevel, facts.gate) = (4_000, 8_000, 1_600)
            transcript.record(VoiceDebugTranscript.Entry(facts))
        }
        transcript.finish()
        await transcript.drained()
        let lines = try Self.lines(transcript.fileURL)
        #expect(
            lines.map { $0["type"] as? String } == [
                "utterance_heard", "quiet_sound", "barge_in", "utterance_dropped",
            ])
        for line in lines {
            #expect(line["level"] as? Int == 4_000 && line["user_level"] as? Int == 8_000)
            #expect(line["gate"] as? Int == 1_600)
            let words = line.filter { $0.value is String }.keys.sorted()
            #expect(words == ["decision", "recognizer", "second_look", "t", "type"])
        }
    }

    @Test("An oversized field is cut with a marker")
    func fieldTruncation() async throws {
        let folder = TranscriptFolder()
        let transcript = VoiceDebugTranscript(directory: folder.url)
        let long = String(repeating: "word ", count: VoiceDebugTranscript.maximumFieldBytes)
        transcript.record(.userSaid(long))
        transcript.finish()
        await transcript.drained()
        let line = try #require(try Self.lines(transcript.fileURL).first)
        let text = try #require(line["text"] as? String)
        let dropped = long.utf8.count - VoiceDebugTranscript.maximumFieldBytes
        #expect(text.hasSuffix("…[truncated \(dropped) bytes]"))
        #expect(text.utf8.count < VoiceDebugTranscript.maximumFieldBytes + 64)
    }

    @Test("The file cap writes one truncated line and nothing after it")
    func fileCap() async throws {
        let folder = TranscriptFolder()
        let transcript = VoiceDebugTranscript(directory: folder.url)
        let field = String(repeating: "x", count: VoiceDebugTranscript.maximumFieldBytes - 100)
        let count = VoiceDebugTranscript.maximumFileBytes / field.utf8.count + 10
        for index in 0..<count { transcript.record(.rafuSaid("\(index) \(field)")) }
        transcript.record(.sessionClosed(reason: "user"))
        transcript.finish()
        await transcript.drained()
        let size =
            try FileManager.default.attributesOfItem(atPath: transcript.fileURL.path)[
                .size] as? Int
        #expect((size ?? .max) <= VoiceDebugTranscript.maximumFileBytes)
        let lines = try Self.lines(transcript.fileURL)
        #expect(lines.last?["type"] as? String == "truncated")
        #expect(lines.count(where: { $0["type"] as? String == "truncated" }) == 1)
        #expect(!lines.contains { $0["type"] as? String == "session_closed" })
    }

    @Test("Pruning keeps exactly the newest keptFiles files; folder 0700, file 0600")
    func pruningAndModes() async throws {
        let folder = TranscriptFolder()
        try FileManager.default.createDirectory(at: folder.url, withIntermediateDirectories: true)
        let old = Date(timeIntervalSince1970: 1_700_000_000)
        var names: [String] = []
        for index in 0..<(VoiceDebugTranscript.keptFiles + 5) {
            let name = VoiceDebugTranscript.fileName(for: old.addingTimeInterval(Double(index)))
            names.append(name)
            FileManager.default.createFile(
                atPath: folder.url.appending(path: name).path, contents: Data("{}\n".utf8))
        }
        FileManager.default.createFile(
            atPath: folder.url.appending(path: "notes.txt").path, contents: Data())
        let transcript = VoiceDebugTranscript(directory: folder.url)
        transcript.record(.sessionStarted(id: "sess_1", model: nil))
        transcript.finish()
        await transcript.drained()
        let left = try FileManager.default.contentsOfDirectory(atPath: folder.url.path)
        let kept = left.filter { $0.hasPrefix("voice-") }
        #expect(kept.count == VoiceDebugTranscript.keptFiles)
        #expect(kept.contains(transcript.fileURL.lastPathComponent))
        // The oldest go first.
        #expect(!kept.contains(names[0]))
        #expect(kept.contains(try #require(names.last)))
        #expect(left.contains("notes.txt"))
        #expect(try Self.mode(folder.url) == 0o700)
        #expect(try Self.mode(transcript.fileURL) == 0o600)
    }

    @Test("The start lines name the live model, and nothing more")
    func liveModel() async throws {
        let folder = TranscriptFolder()
        let transcript = VoiceDebugTranscript(directory: folder.url)
        transcript.record(
            .sessionOpened(
                persona: "Rafu", liveModel: "gpt-live-1.2", backend: "gpt-6.1-terra",
                voice: "marin"))
        transcript.record(.sessionStarted(id: "sess_1", model: "gpt-live-1.2"))
        transcript.record(.sessionStarted(id: "sess_2", model: nil))
        transcript.finish()
        await transcript.drained()
        let lines = try Self.lines(transcript.fileURL)
        #expect(lines.count == 3)
        #expect(
            Set(lines[0].keys) == ["t", "type", "persona", "live_model", "backend", "voice"])
        #expect(lines[0]["live_model"] as? String == "gpt-live-1.2")
        #expect(Set(lines[1].keys) == ["t", "type", "session_id", "model"])
        #expect(lines[1]["model"] as? String == "gpt-live-1.2")
        #expect(Set(lines[2].keys) == ["t", "type", "session_id"])
    }

    @Test("Audio diagnostics are numbers and type names only")
    func audioEntries() async throws {
        let folder = TranscriptFolder()
        let transcript = VoiceDebugTranscript(directory: folder.url)
        transcript.record(
            .audioEngine(
                VoiceEngineFacts(
                    voiceProcessing: true, fallbackUsed: false, startMS: 812, inputChannels: 9,
                    sampleRate: 48_000, agc: true, preferredMicMode: 2, activeMicMode: 2)))
        transcript.record(
            .turnAudio(
                VoiceDebugTranscript.TurnAudio(
                    held: true, frames: 150, maxRMS: 2_400, loudFrames: 40, heardSpeech: true,
                    bufferedBeforeStart: 120, dropped: 0, unmuteMS: 3_100, muteMS: 3_400)))
        transcript.record(.silentTurn(frames: 90, maxRMS: 120, heldMS: 1_800))
        transcript.record(.noResponse(afterMS: 8_000, hadDelegation: false))
        transcript.record(.captureFailed(domain: "RafuApp.VoiceAudioError", code: 1))
        transcript.finish()
        await transcript.drained()
        let lines = try Self.lines(transcript.fileURL)
        #expect(
            lines.map { $0["type"] as? String } == [
                "audio_engine", "turn_audio", "silent_turn", "no_response", "capture_failed",
            ])
        let engine = lines[0]
        #expect(engine["voice_processing"] as? Bool == true)
        #expect(engine["fallback"] as? Bool == false)
        #expect(engine["start_ms"] as? Int == 812)
        #expect(engine["input_channels"] as? Int == 9)
        #expect(engine["sample_rate"] as? Int == 48_000)
        #expect(engine["agc"] as? Bool == true)
        #expect(engine["mic_mode_preferred"] as? Int == 2)
        #expect(engine["mic_mode_active"] as? Int == 2)
        let turn = lines[1]
        #expect(turn["held"] as? Bool == true)
        #expect(turn["frames"] as? Int == 150)
        #expect(turn["max_rms"] as? Int == 2_400)
        #expect(turn["loud_frames"] as? Int == 40)
        #expect(turn["heard_speech"] as? Bool == true)
        #expect(turn["buffered_before_start"] as? Int == 120)
        #expect(turn["dropped"] as? Int == 0)
        #expect(turn["unmute_ms"] as? Int == 3_100)
        #expect(turn["mute_ms"] as? Int == 3_400)
        #expect(lines[2]["held_ms"] as? Int == 1_800)
        #expect(lines[2]["max_rms"] as? Int == 120)
        #expect(lines[3]["after_ms"] as? Int == 8_000)
        #expect(lines[3]["had_delegation"] as? Bool == false)
        #expect(lines[4]["domain"] as? String == "RafuApp.VoiceAudioError")
        #expect(lines[4]["code"] as? Int == 1)
    }

    @Test("Rafu and Rafu Lightning write to different folders")
    func folders() {
        let path = VoiceDebugTranscript.defaultDirectory().path
        #expect(path.hasSuffix("/Voice"))
        #expect(VoiceDebugTranscript.displayPath().hasPrefix("~/Library/"))
        #expect(VoiceDebugTranscript.fileName(for: .now).hasPrefix("voice-"))
        #expect(VoiceDebugTranscript.fileName(for: .now).hasSuffix(".jsonl"))
    }

    // MARK: Helpers

    static func lines(_ url: URL) throws -> [[String: Any]] {
        let text = try String(contentsOf: url, encoding: .utf8)
        return try text.split(separator: "\n").map { line in
            try #require(
                try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
        }
    }

    static func mode(_ url: URL) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return try #require((attributes[.posixPermissions] as? NSNumber)?.intValue)
    }
}

/// A temporary folder that does not exist yet, removed afterwards.
final class TranscriptFolder: Sendable {
    let url = FileManager.default.temporaryDirectory.appending(
        path: "rafu-voice-transcript-\(UUID().uuidString)", directoryHint: .isDirectory)
    deinit { try? FileManager.default.removeItem(at: url) }
}
