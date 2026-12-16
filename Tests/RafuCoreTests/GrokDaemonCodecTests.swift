import Foundation
import Testing

@testable import RafuCore

private func hex(_ text: String) -> [UInt8] {
    let digits = Array(text.filter { !$0.isWhitespace })
    return stride(from: 0, to: digits.count, by: 2).map {
        UInt8(String(digits[$0..<($0 + 2)]), radix: 16)!
    }
}

private func headers(_ pairs: [(String, String)]) -> [GrokHPACK.Header] {
    pairs.map { GrokHPACK.Header($0.0, $0.1) }
}

@Suite("Grok daemon HPACK")
struct GrokDaemonHPACKTests {
    @Test("RFC 7541 C.4: requests with Huffman coding share one dynamic table")
    func requestsWithHuffman() throws {
        var decoder = GrokHPACK.Decoder()
        #expect(
            try decoder.decode(hex("8286 8441 8cf1 e3c2 e5f2 3a6b a0ab 90f4 ff")[...])
                == headers([
                    (":method", "GET"), (":scheme", "http"), (":path", "/"),
                    (":authority", "www.example.com"),
                ]))
        #expect(
            try decoder.decode(hex("8286 84be 5886 a8eb 1064 9cbf")[...])
                == headers([
                    (":method", "GET"), (":scheme", "http"), (":path", "/"),
                    (":authority", "www.example.com"), ("cache-control", "no-cache"),
                ]))
        #expect(
            try decoder.decode(
                hex("8287 85bf 4088 25a8 49e9 5ba9 7d7f 8925 a849 e95b b8e8 b4bf")[...])
                == headers([
                    (":method", "GET"), (":scheme", "https"), (":path", "/index.html"),
                    (":authority", "www.example.com"), ("custom-key", "custom-value"),
                ]))
        #expect(decoder.dynamicEntryCount == 3)
    }

    @Test("RFC 7541 C.6: responses with Huffman coding and evictions at 256 bytes")
    func responsesWithEviction() throws {
        var decoder = GrokHPACK.Decoder(maximumTableSize: 256)
        let first = try decoder.decode(
            hex(
                """
                4882 6402 5885 aec3 771a 4b61 96d0 7abe 9410 54d4 44a8 2005 9504 0b81 66e0 82a6
                2d1b ff6e 919d 29ad 1718 63c7 8f0b 97c8 e9ae 82ae 43d3
                """)[...])
        #expect(
            first
                == headers([
                    (":status", "302"), ("cache-control", "private"),
                    ("date", "Mon, 21 Oct 2013 20:13:21 GMT"),
                    ("location", "https://www.example.com"),
                ]))
        let second = try decoder.decode(hex("4883 640e ff c1 c0 bf")[...])
        #expect(second.first == GrokHPACK.Header(":status", "307"))
        #expect(second.count == 4)
        let third = try decoder.decode(
            hex(
                """
                88c1 6196 d07a be94 1054 d444 a820 0595 040b 8166 e084 a62d 1bff c05a 839b d9ab
                77ad 94e7 821d d7f2 e6c7 b335 dfdf cd5b 3960 d5af 2708 7f36 72c1 ab27 0fb5 291f
                9587 3160 65c0 03ed 4ee5 b106 3d50 07
                """)[...])
        #expect(
            third
                == headers([
                    (":status", "200"), ("cache-control", "private"),
                    ("date", "Mon, 21 Oct 2013 20:13:22 GMT"),
                    ("location", "https://www.example.com"), ("content-encoding", "gzip"),
                    ("set-cookie", "foo=ASDJKHQKBZXOQWEOPIUAXQWEOIU; max-age=3600; version=1"),
                ]))
        #expect(decoder.dynamicEntryCount == 3)
    }

    /// Node 26's HTTP/2 server (the nghttp2 stack that `grok`'s daemon runs
    /// on), two unary gRPC responses on one connection, recorded as bytes on
    /// 2026-12-16. The second response refers to the first one's dynamic
    /// table entries (`88c1c0`, `bfbe`). No message text.
    @Test("A recorded Node response and trailer block, twice on one connection")
    func recordedNodeBlocks() throws {
        var decoder = GrokHPACK.Decoder()
        let response = headers([
            (":status", "200"), ("content-type", "application/grpc"),
            ("date", "Wed, 16 Dec 2026 12:35:30 GMT"),
        ])
        let trailers = headers([("grpc-status", "0"), ("grpc-message", "")])
        #expect(
            try decoder.decode(
                hex(
                    "885f8b1d75d0620d263d4c4d65646196e4593e940b8a5f29141004e28115c65bb8c814c5a37f"
                )[...]) == response)
        #expect(
            try decoder.decode(hex("40889acac8b21234da8f013040899acac8b5254207317f00")[...])
                == trailers)
        #expect(try decoder.decode(hex("88c1c0")[...]) == response)
        #expect(try decoder.decode(hex("bfbe")[...]) == trailers)
    }

    @Test("The Huffman table: 257 codes, prefix-free, Kraft sum 1, the appendix values")
    func huffmanTable() {
        let lengths = GrokHPACK.Huffman.codeLengths.map(Int.init)
        let codes = GrokHPACK.Huffman.codes
        #expect(lengths.count == 257)
        #expect(lengths.allSatisfy { (5...30).contains($0) })
        // Kraft sum of a complete prefix code: sum of 2^(30 - length) == 2^30.
        #expect(lengths.reduce(0) { $0 + (1 << (30 - $1)) } == 1 << 30)
        // Prefix-free: no code is the start of another.
        let padded = zip(codes, lengths).map { (UInt64($0) << UInt64(30 - $1), $1) }
        let sorted = padded.sorted { $0.0 < $1.0 }
        for (left, right) in zip(sorted, sorted.dropFirst()) {
            #expect(left.0 + (1 << UInt64(30 - left.1)) <= right.0)
        }
        // Spot values from RFC 7541 Appendix B.
        #expect(codes[0] == 0x1FF8 && lengths[0] == 13)
        #expect(codes[Int(UInt8(ascii: " "))] == 0x14 && lengths[32] == 6)
        #expect(codes[Int(UInt8(ascii: "a"))] == 0x3 && lengths[97] == 5)
        #expect(codes[Int(UInt8(ascii: "~"))] == 0x1FFD && lengths[126] == 13)
        #expect(codes[255] == 0x3FF_FFEE && lengths[255] == 26)
        #expect(codes[256] == 0x3FFF_FFFF && lengths[256] == 30)
    }

    @Test("Huffman round trip of all 256 octets")
    func huffmanRoundTrip() throws {
        let all = (0...255).map(UInt8.init)
        #expect(try GrokHPACK.Huffman.decode(GrokHPACK.Huffman.encode(all)[...]) == all)
        #expect(
            GrokHPACK.Huffman.encode(Array("www.example.com".utf8))
                == hex("f1e3c2e5f23a6ba0ab90f4ff"))
    }

    @Test("Bad Huffman input: long padding, padding with a zero, EOS in the string")
    func badHuffman() {
        // "a" (00011) and 11 bits of ones: padding of 8 bits or more.
        #expect(throws: GrokHPACK.DecodeError.badHuffman) {
            try GrokHPACK.Huffman.decode([0x1F, 0xFF][...])
        }
        // "a" and padding 110.
        #expect(throws: GrokHPACK.DecodeError.badHuffman) {
            try GrokHPACK.Huffman.decode([0x1E][...])
        }
        // EOS (30 ones) inside the string.
        #expect(throws: GrokHPACK.DecodeError.badHuffman) {
            try GrokHPACK.Huffman.decode([0xFF, 0xFF, 0xFF, 0xFF][...])
        }
    }

    @Test("Refused blocks: index 0, an index past the table, a late size update, a cut string")
    func refusedBlocks() {
        var decoder = GrokHPACK.Decoder()
        #expect(throws: GrokHPACK.DecodeError.badIndex) { try decoder.decode([0x80][...]) }
        #expect(throws: GrokHPACK.DecodeError.badIndex) { try decoder.decode([0xBE][...]) }
        #expect(throws: GrokHPACK.DecodeError.tableSizeUpdate) {
            try decoder.decode([0x88, 0x20][...])
        }
        #expect(throws: GrokHPACK.DecodeError.tableSizeUpdate) {
            // 4,097 is above the SETTINGS value.
            try decoder.decode([0x3F, 0xE2, 0x1F][...])
        }
        #expect(throws: GrokHPACK.DecodeError.truncated) {
            try decoder.decode([0x00, 0x05, 0x61][...])
        }
        #expect(throws: GrokHPACK.DecodeError.integerOverflow) {
            try decoder.decode([0x00, 0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0x01][...])
        }
    }

    @Test("The request encoder: literals without indexing, raw strings, decodable")
    func requestEncoder() throws {
        let list = headers([(":path", "/agent.v1.AgentHostService/SendAction"), ("te", "trailers")])
        let block = GrokHPACK.encode(list)
        #expect(block.first == 0x00)
        var decoder = GrokHPACK.Decoder()
        #expect(try decoder.decode(block[...]) == list)
        #expect(decoder.dynamicEntryCount == 0)
        var long: [UInt8] = []
        GrokHPACK.appendInteger(1337, prefixBits: 5, flags: 0, to: &long)
        #expect(long == [0x1F, 0x9A, 0x0A])
    }
}

