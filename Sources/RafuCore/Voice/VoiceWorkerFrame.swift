import Foundation

// The binary frames of the voice worker wire (see `VoiceWorkerProtocol.swift`
// for the line-1 request and the limits). Each frame on the wire is 1 byte
// type, 4 bytes little-endian payload length, then the payload. This file
// only codes the frame types of merge 1 (the voice: `T C R S E U M`); the
// frame types of merge 2 (the ears: `O A F X P L H`) are coded and tested
// here too, so the framing never changes between merges, but nothing in the
// app or the helper sends or reads them yet.

/// One binary frame, decoded from its payload. `Equatable` and `Sendable` so
/// tests can compare a round trip with no process.
public enum VoiceWorkerMessage: Equatable, Sendable {
    // To the helper, merge 1.
    /// `T`: UInt32 id, UTF-8 text (at most `maximumSpeakCharacters`).
    case speak(id: UInt32, text: String)
    /// `C`: UInt32 id.
    case cancelSpeak(id: UInt32)

    // To the helper, merge 2 (coded, not yet sent).
    /// `O`: UInt32 id.
    case openUtterance(id: UInt32)
    /// `A`: UInt32 id, Int16 little-endian samples at 16 kHz, raw bytes.
    case utteranceSound(id: UInt32, samples: Data)
    /// `F`: UInt32 id.
    case finishUtterance(id: UInt32)
    /// `X`: UInt32 id.
    case dropUtterance(id: UInt32)

    // From the helper, merge 1.
    /// `R`: which part, its load time and its warm-up time, in milliseconds.
    case ready(part: Part, loadMilliseconds: UInt32, warmUpMilliseconds: UInt32)
    /// `S`: UInt32 id, Float32 little-endian samples at 44,100 Hz, raw bytes.
    case sound(id: UInt32, samples: Data)
    /// `E`: UInt32 id, how the piece ended.
    case pieceEnd(id: UInt32, result: PieceResult)
    /// `M`: the peak memory footprint in bytes (`ledger_phys_footprint_peak`).
    case memory(peakFootprintBytes: UInt64)

    // From the helper, merge 2 (coded, not yet read).
    /// `P`: UInt32 id, the whole text of the utterance so far.
    case partialText(id: UInt32, text: String)
    /// `L`: UInt32 id, the final text.
    case finalText(id: UInt32, text: String)
    /// `H`: UInt32 id, why the utterance failed.
    case utteranceFailed(id: UInt32, reason: UtteranceFailureReason)
    /// `U`: which part is unavailable, and why.
    case partUnavailable(part: Part, reason: PartUnavailableReason)

    public enum Part: UInt8, Equatable, Sendable {
        case voice = 1
        case ears = 2
    }

    public enum PieceResult: UInt8, Equatable, Sendable {
        case made = 0
        case cancelled = 1
        case failed = 2
    }

    public enum UtteranceFailureReason: UInt8, Equatable, Sendable {
        case noFreeRecognizer = 1
        case engineError = 2
    }

    public enum PartUnavailableReason: UInt8, Equatable, Sendable {
        case modelMissing = 1
        case loadFailed = 2
    }
}

/// Why a frame could not be made or read.
public enum VoiceWorkerFrameError: Error, Equatable, Sendable {
    case textTooLong
    case badUTF8
    case tooManySamples
    case oversizePayload
    case unknownType
    case truncatedPayload
}

extension VoiceWorkerMessage {
    private static let speakType: UInt8 = 0x54  // "T"
    private static let cancelSpeakType: UInt8 = 0x43  // "C"
    private static let openUtteranceType: UInt8 = 0x4F  // "O"
    private static let utteranceSoundType: UInt8 = 0x41  // "A"
    private static let finishUtteranceType: UInt8 = 0x46  // "F"
    private static let dropUtteranceType: UInt8 = 0x58  // "X"
    private static let readyType: UInt8 = 0x52  // "R"
    private static let soundType: UInt8 = 0x53  // "S"
    private static let pieceEndType: UInt8 = 0x45  // "E"
    private static let partialTextType: UInt8 = 0x50  // "P"
    private static let finalTextType: UInt8 = 0x4C  // "L"
    private static let utteranceFailedType: UInt8 = 0x48  // "H"
    private static let partUnavailableType: UInt8 = 0x55  // "U"
    private static let memoryType: UInt8 = 0x4D  // "M"

