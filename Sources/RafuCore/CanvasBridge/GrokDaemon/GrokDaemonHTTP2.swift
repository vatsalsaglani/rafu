import Foundation

/// HTTP/2 (RFC 9113) framing and one unary gRPC exchange at a time, for the
/// Grok daemon client. Pure values: the client owns the socket.
nonisolated enum GrokHTTP2 {
    static let preface = Array("PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n".utf8)
    /// The protocol default `SETTINGS_MAX_FRAME_SIZE`. Rafu does not raise
    /// it, so a larger frame is a protocol error.
    static let maximumFrameSize = 16_384
    static let headerLength = 9

    enum FrameType {
        static let data: UInt8 = 0x0
        static let headers: UInt8 = 0x1
        static let priority: UInt8 = 0x2
        static let resetStream: UInt8 = 0x3
        static let settings: UInt8 = 0x4
        static let pushPromise: UInt8 = 0x5
        static let ping: UInt8 = 0x6
        static let goAway: UInt8 = 0x7
        static let windowUpdate: UInt8 = 0x8
        static let continuation: UInt8 = 0x9
    }

    enum Flag {
        static let endStream: UInt8 = 0x1
        static let ack: UInt8 = 0x1
        static let endHeaders: UInt8 = 0x4
        static let padded: UInt8 = 0x8
        static let priority: UInt8 = 0x20
    }

    enum Setting {
        static let enablePush: UInt16 = 0x2
        static let initialWindowSize: UInt16 = 0x4
    }

    /// Rafu's stream window (`SETTINGS_INITIAL_WINDOW_SIZE`).
    static let streamWindow: UInt32 = 1 << 20
    /// The connection window after Rafu's first WINDOW_UPDATE. Two responses
    /// of at most 1 MiB each fit, so Rafu never sends another update.
    static let connectionWindow: UInt32 = 4 << 20
    static let defaultWindow: UInt32 = 65_535

    enum Failure: Error, Equatable {
        /// A frame or a field that breaks the protocol.
        case protocolError
        /// A frame above 16,384 bytes.
        case frameTooLarge
        /// RST_STREAM for the open stream.
        case reset
        case goAway
        /// `:status` other than 200, or a content type that is not gRPC.
        case httpStatus
        /// The header block did not decode.
        case headerBlock
        /// More than 1 MiB of DATA, or of header blocks.
        case tooLarge
        /// The stream ended with no `grpc-status`.
        case missingStatus
        /// The DATA is not exactly one uncompressed gRPC message.
        case grpcFraming
    }

    struct Frame: Equatable {
        var type: UInt8
        var flags: UInt8
        var streamID: UInt32
        var payload: [UInt8]

        func encoded() -> [UInt8] {
            var bytes: [UInt8] = []
            bytes.reserveCapacity(headerLength + payload.count)
            let length = UInt32(payload.count)
            bytes.append(UInt8(truncatingIfNeeded: length >> 16))
            bytes.append(UInt8(truncatingIfNeeded: length >> 8))
            bytes.append(UInt8(truncatingIfNeeded: length))
            bytes.append(type)
            bytes.append(flags)
            appendUInt32(streamID & 0x7FFF_FFFF, to: &bytes)
            bytes.append(contentsOf: payload)
            return bytes
        }
    }

    /// The first frame of `buffer` and its size, or `nil` when it is not
    /// complete yet.
    static func parseFrame(_ buffer: ArraySlice<UInt8>) throws(Failure) -> (Frame, Int)? {
        guard buffer.count >= headerLength else { return nil }
        let start = buffer.startIndex
        let length =
            Int(buffer[start]) << 16 | Int(buffer[start + 1]) << 8 | Int(buffer[start + 2])
        guard length <= maximumFrameSize else { throw .frameTooLarge }
        guard buffer.count >= headerLength + length else { return nil }
        let streamID = readUInt32(buffer, at: start + 5) & 0x7FFF_FFFF
        let payload = Array(buffer[(start + headerLength)..<(start + headerLength + length)])
        let frame = Frame(
            type: buffer[start + 3], flags: buffer[start + 4], streamID: streamID, payload: payload)
        return (frame, headerLength + length)
    }

    /// The content of a DATA or HEADERS frame without its padding and
    /// priority fields.
    static func content(of frame: Frame) throws(Failure) -> ArraySlice<UInt8> {
        var payload = frame.payload[...]
        var padding = 0
        if frame.flags & Flag.padded != 0 {
            guard let first = payload.first else { throw .protocolError }
            padding = Int(first)
            payload = payload.dropFirst()
        }
        if frame.type == FrameType.headers, frame.flags & Flag.priority != 0 {
            guard payload.count >= 5 else { throw .protocolError }
            payload = payload.dropFirst(5)
        }
        guard padding <= payload.count else { throw .protocolError }
        return payload.dropLast(padding)
    }

    static func settingsFrame(_ values: [(UInt16, UInt32)]) -> Frame {
        var payload: [UInt8] = []
        for (identifier, value) in values {
            payload.append(UInt8(identifier >> 8))
            payload.append(UInt8(identifier & 0xFF))
            appendUInt32(value, to: &payload)
        }
        return Frame(type: FrameType.settings, flags: 0, streamID: 0, payload: payload)
    }

    static func windowUpdateFrame(streamID: UInt32, increment: UInt32) -> Frame {
        var payload: [UInt8] = []
        appendUInt32(increment & 0x7FFF_FFFF, to: &payload)
        return Frame(type: FrameType.windowUpdate, flags: 0, streamID: streamID, payload: payload)
    }

    /// The gRPC length prefix: one byte "not compressed", four bytes length.
    static func grpcMessage(_ body: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = [0]
        appendUInt32(UInt32(body.count), to: &bytes)
        bytes.append(contentsOf: body)
        return bytes
    }

    /// Exactly one uncompressed gRPC message.
    static func grpcPayload(_ data: [UInt8]) throws(Failure) -> ArraySlice<UInt8> {
        guard data.count >= 5, data[0] == 0 else { throw .grpcFraming }
        let length = Int(readUInt32(data[...], at: 1))
        guard length == data.count - 5 else { throw .grpcFraming }
        return data[5...]
    }

    static func appendUInt32(_ value: UInt32, to bytes: inout [UInt8]) {
        bytes.append(UInt8(truncatingIfNeeded: value >> 24))
        bytes.append(UInt8(truncatingIfNeeded: value >> 16))
        bytes.append(UInt8(truncatingIfNeeded: value >> 8))
        bytes.append(UInt8(truncatingIfNeeded: value))
    }

    static func readUInt32(_ bytes: ArraySlice<UInt8>, at index: Int) -> UInt32 {
        UInt32(bytes[index]) << 24 | UInt32(bytes[index + 1]) << 16
            | UInt32(bytes[index + 2]) << 8 | UInt32(bytes[index + 3])
    }
}