@Suite("Grok daemon HTTP/2 framing")
struct GrokDaemonHTTP2Tests {
    typealias Frame = GrokHTTP2.Frame
    typealias FrameType = GrokHTTP2.FrameType
    typealias Flag = GrokHTTP2.Flag

    @Test("Frame round trip and a cut frame")
    func roundTrip() throws {
        let frame = Frame(
            type: FrameType.data, flags: Flag.endStream, streamID: 3, payload: [1, 2, 3])
        let bytes = frame.encoded()
        #expect(bytes == [0, 0, 3, 0, 1, 0, 0, 0, 3, 1, 2, 3])
        let parsed = try #require(try GrokHTTP2.parseFrame(bytes[...]))
        #expect(parsed.0 == frame && parsed.1 == 12)
        #expect(try GrokHTTP2.parseFrame(bytes.dropLast()[...]) == nil)
        #expect(try GrokHTTP2.parseFrame(bytes.prefix(5)[...]) == nil)
    }

    @Test("A frame above 16,384 bytes is refused")
    func oversize() {
        #expect(throws: GrokHTTP2.Failure.frameTooLarge) {
            try GrokHTTP2.parseFrame([0x00, 0x40, 0x01, 0, 0, 0, 0, 0, 1][...])
        }
    }

    @Test("Padding and priority fields are removed")
    func padding() throws {
        let frame = Frame(
            type: FrameType.headers, flags: Flag.padded | Flag.priority | Flag.endHeaders,
            streamID: 1, payload: [2, 0, 0, 0, 0, 16, 0x88, 0, 0])
        #expect(Array(try GrokHTTP2.content(of: frame)) == [0x88])
        let bad = Frame(type: FrameType.data, flags: Flag.padded, streamID: 1, payload: [9, 1])
        #expect(throws: GrokHTTP2.Failure.protocolError) { try GrokHTTP2.content(of: bad) }
    }

    @Test("The gRPC prefix: one uncompressed message")
    func grpcPrefix() throws {
        let message = GrokHTTP2.grpcMessage([7, 8])
        #expect(message == [0, 0, 0, 0, 2, 7, 8])
        #expect(Array(try GrokHTTP2.grpcPayload(message)) == [7, 8])
        #expect(throws: GrokHTTP2.Failure.grpcFraming) {
            try GrokHTTP2.grpcPayload([1, 0, 0, 0, 0])
        }
        #expect(throws: GrokHTTP2.Failure.grpcFraming) {
            try GrokHTTP2.grpcPayload([0, 0, 0, 0, 3, 1])
        }
    }

    private func responseFrames(stream: UInt32, split: Bool) -> [UInt8] {
        // The recorded Node blocks.
        let head = hex(
            "885f8b1d75d0620d263d4c4d65646196e4593e940b8a5f29141004e28115c65bb8c814c5a37f")
        let tail = hex("40889acac8b21234da8f013040899acac8b5254207317f00")
        var bytes: [UInt8] = []
        if split {
            bytes += Frame(
                type: FrameType.headers, flags: 0, streamID: stream, payload: Array(head.prefix(10))
            )
            .encoded()
            bytes += Frame(
                type: FrameType.continuation, flags: Flag.endHeaders, streamID: stream,
                payload: Array(head.dropFirst(10))
            ).encoded()
        } else {
            bytes += Frame(
                type: FrameType.headers, flags: Flag.endHeaders, streamID: stream, payload: head
            )
            .encoded()
        }
        bytes += Frame(
            type: FrameType.data, flags: 0, streamID: stream,
            payload: GrokHTTP2.grpcMessage([8, 1])
        )
        .encoded()
        bytes += Frame(
            type: FrameType.headers, flags: Flag.endHeaders | Flag.endStream, streamID: stream,
            payload: tail
        ).encoded()
        return bytes
    }

    @Test("One exchange: SETTINGS and PING answered, CONTINUATION joined, byte by byte")
    func exchange() throws {
        var exchange = GrokHTTP2Exchange()
        let request = exchange.request(
            streamID: 1, path: "/agent.v1.AgentHostService/ListSessions", message: [1])
        let (headersFrame, headersSize) = try #require(try GrokHTTP2.parseFrame(request[...]))
        #expect(headersFrame.type == FrameType.headers && headersFrame.flags == Flag.endHeaders)
        let (dataFrame, _) = try #require(try GrokHTTP2.parseFrame(request[headersSize...]))
        #expect(dataFrame.flags == Flag.endStream && dataFrame.payload == [0, 0, 0, 0, 1, 1])

        var incoming = Frame(
            type: FrameType.settings, flags: 0, streamID: 0, payload: [0, 4, 0, 1, 0, 0]
        )
        .encoded()
        incoming += Frame(type: FrameType.ping, flags: 0, streamID: 0, payload: Array(1...8))
            .encoded()
        incoming += GrokHTTP2.windowUpdateFrame(streamID: 0, increment: 10).encoded()
        incoming += responseFrames(stream: 1, split: true)
        var reply: [UInt8] = []
        var response: GrokGRPCResponse?
        for byte in incoming {
            let result = try exchange.receive([byte])
            reply += result.reply
            if let done = result.response { response = done }
        }
        #expect(response == GrokGRPCResponse(status: 0, data: GrokHTTP2.grpcMessage([8, 1])))
        let settingsAck = Frame(type: FrameType.settings, flags: Flag.ack, streamID: 0, payload: [])
            .encoded()
        let pingAck = Frame(
            type: FrameType.ping, flags: Flag.ack, streamID: 0, payload: Array(1...8)
        ).encoded()
        #expect(reply == settingsAck + pingAck)

        // The second call on the same connection reads the dynamic table.
        _ = exchange.request(
            streamID: 3, path: "/agent.v1.AgentHostService/SendAction", message: [])
        var second = Frame(
            type: FrameType.headers, flags: Flag.endHeaders, streamID: 3, payload: hex("88c1c0")
        )
        .encoded()
        second += Frame(
            type: FrameType.data, flags: 0, streamID: 3, payload: GrokHTTP2.grpcMessage([])
        ).encoded()
        second += Frame(
            type: FrameType.headers, flags: Flag.endHeaders | Flag.endStream, streamID: 3,
            payload: hex("bfbe")
        ).encoded()
        #expect(try exchange.receive(second).response?.status == 0)
    }

    @Test("Refusals: RST_STREAM, GOAWAY, a frame between HEADERS and CONTINUATION, status 404")
    func refusals() throws {
        func fresh() -> GrokHTTP2Exchange {
            var exchange = GrokHTTP2Exchange()
            _ = exchange.request(streamID: 1, path: "/x", message: [])
            return exchange
        }
        var reset = fresh()
        #expect(throws: GrokHTTP2.Failure.reset) {
            try reset.receive(
                Frame(type: FrameType.resetStream, flags: 0, streamID: 1, payload: [0, 0, 0, 2])
                    .encoded())
        }
        var away = fresh()
        #expect(throws: GrokHTTP2.Failure.goAway) {
            try away.receive(
                Frame(
                    type: FrameType.goAway, flags: 0, streamID: 0,
                    payload: Array(repeating: 0, count: 8)
                ).encoded())
        }
        var interleaved = fresh()
        #expect(throws: GrokHTTP2.Failure.protocolError) {
            try interleaved.receive(
                Frame(type: FrameType.headers, flags: 0, streamID: 1, payload: [0x88]).encoded()
                    + Frame(
                        type: FrameType.ping, flags: 0, streamID: 0,
                        payload: Array(repeating: 0, count: 8)
                    ).encoded())
        }
        var notFound = fresh()
        #expect(throws: GrokHTTP2.Failure.httpStatus) {
            // :status 404 (static index 13), then content-type.
            try notFound.receive(
                Frame(type: FrameType.headers, flags: Flag.endHeaders, streamID: 1, payload: [0x8D])
                    .encoded())
        }
        var noStatus = fresh()
        #expect(throws: GrokHTTP2.Failure.missingStatus) {
            try noStatus.receive(
                Frame(
                    type: FrameType.headers, flags: Flag.endHeaders, streamID: 1,
                    payload: hex("885f8b1d75d0620d263d4c4d6564")
                )
                .encoded()
                    + Frame(type: FrameType.data, flags: Flag.endStream, streamID: 1, payload: [])
                    .encoded())
        }
        var other = fresh()
        #expect(throws: GrokHTTP2.Failure.protocolError) {
            try other.receive(
                Frame(type: FrameType.data, flags: 0, streamID: 5, payload: []).encoded())
        }
    }
}