    /// The type byte and payload of this message on the wire. Does not
    /// include the 4-byte length prefix (`VoiceWorkerFrameReader` adds it).
    public func encoded() throws(VoiceWorkerFrameError) -> (type: UInt8, payload: Data) {
        switch self {
        case .speak(let id, let text):
            guard text.count <= VoiceWorkerProtocol.maximumSpeakCharacters else {
                throw .textTooLong
            }
            guard let textData = text.data(using: .utf8) else { throw .badUTF8 }
            return (Self.speakType, Self.littleEndian(id) + textData)
        case .cancelSpeak(let id):
            return (Self.cancelSpeakType, Self.littleEndian(id))
        case .openUtterance(let id):
            return (Self.openUtteranceType, Self.littleEndian(id))
        case .utteranceSound(let id, let samples):
            guard samples.count / 2 <= VoiceWorkerProtocol.maximumHearFrameSamples else {
                throw .tooManySamples
            }
            return (Self.utteranceSoundType, Self.littleEndian(id) + samples)
        case .finishUtterance(let id):
            return (Self.finishUtteranceType, Self.littleEndian(id))
        case .dropUtterance(let id):
            return (Self.dropUtteranceType, Self.littleEndian(id))
        case .ready(let part, let loadMilliseconds, let warmUpMilliseconds):
            var payload = Data([part.rawValue])
            payload += Self.littleEndian(loadMilliseconds)
            payload += Self.littleEndian(warmUpMilliseconds)
            return (Self.readyType, payload)
        case .sound(let id, let samples):
            guard samples.count / 4 <= VoiceWorkerProtocol.maximumSpeakFrameSamples else {
                throw .tooManySamples
            }
            return (Self.soundType, Self.littleEndian(id) + samples)
        case .pieceEnd(let id, let result):
            return (Self.pieceEndType, Self.littleEndian(id) + Data([result.rawValue]))
        case .memory(let peakFootprintBytes):
            return (Self.memoryType, Self.littleEndian(peakFootprintBytes))
        case .partialText(let id, let text):
            guard let textData = text.data(using: .utf8),
                textData.count <= VoiceWorkerProtocol.maximumUtteranceTextBytes
            else { throw .textTooLong }
            return (Self.partialTextType, Self.littleEndian(id) + textData)
        case .finalText(let id, let text):
            guard let textData = text.data(using: .utf8),
                textData.count <= VoiceWorkerProtocol.maximumUtteranceTextBytes
            else { throw .textTooLong }
            return (Self.finalTextType, Self.littleEndian(id) + textData)
        case .utteranceFailed(let id, let reason):
            return (Self.utteranceFailedType, Self.littleEndian(id) + Data([reason.rawValue]))
        case .partUnavailable(let part, let reason):
            return (Self.partUnavailableType, Data([part.rawValue, reason.rawValue]))
        }
    }

    /// Decodes a payload of a known type. Thrown for a payload too short for
    /// its fixed fields, a byte that is not one of the named cases, or text
    /// that is not valid UTF-8.
    public static func decode(type: UInt8, payload: Data) throws(VoiceWorkerFrameError)
        -> VoiceWorkerMessage
    {
        let bytes = [UInt8](payload)
        switch type {
        case speakType:
            let id = try id(bytes)
            let text = try utf8(bytes, from: 4)
            guard text.count <= VoiceWorkerProtocol.maximumSpeakCharacters else {
                throw .textTooLong
            }
            return .speak(id: id, text: text)
        case cancelSpeakType: return .cancelSpeak(id: try id(bytes))
        case openUtteranceType: return .openUtterance(id: try id(bytes))
        case utteranceSoundType:
            let id = try id(bytes)
            let samples = Data(bytes.dropFirst(4))
            guard samples.count % 2 == 0,
                samples.count / 2 <= VoiceWorkerProtocol.maximumHearFrameSamples
            else { throw .tooManySamples }
            return .utteranceSound(id: id, samples: samples)
        case finishUtteranceType: return .finishUtterance(id: try id(bytes))
        case dropUtteranceType: return .dropUtterance(id: try id(bytes))
        case readyType:
            guard bytes.count == 9, let part = VoiceWorkerMessage.Part(rawValue: bytes[0]) else {
                throw .truncatedPayload
            }
            return .ready(
                part: part, loadMilliseconds: uint32(bytes, at: 1),
                warmUpMilliseconds: uint32(bytes, at: 5))
        case soundType:
            let id = try id(bytes)
            let samples = Data(bytes.dropFirst(4))
            guard samples.count % 4 == 0,
                samples.count / 4 <= VoiceWorkerProtocol.maximumSpeakFrameSamples
            else { throw .tooManySamples }
            return .sound(id: id, samples: samples)
        case pieceEndType:
            guard bytes.count == 5, let result = VoiceWorkerMessage.PieceResult(rawValue: bytes[4])
            else { throw .truncatedPayload }
            return .pieceEnd(id: try id(bytes), result: result)
        case memoryType:
            guard bytes.count == 8 else { throw .truncatedPayload }
            return .memory(peakFootprintBytes: uint64(bytes, at: 0))
        case partialTextType:
            return .partialText(id: try id(bytes), text: try utf8(bytes, from: 4))
        case finalTextType:
            return .finalText(id: try id(bytes), text: try utf8(bytes, from: 4))
        case utteranceFailedType:
            guard bytes.count == 5,
                let reason = VoiceWorkerMessage.UtteranceFailureReason(rawValue: bytes[4])
            else { throw .truncatedPayload }
            return .utteranceFailed(id: try id(bytes), reason: reason)
        case partUnavailableType:
            guard bytes.count == 2, let part = VoiceWorkerMessage.Part(rawValue: bytes[0]),
                let reason = VoiceWorkerMessage.PartUnavailableReason(rawValue: bytes[1])
            else { throw .truncatedPayload }
            return .partUnavailable(part: part, reason: reason)
        default:
            throw .unknownType
        }
    }

