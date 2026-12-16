import Darwin
import Foundation

/// A blocking client for one `grok` daemon socket: one connection, one
/// stream at a time, two methods only (`GrokDaemonSchema.Method`). It sends
/// no credential and reads only the fields of `GrokDaemonMessages`.
///
/// Before it connects, the socket and its folder must belong to this user
/// with no group or other permission bits; after it connects, the peer's
/// user (`LOCAL_PEERCRED`) must be this user. Every wait has a deadline
/// (connect 1 s, each call 3 s, all of it 5 s) and checks task
/// cancellation every 100 ms. Run it off the main actor; it blocks its
/// thread for at most the total deadline. Nothing here logs.
public nonisolated final class GrokDaemonClient {
    public struct Timeouts: Equatable, Sendable {
        public var connect: Duration
        public var call: Duration
        public var total: Duration

        public init(
            connect: Duration = .seconds(1), call: Duration = .seconds(3),
            total: Duration = .seconds(5)
        ) {
            self.connect = connect
            self.call = call
            self.total = total
        }
    }

    public enum Failure: Error, Equatable, Sendable {
        /// The socket path does not fit `sockaddr_un`.
        case pathLength
        /// No socket or no folder at the path.
        case socketMissing
        /// The socket, its folder or its peer is not this user's own, or
        /// group or others may use it.
        case socketOwner
        case connect
        case timeout
        /// An HTTP/2 or HPACK failure, or the connection closed.
        case http2
        /// A `grpc-status` other than 0.
        case grpcStatus(Int)
        /// The gRPC message or its protobuf fields did not decode.
        case decode
        case cancelled

        /// The fixed log word.
        public var reason: String {
            switch self {
            case .pathLength: "path-length"
            case .socketMissing: "socket-missing"
            case .socketOwner: "socket-owner"
            case .connect: "connect"
            case .timeout: "timeout"
            case .http2: "http2"
            case .grpcStatus: "grpc-status"
            case .decode: "decode"
            case .cancelled: "cancelled"
            }
        }
    }

    static let pollSlice: Duration = .milliseconds(100)
    static let receiveChunk = 16_384

    private let descriptor: Int32
    private let timeouts: Timeouts
    /// The end of the total time.
    public let deadline: ContinuousClock.Instant
    private var exchange = GrokHTTP2Exchange()
    private var nextStreamID: UInt32 = 1
    /// At least one byte of a `SendAction` request left Rafu: a failure after
    /// this point is uncertain, never "not sent".
    public private(set) var sendActionStarted = false

    /// Checks the socket, connects, checks the peer and sends the HTTP/2
    /// connection preface. `start` is when the total time began.
    public init(
        socketPath: String, timeouts: Timeouts = Timeouts(),
        start: ContinuousClock.Instant = .now
    ) throws(Failure) {
        self.timeouts = timeouts
        deadline = start.advanced(by: timeouts.total)
        let connectDeadline = min(ContinuousClock.now.advanced(by: timeouts.connect), deadline)
        descriptor = try Self.open(socketPath, deadline: connectDeadline)
        // All stored properties are set: from here deinit closes the
        // descriptor, also when this init throws.
        try write(
            GrokHTTP2Exchange.connectionStart(), deadline: connectDeadline, isSendAction: false)
    }

    deinit {
        Darwin.close(descriptor)
    }

    /// Whether the total time is over.
    public var isPastDeadline: Bool { ContinuousClock.now >= deadline }

    /// `ListSessions` as a lookup of one session id.
    public func lookupSession(id: String) throws(Failure) -> [GrokDaemonSessionRow] {
        let payload = try call(.listSessions, body: GrokDaemonMessages.lookupRequest(sessionID: id))
        do {
            return try GrokDaemonMessages.sessionRows(payload)
        } catch {
            throw .decode
        }
    }

    /// `SendAction`: one user message, delivery QUEUE.
    public func sendAction(sessionID: String, text: String) throws(Failure) -> GrokDaemonSendResult
    {
        let body = GrokDaemonMessages.sendActionRequest(
            sessionID: sessionID, text: text, messageID: UUID().uuidString.lowercased(),
            clientInstanceID: UUID().uuidString.lowercased())
        let payload = try call(.sendAction, body: body)
        do {
            return try GrokDaemonMessages.sendResult(payload)
        } catch {
            throw .decode
        }
    }

    /// One unary call. Internal: only the two methods above use it, and
    /// `Method` has no other case.
    func call(_ method: GrokDaemonSchema.Method, body: [UInt8]) throws(Failure) -> ArraySlice<UInt8>
    {
        let streamID = nextStreamID
        nextStreamID += 2
        let callDeadline = min(ContinuousClock.now.advanced(by: timeouts.call), deadline)
        let request = exchange.request(streamID: streamID, path: method.path, message: body)
        try write(request, deadline: callDeadline, isSendAction: method == .sendAction)
        var chunk = [UInt8](repeating: 0, count: Self.receiveChunk)
        while true {
            try Self.wait(descriptor, for: Int16(POLLIN), deadline: callDeadline)
            let count = chunk.withUnsafeMutableBytes {
                Darwin.recv(descriptor, $0.baseAddress, $0.count, 0)
            }
            if count < 0, errno == EAGAIN || errno == EINTR { continue }
            // 0: the daemon closed the connection.
            guard count > 0 else { throw .http2 }
            let received: (reply: [UInt8], response: GrokGRPCResponse?)
            do {
                received = try exchange.receive(chunk[0..<count])
            } catch {
                throw .http2
            }
            if !received.reply.isEmpty {
                try write(received.reply, deadline: callDeadline, isSendAction: false)
            }
            guard let response = received.response else { continue }
            guard response.status == 0 else { throw .grpcStatus(response.status) }
            do {
                return try GrokHTTP2.grpcPayload(response.data)
            } catch {
                throw .decode
            }
        }
    }

    // MARK: Socket

    private func write(_ bytes: [UInt8], deadline: ContinuousClock.Instant, isSendAction: Bool)
        throws(Failure)
    {
        var offset = 0
        while offset < bytes.count {
            if Task.isCancelled { throw .cancelled }
            let count = bytes.withUnsafeBytes { raw in
                Darwin.send(descriptor, raw.baseAddress! + offset, raw.count - offset, 0)
            }
            if count > 0 {
                if isSendAction { sendActionStarted = true }
                offset += count
                continue
            }
            guard count < 0, errno == EAGAIN || errno == EINTR else { throw .http2 }
            try Self.wait(descriptor, for: Int16(POLLOUT), deadline: deadline)
        }
    }

    /// Waits in 100 ms slices until `descriptor` is ready, the deadline
    /// passes, or the task is cancelled.
    private static func wait(
        _ descriptor: Int32, for events: Int16, deadline: ContinuousClock.Instant
    ) throws(Failure) {
        while true {
            if Task.isCancelled { throw .cancelled }
            let now = ContinuousClock.now
            guard now < deadline else { throw .timeout }
            let slice = min(now.duration(to: deadline), pollSlice)
            let (seconds, attoseconds) = slice.components
            let milliseconds = Int32(max(1, seconds * 1_000 + attoseconds / 1_000_000_000_000_000))
            var entry = pollfd(fd: descriptor, events: events, revents: 0)
            let result = Darwin.poll(&entry, 1, milliseconds)
            if result > 0 {
                guard entry.revents & Int16(POLLNVAL) == 0 else { throw .http2 }
                return
            }
            if result < 0, errno != EINTR { throw .http2 }
        }
    }

    /// The socket and folder checks, a non-blocking connect and the peer
    /// check. Closes the descriptor on each failure.
    private static func open(_ path: String, deadline: ContinuousClock.Instant) throws(Failure)
        -> Int32
    {
        guard path.hasPrefix("/"), path.utf8.count <= LauncherSocketAddress.maxPathBytes,
            var address = try? LauncherSocketAddress.make(path: path)
        else { throw .pathLength }
        try checkOwnerOnly((path as NSString).deletingLastPathComponent, type: S_IFDIR)
        try checkOwnerOnly(path, type: S_IFSOCK)

        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw .connect }
        var connected = false
        defer { if !connected { Darwin.close(descriptor) } }
        var noSignal: Int32 = 1
        guard fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0,
            fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0,
            setsockopt(
                descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSignal,
                socklen_t(MemoryLayout<Int32>.size)) == 0
        else { throw .connect }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if result != 0 {
            let failure = errno
            guard failure == EINPROGRESS || failure == EINTR else {
                throw failure == ENOENT ? .socketMissing : .connect
            }
            try wait(descriptor, for: Int16(POLLOUT), deadline: deadline)
            var socketError: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &socketError, &length) == 0,
                socketError == 0
            else { throw .connect }
        }
        var credentials = xucred()
        var length = socklen_t(MemoryLayout<xucred>.size)
        guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERCRED, &credentials, &length) == 0,
            credentials.cr_version == XUCRED_VERSION, credentials.cr_uid == getuid()
        else { throw .socketOwner }
        connected = true
        return descriptor
    }

    /// `lstat`: the expected file type, this user as owner, no group or
    /// other permission bits. A symbolic link fails the type check.
    private static func checkOwnerOnly(_ path: String, type: mode_t) throws(Failure) {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            throw errno == ENOENT || errno == ENOTDIR ? .socketMissing : .socketOwner
        }
        guard info.st_mode & S_IFMT == type, info.st_uid == getuid(), info.st_mode & 0o077 == 0
        else { throw .socketOwner }
    }
}