@Suite("Grok daemon protobuf")
struct GrokDaemonWireTests {
    static let session = "0f8fad5b-d9cb-469f-a165-70867728950e"

    @Test("The lookup request is byte for byte the live-checked one")
    func lookupGolden() {
        let bytes = GrokDaemonMessages.lookupRequest(sessionID: Self.session)
        #expect(bytes == hex("18 08 40 01 6A 00 C2 3E 24") + Array(Self.session.utf8))
    }

    @Test("The SendAction request: session, nested user message, QUEUE, client id")
    func sendActionGolden() {
        let message = "7c9e6679-7425-40de-944b-e07fc1f90ae7"
        let client = "a8098c1a-f86e-41d0-9d32-7f2dd4b8f0c1"
        let bytes = GrokDaemonMessages.sendActionRequest(
            sessionID: Self.session, text: "hi", messageID: message, clientInstanceID: client)
        let expected =
            [0x0A, 0x24] + Array(Self.session.utf8)
            + [0x12, 0x2E, 0x0A, 0x2C, 0x0A, 0x2A, 0x0A, 0x02, 0x68, 0x69, 0x12, 0x24]
            + Array(message.utf8) + [0x48, 0x01, 0x5A, 0x24] + Array(client.utf8)
        #expect(bytes == expected)
    }