/// The result of one unary call.
nonisolated struct GrokGRPCResponse: Equatable {
    /// The `grpc-status` value.
    var status: Int
    /// The DATA of the stream, with its gRPC prefix.
    var data: [UInt8]
}

/// One client connection: the HPACK context, the receive buffer and the
/// state of the one open stream. It answers SETTINGS and PING, accepts
/// WINDOW_UPDATE and PRIORITY, joins CONTINUATION frames, and fails on
/// RST_STREAM, GOAWAY, PUSH_PROMISE, a frame above 16,384 bytes, or a
/// `:status` other than 200.
nonisolated struct GrokHTTP2Exchange {
    typealias Failure = GrokHTTP2.Failure
    typealias FrameType = GrokHTTP2.FrameType
    typealias Flag = GrokHTTP2.Flag

    static let maximumData = 1 << 20
    static let maximumHeaderBlock = 65_536

    private var decoder = GrokHPACK.Decoder()
    private var buffer: [UInt8] = []
    /// The open stream, 0 when none.
    private var stream: UInt32 = 0
    /// A header block waiting for CONTINUATION, and whether its HEADERS
    /// frame ended the stream.
    private var pendingBlock: [UInt8]?
    private var pendingEndsStream = false
    private var sawResponseHeaders = false
    private var grpcStatus: Int?
    private var data: [UInt8] = []

    /// The connection preface, Rafu's SETTINGS (no push, 1 MiB stream
    /// window) and the connection WINDOW_UPDATE.
    static func connectionStart() -> [UInt8] {
        GrokHTTP2.preface
            + GrokHTTP2.settingsFrame([
                (GrokHTTP2.Setting.enablePush, 0),
                (GrokHTTP2.Setting.initialWindowSize, GrokHTTP2.streamWindow),
            ]).encoded()
            + GrokHTTP2.windowUpdateFrame(
                streamID: 0, increment: GrokHTTP2.connectionWindow - GrokHTTP2.defaultWindow
            ).encoded()
    }

    /// HEADERS and one DATA frame with END_STREAM for one unary call. The
    /// previous stream must be complete.
    mutating func request(streamID: UInt32, path: String, message: [UInt8]) -> [UInt8] {
        stream = streamID
        pendingBlock = nil
        pendingEndsStream = false
        sawResponseHeaders = false
        grpcStatus = nil
        data = []
        let block = GrokHPACK.encode([
            .init(":method", "POST"), .init(":scheme", "http"), .init(":path", path),
            .init(":authority", "localhost"), .init("content-type", "application/grpc"),
            .init("te", "trailers"),
        ])
        let body = GrokHTTP2.grpcMessage(message)
        return GrokHTTP2.Frame(
            type: FrameType.headers, flags: Flag.endHeaders, streamID: streamID, payload: block
        ).encoded()
            + GrokHTTP2.Frame(
                type: FrameType.data, flags: Flag.endStream, streamID: streamID, payload: body
            ).encoded()
    }

    /// Takes received bytes. Returns the frames to send back (SETTINGS ACK,
    /// PING ACK) and the response once the stream ended.
    mutating func receive(_ bytes: some Collection<UInt8>) throws(Failure) -> (
        reply: [UInt8], response: GrokGRPCResponse?
    ) {
        buffer.append(contentsOf: bytes)
        var reply: [UInt8] = []
        var consumed = 0
        defer { buffer.removeFirst(consumed) }
        while let parsed = try GrokHTTP2.parseFrame(buffer[consumed...]) {
            consumed += parsed.1
            if let response = try handle(parsed.0, reply: &reply) {
                return (reply, response)
            }
        }
        return (reply, nil)
    }

    private mutating func handle(_ frame: GrokHTTP2.Frame, reply: inout [UInt8]) throws(Failure)
        -> GrokGRPCResponse?
    {
        // Section 6.10: nothing may come between HEADERS and its
        // CONTINUATION frames.
        if pendingBlock != nil {
            guard frame.type == FrameType.continuation, frame.streamID == stream else {
                throw .protocolError
            }
        }
        switch frame.type {
        case FrameType.settings:
            guard frame.streamID == 0, frame.payload.count % 6 == 0 else { throw .protocolError }
            if frame.flags & Flag.ack == 0 {
                reply += GrokHTTP2.Frame(
                    type: FrameType.settings, flags: Flag.ack, streamID: 0, payload: []
                ).encoded()
            }
            return nil
        case FrameType.ping:
            guard frame.streamID == 0, frame.payload.count == 8 else { throw .protocolError }
            if frame.flags & Flag.ack == 0 {
                reply += GrokHTTP2.Frame(
                    type: FrameType.ping, flags: Flag.ack, streamID: 0, payload: frame.payload
                ).encoded()
            }
            return nil
        case FrameType.windowUpdate:
            guard frame.payload.count == 4 else { throw .protocolError }
            return nil
        case FrameType.priority:
            return nil
        case FrameType.goAway:
            throw .goAway
        case FrameType.pushPromise:
            throw .protocolError
        case FrameType.resetStream:
            // A late reset of a finished stream does not matter.
            guard frame.streamID == stream, stream != 0 else { return nil }
            throw .reset
        case FrameType.headers:
            guard frame.streamID == stream, stream != 0 else { throw .protocolError }
            let content = try GrokHTTP2.content(of: frame)
            guard content.count <= Self.maximumHeaderBlock else { throw .tooLarge }
            pendingEndsStream = frame.flags & Flag.endStream != 0
            if frame.flags & Flag.endHeaders != 0 {
                return try finishHeaderBlock(content)
            }
            pendingBlock = Array(content)
            return nil
        case FrameType.continuation:
            guard var block = pendingBlock, frame.streamID == stream else {
                throw .protocolError
            }
            block += frame.payload
            guard block.count <= Self.maximumHeaderBlock else { throw .tooLarge }
            guard frame.flags & Flag.endHeaders != 0 else {
                pendingBlock = block
                return nil
            }
            pendingBlock = nil
            return try finishHeaderBlock(block[...])
        case FrameType.data:
            guard frame.streamID == stream, stream != 0, sawResponseHeaders else {
                throw .protocolError
            }
            let content = try GrokHTTP2.content(of: frame)
            guard data.count + content.count <= Self.maximumData else { throw .tooLarge }
            data += content
            // gRPC ends a stream with trailers, never with DATA.
            guard frame.flags & Flag.endStream == 0 else { throw .missingStatus }
            return nil
        default:
            // Section 5.5: ignore unknown frame types.
            return nil
        }
    }

    private mutating func finishHeaderBlock(_ block: ArraySlice<UInt8>) throws(Failure)
        -> GrokGRPCResponse?
    {
        let headers: [GrokHPACK.Header]
        do {
            headers = try decoder.decode(block)
        } catch {
            throw .headerBlock
        }
        if !sawResponseHeaders {
            sawResponseHeaders = true
            guard headers.first(where: { $0.name == ":status" })?.value == "200",
                headers.first(where: { $0.name == "content-type" })?.value
                    .hasPrefix("application/grpc") == true
            else { throw .httpStatus }
        }
        if let value = headers.first(where: { $0.name == "grpc-status" })?.value {
            guard let status = Int(value), (0...99).contains(status) else {
                throw .protocolError
            }
            grpcStatus = status
        }
        guard pendingEndsStream else { return nil }
        guard let grpcStatus else { throw .missingStatus }
        stream = 0
        return GrokGRPCResponse(status: grpcStatus, data: data)
    }
}
