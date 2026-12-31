import Foundation
import Testing

@testable import RafuCore

@Suite("Voice worker frames")
struct VoiceWorkerFrameTests {
    private static let sampleMessages: [VoiceWorkerMessage] = [
        .speak(id: 1, text: "Hello there."),
        .cancelSpeak(id: 1),
        .openUtterance(id: 2),
        .utteranceSound(id: 2, samples: Data([1, 0, 2, 0])),
        .finishUtterance(id: 2),
        .dropUtterance(id: 2),
        .ready(part: .voice, loadMilliseconds: 120, warmUpMilliseconds: 3_000),
        .ready(part: .ears, loadMilliseconds: 140, warmUpMilliseconds: 20),
        .sound(id: 1, samples: Data([1, 0, 0, 0, 2, 0, 0, 0])),
        .pieceEnd(id: 1, result: .made),
        .pieceEnd(id: 1, result: .cancelled),
        .pieceEnd(id: 1, result: .failed),
        .memory(peakFootprintBytes: 123_456_789),
        .partialText(id: 2, text: "how many"),
        .finalText(id: 2, text: "how many agents"),
        .utteranceFailed(id: 2, reason: .noFreeRecognizer),
        .utteranceFailed(id: 2, reason: .engineError),
        .partUnavailable(part: .voice, reason: .modelMissing),
        .partUnavailable(part: .ears, reason: .loadFailed),
    ]

    @Test("Every message of the table round-trips through the wire bytes")
    func roundTrip() throws {
        for message in Self.sampleMessages {
            let encoded = try VoiceWorkerFrameReader.encode(message)
            var reader = VoiceWorkerFrameReader()
            let decoded = try reader.append(encoded)
            #expect(decoded == [message], "\(message)")
            #expect(reader.pendingByteCount == 0)
        }
    }

    @Test("A stream that arrives split at any byte still decodes in order")
    func splitAnywhere() throws {
        var data = Data()
        for message in Self.sampleMessages {
            data.append(try VoiceWorkerFrameReader.encode(message))
        }
        for chunkSize in [1, 2, 3, 7, 64] {
            var reader = VoiceWorkerFrameReader()
            var decoded: [VoiceWorkerMessage] = []
            var cursor = data.startIndex
            while cursor < data.endIndex {
                let end =
                    data.index(cursor, offsetBy: chunkSize, limitedBy: data.endIndex)
                    ?? data.endIndex
                decoded += try reader.append(Data(data[cursor..<end]))
                cursor = end
            }
            #expect(decoded == Self.sampleMessages, "chunk size \(chunkSize)")
            #expect(reader.pendingByteCount == 0)
        }
    }

    @Test("Text over the limit is refused when encoding")
    func textTooLong() {
        let long = String(repeating: "a", count: VoiceWorkerProtocol.maximumSpeakCharacters + 1)
        #expect(throws: VoiceWorkerFrameError.textTooLong) {
            try VoiceWorkerFrameReader.encode(.speak(id: 1, text: long))
        }
    }

    @Test("Too many samples are refused when encoding")
    func tooManySamples() {
        let samples = Data(count: (VoiceWorkerProtocol.maximumHearFrameSamples + 1) * 2)
        #expect(throws: VoiceWorkerFrameError.tooManySamples) {
            try VoiceWorkerFrameReader.encode(.utteranceSound(id: 1, samples: samples))
        }
        let speakSamples = Data(count: (VoiceWorkerProtocol.maximumSpeakFrameSamples + 1) * 4)
        #expect(throws: VoiceWorkerFrameError.tooManySamples) {
            try VoiceWorkerFrameReader.encode(.sound(id: 1, samples: speakSamples))
        }
    }

    @Test("An unknown type byte ends the connection")
    func unknownType() {
        #expect(throws: VoiceWorkerFrameError.unknownType) {
            try VoiceWorkerMessage.decode(type: 0x5A, payload: Data())
        }
    }

    @Test("A payload too short for its fixed fields is refused")
    func truncatedPayload() {
        #expect(throws: VoiceWorkerFrameError.truncatedPayload) {
            try VoiceWorkerMessage.decode(type: UInt8(ascii: "C"), payload: Data([1, 2]))
        }
        #expect(throws: VoiceWorkerFrameError.truncatedPayload) {
            try VoiceWorkerMessage.decode(type: UInt8(ascii: "R"), payload: Data([1, 2]))
        }
    }

    @Test("A length over the payload limit ends the connection")
    func oversizePayload() throws {
        var reader = VoiceWorkerFrameReader()
        var header = Data([UInt8(ascii: "T")])
        withUnsafeBytes(of: UInt32(VoiceWorkerProtocol.maximumPayloadBytes + 1).littleEndian) {
            header.append(contentsOf: $0)
        }
        #expect(throws: VoiceWorkerFrameError.oversizePayload) {
            _ = try reader.append(header)
        }
    }
}