    @Test("Rows: unknown fields of each wire type skipped, the five read fields kept")
    func rowsSkipUnknown() throws {
        var row = GrokProtobuf.Writer()
        row.field(1, string: Self.session)
        row.field(2, varint: 1)
        row.field(3, varint: 17)
        row.field(6, string: "title")
        row.field(11, string: "turn")
        row.field(12, string: "q1")
        row.field(12, string: "q2")
        var bytes = row.bytes
        bytes += [0x39] + Array(repeating: 0, count: 8)  // field 7, fixed64
        bytes += [0x45, 1, 2, 3, 4]  // field 8, fixed32
        var response = GrokProtobuf.Writer()
        response.field(1, bytes: bytes)
        response.field(9, varint: 300)
        let rows = try GrokDaemonMessages.sessionRows(response.bytes[...])
        #expect(
            rows == [
                GrokDaemonSessionRow(
                    id: Self.session, status: 1, lastEventID: 17, hasRunningTurn: true,
                    queuedTurns: 2)
            ])
        #expect(try GrokDaemonMessages.sessionRows([][...]).isEmpty)
    }

    @Test("Refused input: a cut varint, a cut field, an 11-byte varint, a group, a wrong wire type")
    func refusals() {
        #expect(throws: GrokProtobuf.DecodeError.truncated) {
            try GrokProtobuf.fields([0x08, 0x80][...])
        }
        #expect(throws: GrokProtobuf.DecodeError.truncated) {
            try GrokProtobuf.fields([0x0A, 0x05, 0x61][...])
        }
        #expect(throws: GrokProtobuf.DecodeError.malformed) {
            try GrokProtobuf.fields([0x08] + Array(repeating: 0xFF, count: 10) + [0x01][...])
        }
        #expect(throws: GrokProtobuf.DecodeError.malformed) { try GrokProtobuf.fields([0x0B][...]) }
        #expect(throws: GrokProtobuf.DecodeError.malformed) {
            try GrokProtobuf.fields([0x00, 0x01][...])
        }
        // A row whose id is a varint.
        #expect(throws: GrokProtobuf.DecodeError.malformed) {
            try GrokDaemonMessages.sessionRows([0x0A, 0x02, 0x08, 0x01][...])
        }
    }

    @Test("The send result")
    func sendResult() throws {
        var writer = GrokProtobuf.Writer()
        writer.field(1, string: "turn-1")
        writer.field(2, varint: 1)
        writer.field(3, varint: 0)
        #expect(
            try GrokDaemonMessages.sendResult(writer.bytes[...])
                == GrokDaemonSendResult(turnID: "turn-1", deliveredAs: 1))
    }

    @Test("The version comes from the executable name, and only 2.0.21 is verified")
    func version() {
        let path = "/Users/x/.grok/downloads/agent-host-2.0.21-macos-aarch64"
        #expect(GrokDaemonSchema.version(executablePath: path) == "2.0.21")
        #expect(
            GrokDaemonSchema.version(executablePath: "agent-host-2.1.0-macos-x86_64") == "2.1.0")
        for bad in [
            "/usr/bin/grok", "agent-host-2.0.21", "agent-host--macos-aarch64",
            "agent-host-2.0.x-macos-aarch64", "agent-host-2.0.21-macos-", "host-2.0.21-macos-arm",
            "agent-host-2..21-macos-aarch64",
        ] {
            #expect(GrokDaemonSchema.version(executablePath: bad) == nil, "\(bad)")
        }
        #expect(GrokDaemonSchema.verifiedVersions == ["2.0.21"])
        #expect(
            GrokDaemonSchema.Method.allCases.map(\.path) == [
                "/agent.v1.AgentHostService/ListSessions", "/agent.v1.AgentHostService/SendAction",
            ])
        #expect(
            GrokDaemonSchema.socketPath(home: "/Users/x/", processID: 12)
                == "/Users/x/.grok/agent-host/daemon-12.sock")
    }
}
