import Darwin
import Foundation
import Synchronization

@testable import RafuCore

/// A stand-in for one `grok` daemon: an HTTP/2 gRPC server on an owner-only
/// Unix socket in a short temporary home
/// (`<home>/.grok/agent-host/daemon-<pid>.sock`), built from the client's own
/// codecs. It answers `ListSessions` and `SendAction` from a script, refuses
/// a `ListSessions` with no scope with gRPC status 3 (as `grok` 2.0.21
/// does), and records each requested path. Never a real daemon socket.
final class FakeGrokDaemon: Sendable {
    enum Reply: Sendable {
        case rows([GrokDaemonSessionRow])
        case sent(turnID: String, deliveredAs: UInt64)
        /// A trailers-only response with this `grpc-status`.
        case status(Int)
        case reset
        case goAway
        /// Read the request, answer nothing.
        case silence
    }

    struct Script: Sendable {
        var lookup: Reply
        var send: Reply
    }

    static let processID: Int32 = 4242

    let home: String
    let socketPath: String
    private let listener: Int32
    private let state: Mutex<State>

    private struct State {
        var script: Script
        var paths: [String] = []
        var stopped = false
        var finished = false
    }

    init(script: Script, socketMode: mode_t = 0o600, folderMode: mode_t = 0o700) throws {
        var template = Array("/tmp/rgd.XXXXXX".utf8CString)
        guard let made = template.withUnsafeMutableBufferPointer({ mkdtemp($0.baseAddress) }) else {
            throw POSIXError(.EIO)
        }
        home = String(cString: made)
        let folder = home + "/.grok/agent-host"
        guard mkdir(home + "/.grok", 0o700) == 0, mkdir(folder, 0o700) == 0,
            chmod(folder, folderMode) == 0
        else { throw POSIXError(.EIO) }
        socketPath = GrokDaemonSchema.socketPath(home: home, processID: Self.processID)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = try LauncherSocketAddress.make(path: socketPath)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard descriptor >= 0, bound == 0, chmod(socketPath, socketMode) == 0,
            listen(descriptor, 4) == 0, fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0
        else {
            close(descriptor)
            throw POSIXError(.EIO)
        }
        listener = descriptor
        state = Mutex(State(script: script))
        Thread.detachNewThread { [self] in serve() }
    }

    /// Every `:path` the clients asked for, in order.
    var paths: [String] { state.withLock { $0.paths } }

    /// Whether only the two permitted methods were asked for.
    var askedOnlyPermittedMethods: Bool {
        let permitted = Set(GrokDaemonSchema.Method.allCases.map(\.path))
        return paths.allSatisfy(permitted.contains)
    }

    func stop() {
        state.withLock { $0.stopped = true }
        while !state.withLock({ $0.finished }) { usleep(5_000) }
        close(listener)
        unlink(socketPath)
        rmdir(home + "/.grok/agent-host")
        rmdir(home + "/.grok")
        rmdir(home)
    }

    // MARK: Server

    private var isStopped: Bool { state.withLock { $0.stopped } }