    private static func id(_ bytes: [UInt8]) throws(VoiceWorkerFrameError) -> UInt32 {
        guard bytes.count >= 4 else { throw .truncatedPayload }
        return uint32(bytes, at: 0)
    }

    private static func utf8(_ bytes: [UInt8], from offset: Int) throws(VoiceWorkerFrameError)
        -> String
    {
        guard bytes.count >= offset else { throw .truncatedPayload }
        guard let text = String(bytes: bytes[offset...], encoding: .utf8) else { throw .badUTF8 }
        return text
    }

    private static func uint32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        var value: UInt32 = 0
        for index in 0..<4 { value |= UInt32(bytes[offset + index]) << (8 * index) }
        return value
    }

    private static func uint64(_ bytes: [UInt8], at offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0..<8 { value |= UInt64(bytes[offset + index]) << (8 * index) }
        return value
    }

    private static func littleEndian(_ value: UInt32) -> Data {
        var data = Data(capacity: 4)
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        return data
    }

    private static func littleEndian(_ value: UInt64) -> Data {
        var data = Data(capacity: 8)
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        return data
    }
}

/// Reads frames from a byte stream that can split anywhere, also inside the
/// 5-byte header (1 byte type, 4 bytes little-endian length).
public struct VoiceWorkerFrameReader: Sendable {
    private static let headerBytes = 5

    private var buffer = Data()

    public init() {}

    /// Bytes not yet part of a whole frame.
    public var pendingByteCount: Int { buffer.count }

    /// The decoded messages now complete in the stream. Throws for a length
    /// over `maximumPayloadBytes` or a payload this codec cannot decode; the
    /// caller must end the connection.
    public mutating func append(_ bytes: Data) throws(VoiceWorkerFrameError)
        -> [VoiceWorkerMessage]
    {
        buffer.append(bytes)
        var messages: [VoiceWorkerMessage] = []
        var cursor = buffer.startIndex
        while buffer.endIndex - cursor >= Self.headerBytes {
            let type = buffer[cursor]
            var length: UInt32 = 0
            for index in 0..<4 {
                length |= UInt32(buffer[cursor + 1 + index]) << (8 * index)
            }
            guard length <= UInt32(VoiceWorkerProtocol.maximumPayloadBytes) else {
                throw .oversizePayload
            }
            let payloadStart = cursor + Self.headerBytes
            guard buffer.endIndex - payloadStart >= Int(length) else { break }
            let payload = Data(buffer[payloadStart..<(payloadStart + Int(length))])
            messages.append(try VoiceWorkerMessage.decode(type: type, payload: payload))
            cursor = payloadStart + Int(length)
        }
        if cursor > buffer.startIndex { buffer = Data(buffer[cursor...]) }
        return messages
    }

    /// The full wire bytes of a message: type, little-endian length, payload.
    public static func encode(_ message: VoiceWorkerMessage) throws(VoiceWorkerFrameError) -> Data {
        let (type, payload) = try message.encoded()
        guard payload.count <= VoiceWorkerProtocol.maximumPayloadBytes else {
            throw .oversizePayload
        }
        var data = Data(capacity: Self.headerBytes + payload.count)
        data.append(type)
        withUnsafeBytes(of: UInt32(payload.count).littleEndian) { data.append(contentsOf: $0) }
        data.append(payload)
        return data
    }
}