    private func serve() {
        defer { state.withLock { $0.finished = true } }
        while !isStopped {
            var entry = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&entry, 1, 20) > 0 else { continue }
            let connection = accept(listener, nil, nil)
            guard connection >= 0 else { continue }
            // `setsockopt` fails (EINVAL) on an accepted socket whose client
            // already closed (the cancelled-client test). A write to it
            // without SO_NOSIGPIPE would raise SIGPIPE and end the test
            // process, so such a connection is closed unread.
            var noSignal: Int32 = 1
            if setsockopt(
                connection, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size)
            )
                == 0
            {
                handle(connection)
            }
            close(connection)
        }
    }

    private func handle(_ connection: Int32) {
        var buffer: [UInt8] = []
        var decoder = GrokHPACK.Decoder()
        var streamPaths: [UInt32: String] = [:]
        var streamData: [UInt32: [UInt8]] = [:]
        var sawPreface = false
        send(connection, GrokHTTP2.settingsFrame([]).encoded())
        while !isStopped {
            var entry = pollfd(fd: connection, events: Int16(POLLIN), revents: 0)
            guard poll(&entry, 1, 20) > 0 else { continue }
            var chunk = [UInt8](repeating: 0, count: 16_384)
            let count = chunk.withUnsafeMutableBytes {
                recv(connection, $0.baseAddress, $0.count, 0)
            }
            guard count > 0 else { return }
            buffer += chunk[0..<count]
            if !sawPreface {
                guard buffer.count >= GrokHTTP2.preface.count else { continue }
                guard Array(buffer.prefix(GrokHTTP2.preface.count)) == GrokHTTP2.preface else {
                    return
                }
                buffer.removeFirst(GrokHTTP2.preface.count)
                sawPreface = true
            }
            while let parsed = try? GrokHTTP2.parseFrame(buffer[...]) {
                let frame = parsed.0
                buffer.removeFirst(parsed.1)
                switch frame.type {
                case GrokHTTP2.FrameType.settings where frame.flags & GrokHTTP2.Flag.ack == 0:
                    send(
                        connection,
                        GrokHTTP2.Frame(
                            type: GrokHTTP2.FrameType.settings, flags: GrokHTTP2.Flag.ack,
                            streamID: 0, payload: []
                        ).encoded())
                case GrokHTTP2.FrameType.headers:
                    guard let content = try? GrokHTTP2.content(of: frame),
                        let headers = try? decoder.decode(content),
                        let path = headers.first(where: { $0.name == ":path" })?.value
                    else { return }
                    state.withLock { $0.paths.append(path) }
                    streamPaths[frame.streamID] = path
                case GrokHTTP2.FrameType.data:
                    streamData[frame.streamID, default: []] += frame.payload
                    guard frame.flags & GrokHTTP2.Flag.endStream != 0,
                        let path = streamPaths[frame.streamID]
                    else { continue }
                    let body = (try? GrokHTTP2.grpcPayload(streamData[frame.streamID] ?? []))
                    guard
                        respond(
                            connection, stream: frame.streamID, path: path,
                            body: body.map(Array.init) ?? [])
                    else { return }
                default:
                    continue
                }
            }
        }
    }

    /// `false` closes the connection.
    private func respond(_ connection: Int32, stream: UInt32, path: String, body: [UInt8]) -> Bool {
        let script = state.withLock { $0.script }
        let reply: Reply
        switch path {
        case GrokDaemonSchema.Method.listSessions.path:
            let fields = (try? GrokProtobuf.fields(body[...])) ?? []
            let scoped = fields.contains { $0.number == 8 || $0.number == 4 }
            reply = scoped ? script.lookup : .status(3)
        case GrokDaemonSchema.Method.sendAction.path:
            reply = script.send
        default:
            reply = .status(12)
        }
        switch reply {
        case .rows(let rows):
            var writer = GrokProtobuf.Writer()
            for row in rows { writer.field(1, bytes: Self.encode(row)) }
            answer(connection, stream: stream, message: writer.bytes)
        case .sent(let turnID, let deliveredAs):
            var writer = GrokProtobuf.Writer()
            writer.field(1, string: turnID)
            writer.field(2, varint: deliveredAs)
            answer(connection, stream: stream, message: writer.bytes)
        case .status(let status):
            send(
                connection,
                headersFrame(
                    stream: stream,
                    [
                        (":status", "200"), ("content-type", "application/grpc"),
                        ("grpc-status", String(status)),
                    ], endStream: true))
        case .reset:
            send(
                connection,
                GrokHTTP2.Frame(
                    type: GrokHTTP2.FrameType.resetStream, flags: 0, streamID: stream,
                    payload: [0, 0, 0, 2]
                ).encoded())
        case .goAway:
            send(
                connection,
                GrokHTTP2.Frame(
                    type: GrokHTTP2.FrameType.goAway, flags: 0, streamID: 0,
                    payload: [0, 0, 0, 0, 0, 0, 0, 2]
                ).encoded())
            return false
        case .silence:
            break
        }
        return true
    }

    private func answer(_ connection: Int32, stream: UInt32, message: [UInt8]) {
        send(
            connection,
            headersFrame(
                stream: stream, [(":status", "200"), ("content-type", "application/grpc")],
                endStream: false)
                + GrokHTTP2.Frame(
                    type: GrokHTTP2.FrameType.data, flags: 0, streamID: stream,
                    payload: GrokHTTP2.grpcMessage(message)
                ).encoded()
                + headersFrame(
                    stream: stream, [("grpc-status", "0"), ("grpc-message", "")],
                    endStream: true))
    }

    /// Literal fields with incremental indexing and Huffman strings, the
    /// way Node's HTTP/2 server writes them.
    private func headersFrame(stream: UInt32, _ headers: [(String, String)], endStream: Bool)
        -> [UInt8]
    {
        var block: [UInt8] = []
        for (name, value) in headers {
            block.append(0x40)
            for text in [name, value] {
                let coded = GrokHPACK.Huffman.encode(Array(text.utf8))
                GrokHPACK.appendInteger(coded.count, prefixBits: 7, flags: 0x80, to: &block)
                block += coded
            }
        }
        let flags = GrokHTTP2.Flag.endHeaders | (endStream ? GrokHTTP2.Flag.endStream : 0)
        return GrokHTTP2.Frame(
            type: GrokHTTP2.FrameType.headers, flags: flags, streamID: stream, payload: block
        ).encoded()
    }

    /// A session row with fields Rafu must skip (a title and a workspace).
    static func encode(_ row: GrokDaemonSessionRow) -> [UInt8] {
        var writer = GrokProtobuf.Writer()
        writer.field(1, string: row.id)
        writer.field(2, varint: row.status)
        if row.lastEventID > 0 { writer.field(3, varint: row.lastEventID) }
        writer.field(6, string: "a title Rafu never reads")
        var workspace = GrokProtobuf.Writer()
        workspace.field(1, string: "/a/folder")
        writer.field(13, bytes: workspace.bytes)
        if row.hasRunningTurn { writer.field(11, string: "turn-running") }
        for index in 0..<row.queuedTurns { writer.field(12, string: "turn-\(index)") }
        writer.field(1002, varint: 7)
        return writer.bytes
    }

    private func send(_ connection: Int32, _ bytes: [UInt8]) {
        var offset = 0
        while offset < bytes.count {
            let count = bytes.withUnsafeBytes {
                Darwin.send(connection, $0.baseAddress! + offset, $0.count - offset, 0)
            }
            guard count > 0 else { return }
            offset += count
        }
    }
}
