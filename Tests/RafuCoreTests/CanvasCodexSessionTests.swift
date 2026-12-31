import Darwin
import Foundation
import Synchronization
import Testing

@testable import RafuCore

@Suite(.serialized)
struct CanvasCodexSessionTests {
    /// The server makes its socket file at `bind` and accepts only after
    /// `listen`. A connect in between is refused (CI, 2026-11-15:
    /// "Codex did not complete the control connection"). The control
    /// connection retries until its deadline.
    @Test func controlConnectionWaitsForAListenerBehindAnExistingSocket() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let path = fixture.root.appendingPathComponent("socket").path
        let server = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        defer { Darwin.close(server) }
        var address = try LauncherSocketAddress.make(path: path)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        #expect(bound == 0)
        // Bound and not listening for the whole timeout: refused, then timeout.
        #expect(throws: CanvasCodexRPC.RPCError.timeout) {
            _ = try CanvasCodexRPC(endpoint: fixture.endpoint, timeout: 0.2)
        }
        // Listening starts later: the connect gets through. The peer then
        // closes without a handshake, so the error is a transport error,
        // never the refused-connect timeout.
        let accepted = DispatchSemaphore(value: 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.15) {
            _ = Darwin.listen(server, 1)
            let peer = Darwin.accept(server, nil, nil)
            if peer >= 0 { Darwin.close(peer) }
            accepted.signal()
        }
        do {
            _ = try CanvasCodexRPC(endpoint: fixture.endpoint, timeout: 5)
            Issue.record("A peer that closes at once cannot complete the handshake.")
        } catch let error as CanvasCodexRPC.RPCError {
            #expect(error != .timeout)
        }
        #expect(accepted.wait(timeout: .now() + 5) == .success)
    }

    @Test func relayRemovesTheCompressionOfferFromTheUpgrade() {
        let request =
            "GET /rpc HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\n"
            + "X-Codex-App-Server-Compression: zstd-stream-v1\r\n"
            + "Sec-WebSocket-Extensions: permessage-deflate\r\n"
            + "Sec-WebSocket-Key: abc\r\n\r\n"
        let result = String(
            decoding: CanvasCodexProxy.withoutCompressionOffer(Data(request.utf8)), as: UTF8.self)
        #expect(
            result
                == "GET /rpc HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\n"
                + "Sec-WebSocket-Key: abc\r\n\r\n")
        let plain = Data("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n".utf8)
        #expect(CanvasCodexProxy.withoutCompressionOffer(plain) == plain)
    }

    @Test func terminalUsesPrivateEndpointAndServerStopsOnExit() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let arguments = ["resume", "a value; $(literal)"]
        let status = CanvasCodexSession.run(
            executable: fixture.executable.path, arguments: arguments,
            environment: ProcessInfo.processInfo.environment.merging([
                "RAFU_CANVAS_TOKEN": "fixture-token",
                "RAFU_CANVAS_SOCKET": "/tmp/fixture-bridge.sock",
            ]) { _, value in value },
            serverArguments: ["-c", "mcp_servers.rafu.command=\"/test/bridge\""]
        )
        #expect(status == 23)
        let terminal = try fixture.read("terminal.json")
        let server = try fixture.read("server.json")
        let terminalArguments = try #require(terminal["arguments"] as? [String])
        let serverArguments = try #require(server["arguments"] as? [String])
        #expect(terminalArguments.first == "--remote")
        let endpoint = try #require(terminalArguments.dropFirst().first)
        #expect(endpoint.hasPrefix("unix:///tmp/rafu-cdx-"))
        #expect(Array(terminalArguments.dropFirst(4)) == arguments)
        #expect(serverArguments.prefix(2) == ["app-server", "--listen"])
        let backendEndpoint = String(endpoint.dropLast("terminal".count)) + "socket"
        #expect(serverArguments[2] == backendEndpoint)
        #expect(
            serverArguments.contains(
                "mcp_servers.rafu.env.RAFU_CANVAS_CODEX_ENDPOINT=\"\(backendEndpoint)\""))
        #expect(
            serverArguments.contains(
                "mcp_servers.rafu.env.RAFU_CANVAS_CODEX_EXECUTABLE=\"\(fixture.executable.path)\""))
        let serverPID = try #require(server["pid"] as? Int32)
        #expect(kill(serverPID, 0) == -1)
        #expect(errno == ESRCH)
        #expect(
            !FileManager.default.fileExists(atPath: String(endpoint.dropFirst("unix://".count))))
    }

    /// Records bridge requests and printed lines for a supervisor run.
    private final class BridgeProbe: Sendable {
        let requests = Mutex<[CanvasBridgeRequest]>([])
        let lines = Mutex<[String]>([])
        let bindReply = Mutex(CanvasBridgeResponse())
        let bindFailure = Mutex<(any Error)?>(nil)
        let grantReply = Mutex(CanvasBridgeResponse())

        func exchange(_ request: CanvasBridgeRequest) throws -> CanvasBridgeResponse {
            requests.withLock { $0.append(request) }
            if request.operation == CanvasAgentFullAccess.grantOperation {
                return grantReply.withLock { $0 }
            }
            if request.operation == "bind" {
                if let failure = bindFailure.withLock({ $0 }) { throw failure }
                return bindReply.withLock { $0 }
            }
            return CanvasBridgeResponse()
        }

        func run(_ fixture: Fixture, arguments: [String] = []) -> Int32 {
            CanvasCodexSession.run(
                executable: fixture.executable.path, arguments: arguments,
                environment: ProcessInfo.processInfo.environment.merging([
                    "RAFU_CANVAS_TOKEN": "fixture-private-token",
                    "RAFU_CANVAS_SOCKET": "/tmp/fixture-bridge.sock",
                ]) { _, value in value },
                serverArguments: [],
                exchange: { try self.exchange($0) },
                report: { line in self.lines.withLock { $0.append(line) } })
        }
    }

    @Test func releaseFollowsTheTerminalExitSoAnotherRunCanBind() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let probe = BridgeProbe()
        #expect(probe.run(fixture) == 23)
        let requests = probe.requests.withLock { $0 }
        #expect(requests.map(\.operation) == ["bind", "release"])
        #expect(requests[1].endpoint == requests[0].endpoint)
        #expect(requests[1].provider == "codex")
        #expect(requests.allSatisfy { $0.token == "fixture-private-token" })
        // A normal exit prints nothing.
        #expect(probe.lines.withLock { $0.isEmpty })
    }

    @Test("A resumed thread id is bound, and Rafu makes no thread")
    func resumedThreadIsBound() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let probe = BridgeProbe()
        let id = "0199f0a1-0000-7000-8000-00000000000a"
        // A model change by Rafu types this line too.
        let arguments = ["resume", id, "-c", "model=\"m\""]
        #expect(probe.run(fixture, arguments: arguments) == 23)
        let requests = probe.requests.withLock { $0 }
        #expect(requests.map(\.operation) == ["bind", "release"])
        #expect(requests[0].threadID == id)
        let terminal = try #require(fixture.read("terminal.json")["arguments"] as? [String])
        #expect(Array(terminal.dropFirst(4)) == arguments)
        // No control connection asked the server for a thread.
        #expect(
            !FileManager.default.fileExists(
                atPath: fixture.root.appendingPathComponent("requests.json").path))
        #expect(probe.lines.withLock { $0.isEmpty })
    }

    @Test("A refused bind of a resumed thread starts no Codex")
    func resumedThreadNeedsItsLink() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let probe = BridgeProbe()
        probe.bindReply.withLock { $0 = CanvasBridgeResponse(error: "No.") }
        #expect(probe.run(fixture, arguments: ["resume", UUID().uuidString]) == 126)
        #expect(
            !FileManager.default.fileExists(
                atPath: fixture.root.appendingPathComponent("terminal.json").path))
    }

    @Test("Full access on a resumed thread needs the grant of the app")
    func resumedThreadAsksForTheGrant() throws {
        let bypass = CanvasAgentFullAccess.codexBypassFlag
        let fixture = try Fixture()
        defer { fixture.remove() }
        let probe = BridgeProbe()
        probe.grantReply.withLock {
            $0 = CanvasBridgeResponse(error: CanvasAgentFullAccess.noGrantNotice)
        }
        #expect(probe.run(fixture, arguments: ["resume", UUID().uuidString, bypass]) == 23)
        let server = try #require(fixture.read("server.json")["arguments"] as? [String])
        let terminal = try #require(fixture.read("terminal.json")["arguments"] as? [String])
        #expect(!terminal.contains(bypass))
        #expect(!server.contains(where: { $0.contains("danger-full-access") }))
        #expect(
            probe.requests.withLock { $0.map(\.operation) }
                == [CanvasAgentFullAccess.grantOperation, "bind", "release"])
    }

    @Test func fullAccessReachesTheServerOnlyWithTheAppsGrant() throws {
        let bypass = CanvasAgentFullAccess.codexBypassFlag
        for granted in [true, false] {
            let fixture = try Fixture()
            defer { fixture.remove() }
            let probe = BridgeProbe()
            if !granted {
                probe.grantReply.withLock {
                    $0 = CanvasBridgeResponse(error: CanvasAgentFullAccess.noGrantNotice)
                }
            }
            #expect(probe.run(fixture, arguments: [bypass, "fix it"]) == 23)
            let server = try #require(fixture.read("server.json")["arguments"] as? [String])
            let terminal = try #require(fixture.read("terminal.json")["arguments"] as? [String])
            #expect(!terminal.contains(bypass))
            #expect(terminal.last == "fix it")
            let overrides = CanvasAgentFullAccess.serverOverrides
            #expect(Array(server.suffix(overrides.count)) == overrides || !granted)
            #expect(server.contains(where: { $0.contains("danger-full-access") }) == granted)
            let operations = probe.requests.withLock { $0.map(\.operation) }
            #expect(operations == [CanvasAgentFullAccess.grantOperation, "bind", "release"])
            let lines = probe.lines.withLock { $0 }
            #expect(lines == (granted ? [] : [CanvasAgentFullAccess.noGrantNotice]))
        }
    }

    @Test func noFlagAsksForNoGrant() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let probe = BridgeProbe()
        #expect(probe.run(fixture, arguments: ["fix it"]) == 23)
        let server = try #require(fixture.read("server.json")["arguments"] as? [String])
        #expect(!server.contains(where: { $0.contains("danger-full-access") }))
        #expect(probe.requests.withLock { $0.map(\.operation) } == ["bind", "release"])
    }

    @Test func refusedBindReportsTheAppReasonAndANextStep() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let probe = BridgeProbe()
        let reason = "Another agent is already connected in this terminal."
        probe.bindReply.withLock { $0 = CanvasBridgeResponse(error: reason) }
        #expect(probe.run(fixture) == 126)
        let lines = probe.lines.withLock { $0 }
        #expect(lines.count == 1)
        let line = try #require(lines.first)
        #expect(line.hasPrefix("Rafu: Ensemble could not bind the Codex session."))
        #expect(line.contains(reason))
        #expect(line.contains("start a new terminal"))
        #expect(!line.contains("rafu-cdx"))
        #expect(!line.contains("fixture-private-token"))
        #expect(!line.contains("/tmp"))
        #expect(line.utf8.count < 300)
        #expect(probe.requests.withLock { $0.map(\.operation) } == ["bind"])
        // No terminal started, so there is nothing to release.
        #expect(
            !FileManager.default.fileExists(
                atPath: fixture.root.appendingPathComponent("terminal.json").path))
    }

    @Test func unreachableAppDuringBindIsNamedWithoutDetail() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let probe = BridgeProbe()
        probe.bindFailure.withLock { $0 = LauncherIPCClientError.disconnected }
        #expect(probe.run(fixture) == 126)
        let line = try #require(probe.lines.withLock { $0.first })
        #expect(line.contains("Rafu did not answer."))
        #expect(line.contains("Run codex again"))
        #expect(!line.contains("rafu-cdx"))
    }

    @Test func deliveryPreservesMessageAndThreadArguments() async throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let socket = try fixture.bindSocket()
        defer { Darwin.close(socket) }
        let threadID = UUID().uuidString
        let message = "Review this line.\nLiteral: ; $(touch /never-run)"
        try await CanvasCodexSession.sendApproved(
            executable: fixture.executable.path, endpoint: fixture.endpoint,
            threadID: threadID, text: message, approvedPaths: [fixture.executable.path]
        )
        let queued = try fixture.read("queue.json")
        #expect(
            queued["arguments"] as? [String]
                == [
                    "queue", "--remote", fixture.endpoint, "--thread", threadID, "--message",
                    message,
                ]
        )
    }

    @Test func plainLaunchPreparesThreadButExplicitResumeKeepsItsSelection() {
        #expect(CanvasCodexSession.shouldPrepareThread([]))
        #expect(
            CanvasCodexSession.shouldPrepareThread(["--model", "example", "Explain this file"]))
        #expect(!CanvasCodexSession.shouldPrepareThread(["resume", "--last"]))
        #expect(!CanvasCodexSession.shouldPrepareThread(["-C", "/workspace", "fork", "--last"]))
    }

    @Test("Codex does not ask for an update at its start, and an argument of the user wins")
    func terminalLaunchAsksForNoUpdate() {
        let user = ["resume", "thread", "-c", "check_for_update_on_startup=true"]
        #expect(
            CanvasCodexSession.terminalLaunch(frontend: "/tmp/x/terminal", arguments: user)
                == [
                    "--remote", "unix:///tmp/x/terminal", "-c", "check_for_update_on_startup=false",
                ]
                + user)
    }

    @Test func controlConnectionCreatesResumableThreadWithoutStartingTurn() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let process = Process()
        process.executableURL = fixture.executable
        process.arguments = ["app-server", "--listen", fixture.endpoint]
        let ready = Pipe()
        process.standardOutput = ready
        try process.run()
        defer {
            process.terminate()
            process.waitUntilExit()
        }
        #expect(try ready.fileHandleForReading.read(upToCount: 1) == Data("R".utf8))
        let rpc = try CanvasCodexRPC(endpoint: fixture.endpoint)
        let thread = try rpc.createThread(cwd: fixture.root.path)
        #expect(thread == "00000000-0000-4000-8000-000000000001")
        try rpc.resumeThread(thread)
        let requests = try fixture.read("requests.json")
        #expect(
            requests["methods"] as? [String] == [
                "initialize", "initialized", "thread/start", "thread/name/set", "thread/resume",
            ])
    }

    @Test func controlConnectionRejectsOversizedFramesBeforeReadingPayload() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let process = Process()
        process.executableURL = fixture.executable
        process.arguments = ["app-server", "--listen", fixture.endpoint]
        process.environment = ProcessInfo.processInfo.environment.merging([
            "RAFU_TEST_RPC_OVERSIZE": "1"
        ]) { _, value in value }
        let ready = Pipe()
        process.standardOutput = ready
        try process.run()
        defer {
            process.terminate()
            process.waitUntilExit()
        }
        #expect(try ready.fileHandleForReading.read(upToCount: 1) == Data("R".utf8))
        #expect(throws: CanvasCodexRPC.RPCError.protocolViolation) {
            _ = try CanvasCodexRPC(endpoint: fixture.endpoint)
        }
    }

    @Test func proxyRevokesBeforeForwardingNavigationButAllowsInitialResume() throws {
        let backend = try Fixture()
        let frontend = try Fixture()
        defer {
            backend.remove()
            frontend.remove()
        }
        let process = Process()
        process.executableURL = backend.executable
        process.arguments = ["app-server", "--listen", backend.endpoint]
        let ready = Pipe()
        process.standardOutput = ready
        try process.run()
        defer {
            process.terminate()
            process.waitUntilExit()
        }
        #expect(try ready.fileHandleForReading.read(upToCount: 1) == Data("R".utf8))
        let expected = "00000000-0000-4000-8000-000000000001"
        let marker = backend.root.appendingPathComponent("suspended")
        let proxy = try CanvasCodexProxy(
            frontend: frontend.root.appendingPathComponent("socket").path,
            backend: backend.endpoint, threadID: expected
        ) { _, _ in
            try Data("revoked".utf8).write(to: marker)
        }
        defer { proxy.stop() }
        let rpc = try CanvasCodexRPC(endpoint: frontend.endpoint)
        try rpc.resumeThread(expected)
        #expect(!FileManager.default.fileExists(atPath: marker.path))
        _ = try rpc.createThread(cwd: backend.root.path)
        let requests = try backend.read("requests.json")
        #expect(requests["suspensionSeen"] as? Bool == true)
    }

    @Test(arguments: [false, true])
    func proxyStreamsLargeMatchedResponsesAndRejectsUnknownIDs(unknownID: Bool) throws {
        let backend = try Fixture()
        let frontend = try Fixture()
        defer {
            backend.remove()
            frontend.remove()
        }
        let server = Process()
        server.executableURL = backend.executable
        server.arguments = ["app-server", "--listen", backend.endpoint]
        server.environment = ProcessInfo.processInfo.environment.merging([
            "RAFU_TEST_PROXY_LARGE": unknownID ? "unknown" : "matched"
        ]) { _, value in value }
        let ready = Pipe()
        server.standardOutput = ready
        try server.run()
        defer {
            server.terminate()
            server.waitUntilExit()
        }
        #expect(try ready.fileHandleForReading.read(upToCount: 1) == Data("R".utf8))
        let marker = backend.root.appendingPathComponent("suspended")
        let proxy = try CanvasCodexProxy(
            frontend: frontend.root.appendingPathComponent("socket").path,
            backend: backend.endpoint, threadID: UUID().uuidString
        ) { reason, _ in
            try Data(reason.rawValue.utf8).write(to: marker)
        }
        defer { proxy.stop() }
        let client = Process()
        client.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        client.arguments = [
            "-c",
            #"""
            import json, socket, struct, sys
            connection = socket.socket(socket.AF_UNIX)
            connection.settimeout(5)
            connection.connect(sys.argv[1])
            connection.sendall(b'GET / HTTP/1.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: AAAAAAAAAAAAAAAAAAAAAA==\r\nSec-WebSocket-Version: 13\r\n\r\n')
            def exact(count):
                data = b''
                while len(data) < count:
                    part = connection.recv(count - len(data))
                    if not part: raise EOFError()
                    data += part
                return data
            header = b''
            while not header.endswith(b'\r\n\r\n'): header += exact(1)
            for identifier in [1, 2]:
                request = json.dumps({'id': identifier, 'method': 'fixture/large'}).encode()
                connection.sendall(bytes([129, 128 | len(request)]) + bytes(4) + request)
                if sys.argv[2] == 'unknown':
                    assert connection.recv(1) == b''
                    break
                header = exact(2)
                length = header[1] & 127
                if length == 126: length = struct.unpack('!H', exact(2))[0]
                elif length == 127: length = struct.unpack('!Q', exact(8))[0]
                response = json.loads(exact(length))
                assert response['id'] == identifier
                assert response['result']['padding'] == 'x' * 524288
            connection.close()
            """#, frontend.root.appendingPathComponent("socket").path,
            unknownID ? "unknown" : "matched",
        ]
        try client.run()
        client.waitUntilExit()
        #expect(client.terminationStatus == 0)
        if unknownID {
            #expect(try String(contentsOf: marker, encoding: .utf8) == "transportLost")
        }
    }

    /// A fixture server, a relay in front of it, and a record of what the relay
    /// told the app. Python clients play the TUI, one process per phase.
    private final class RelayHarness {
        let backend: Fixture
        let frontend: Fixture
        let server: Process
        let probe = LinkProbe()
        let thread = UUID().uuidString
        private(set) var proxy: CanvasCodexProxy!
        var socket: String { frontend.root.appendingPathComponent("socket").path }

        init() throws {
            backend = try Fixture()
            frontend = try Fixture()
            server = Process()
            server.executableURL = backend.executable
            server.arguments = ["app-server", "--listen", backend.endpoint]
            let ready = Pipe()
            server.standardOutput = ready
            try server.run()
            #expect(try ready.fileHandleForReading.read(upToCount: 1) == Data("R".utf8))
            let probe = probe
            let records = frontend.root
            proxy = try CanvasCodexProxy(
                frontend: socket, backend: backend.endpoint, threadID: thread,
                resume: {
                    // The file lets the TUI script check the count between frames.
                    probe.attempts.withLock { $0 += 1 }
                    let refused = probe.refusesResume.withLock { $0 }
                    let count = probe.resumes.withLock { count in
                        if !refused { count += 1 }
                        return count
                    }
                    try? Data("\(count)".utf8).write(
                        to: records.appendingPathComponent("resumes"), options: .atomic)
                    if refused { throw CanvasCodexSession.SessionError.deliveryFailed }
                },
                suspend: { reason, cause in
                    let words = probe.suspensions.withLock { list in
                        list.append(reason)
                        return probe.causes.withLock { causes in
                            causes.append(cause)
                            return zip(list, causes).map { "\($0.rawValue):\($1.rawValue)" }
                        }
                    }
                    try? Data(words.joined(separator: " ").utf8).write(
                        to: records.appendingPathComponent("suspensions"), options: .atomic)
                    probe.suspended.signal()
                })
        }

        /// Runs one TUI phase. Its exit status is 0 only if every assertion held.
        func client(_ body: String) throws -> Int32 {
            let client = Process()
            client.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            client.arguments = [
                "-c", Self.prelude + body, socket, thread, frontend.root.path,
            ]
            try client.run()
            client.waitUntilExit()
            return client.terminationStatus
        }

        /// Waits for the relay's next `suspend` call. A bounded signal wait, not a sleep.
        func awaitSuspension() -> Bool {
            probe.suspended.wait(timeout: .now() + 15) == .success
        }

        func tearDown() {
            proxy.stop()
            server.terminate()
            server.waitUntilExit()
            backend.remove()
            frontend.remove()
        }

        private static let prelude = #"""
            import json, socket, struct, sys
            path, thread, records = sys.argv[1], sys.argv[2], sys.argv[3]
            other = '00000000-0000-4000-8000-000000000001'
            def resumes():
                try:
                    return int(open(records + '/resumes').read())
                except FileNotFoundError:
                    return 0
            def suspensions():
                try:
                    return open(records + '/suspensions').read().split()
                except FileNotFoundError:
                    return []
            def emit(connection, identifier, frames):
                send(connection, {'id': identifier, 'method': 'fixture/emit', 'params': {'frames': frames}})
                for frame in frames:
                    assert receive(connection) == frame
                assert receive(connection)['id'] == identifier
            def refusal(identifier):
                return {'id': identifier, 'error': {'code': -32600, 'message': 'refused'}}
            def exact(connection, count):
                data = b''
                while len(data) < count:
                    part = connection.recv(count - len(data))
                    if not part: raise EOFError()
                    data += part
                return data
            def connect():
                connection = socket.socket(socket.AF_UNIX)
                connection.settimeout(10)
                connection.connect(path)
                connection.sendall(b'GET / HTTP/1.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: AAAAAAAAAAAAAAAAAAAAAA==\r\nSec-WebSocket-Version: 13\r\n\r\n')
                header = b''
                while not header.endswith(b'\r\n\r\n'): header += exact(connection, 1)
                assert header.startswith(b'HTTP/1.1 101 '), header
                return connection
            def send(connection, value):
                data = json.dumps(value).encode()
                if len(data) < 126: head = bytes([129, 128 | len(data)])
                elif len(data) < 65536: head = bytes([129, 128 | 126]) + struct.pack('!H', len(data))
                else: head = bytes([129, 128 | 127]) + struct.pack('!Q', len(data))
                connection.sendall(head + bytes(4) + data)
            def receive(connection):
                header = exact(connection, 2)
                length = header[1] & 127
                if length == 126: length = struct.unpack('!H', exact(connection, 2))[0]
                elif length == 127: length = struct.unpack('!Q', exact(connection, 8))[0]
                return json.loads(exact(connection, length))
            def resume(connection, identifier):
                send(connection, {'id': identifier, 'method': 'thread/resume', 'params': {'threadId': thread}})
                assert receive(connection)['id'] == identifier
            def closed(connection):
                try:
                    return connection.recv(1) == b''
                except ConnectionResetError:
                    return True

            """#
    }

    private final class LinkProbe: Sendable {
        let suspensions = Mutex<[CanvasCodexProxy.SuspensionReason]>([])
        let causes = Mutex<[CanvasRelayCause]>([])
        let resumes = Mutex(0)
        let attempts = Mutex(0)
        /// The app refuses each resume while this is true.
        let refusesResume = Mutex(false)
        let suspended = DispatchSemaphore(value: 0)
    }

    /// Regression: the relay stopped listening after its first connection, so the
    /// TUI's automatic reconnect was refused until it timed out.
    @Test func relayAcceptsAReconnectOnTheSamePathAfterADrop() throws {
        let harness = try RelayHarness()
        defer { harness.tearDown() }
        // The TUI resumes the bound thread, then its socket drops without a close frame.
        #expect(
            try harness.client(
                """
                connection = connect()
                resume(connection, 1)
                connection.close()
                """) == 0)
        #expect(harness.awaitSuspension())
        #expect(harness.probe.suspensions.withLock { $0 } == [.transportLost])
        #expect(harness.probe.resumes.withLock { $0 } == 0)
        // The automatic reconnect reaches the same path and resumes the bound thread.
        #expect(
            try harness.client(
                """
                connection = connect()
                resume(connection, 1)
                connection.close()
                """) == 0)
        #expect(harness.probe.resumes.withLock { $0 } == 1)
        // The final close is the terminal's own way out after one restored drop.
        #expect(harness.awaitSuspension())
        #expect(harness.proxy.outcome == .restored(count: 1, first: .terminalClosed))
    }

    @Test func relayAcceptsAnIDThatWasPendingOnTheDroppedConnection() throws {
        let harness = try RelayHarness()
        defer { harness.tearDown() }
        #expect(
            try harness.client(
                """
                connection = connect()
                send(connection, {'id': 7, 'method': 'fixture/silent', 'params': {}})
                connection.close()
                """) == 0)
        #expect(harness.awaitSuspension())
        #expect(
            try harness.client(
                """
                connection = connect()
                resume(connection, 7)
                connection.close()
                """) == 0)
        #expect(harness.probe.resumes.withLock { $0 } == 1)
    }

    /// A changed conversation survives a reconnect. Only a proof frame (a turn
    /// or a resume for the bound thread) on the new connection recovers it.
    @Test func relayResumesAChangedConversationAfterAReconnectOnlyWithProof() throws {
        let harness = try RelayHarness()
        defer { harness.tearDown() }
        #expect(
            try harness.client(
                """
                connection = connect()
                send(connection, {'id': 1, 'method': 'thread/start', 'params': {}})
                assert receive(connection)['id'] == 1
                connection.close()
                """) == 0)
        #expect(harness.awaitSuspension())
        #expect(
            try harness.client(
                """
                connection = connect()
                send(connection, {'id': 1, 'method': 'thread/read', 'params': {'threadId': thread}})
                assert receive(connection)['id'] == 1
                assert resumes() == 0
                resume(connection, 2)
                assert resumes() == 1
                connection.close()
                """) == 0)
        #expect(harness.awaitSuspension())
        #expect(harness.probe.resumes.withLock { $0 } == 1)
        #expect(harness.probe.suspensions.withLock { $0 } == [.sessionChanged, .transportLost])
        #expect(harness.probe.causes.withLock { $0 } == [.threadStart, .transport])
        #expect(harness.proxy.outcome == .restored(count: 1, first: .sessionChange))
    }

    /// The incident: Codex 0.178 starts a recap thread after 30 idle minutes,
    /// and the server refuses it. The link comes back with no user action.
    @Test func relayRecoversWhenTheServerRefusesAThreadStart() throws {
        let harness = try RelayHarness()
        defer { harness.tearDown() }
        #expect(
            try harness.client(
                """
                connection = connect()
                resume(connection, 1)
                send(connection, {'id': 2, 'method': 'thread/start', 'params': {'fixture': 'refuse'}})
                answer = receive(connection)
                assert answer['id'] == 2 and 'error' in answer
                assert suspensions() == ['sessionChanged:thread_start'], suspensions()
                assert resumes() == 1
                connection.close()
                """) == 0)
        #expect(harness.awaitSuspension())
        #expect(harness.awaitSuspension())
        #expect(harness.probe.resumes.withLock { $0 } == 1)
        #expect(harness.probe.suspensions.withLock { $0 } == [.sessionChanged, .transportLost])
        #expect(harness.proxy.outcome == .restored(count: 1, first: .sessionChange))
    }

    @Test func relayStaysDownAfterAThreadStartUntilABoundTurn() throws {
        let harness = try RelayHarness()
        defer { harness.tearDown() }
        #expect(
            try harness.client(
                """
                connection = connect()
                resume(connection, 1)
                send(connection, {'id': 2, 'method': 'thread/start', 'params': {}})
                assert receive(connection)['result']['thread']['id'] == other
                assert resumes() == 0
                # A turn for the bound thread proves the terminal shows it.
                send(connection, {'id': 3, 'method': 'turn/start', 'params': {'threadId': thread}})
                assert receive(connection)['id'] == 3
                assert resumes() == 1
                # Events of the thread the terminal started do not change the link.
                emit(connection, 4, [{'method': 'thread/status/changed', 'params': {'threadId': other}}])
                assert suspensions() == ['sessionChanged:thread_start'], suspensions()
                # A turn in that thread selects it again.
                send(connection, {'id': 5, 'method': 'turn/start', 'params': {'threadId': other}})
                assert receive(connection)['id'] == 5
                assert suspensions() == ['sessionChanged:thread_start', 'sessionChanged:foreign_request'], suspensions()
                connection.close()
                """) == 0)
        #expect(harness.probe.resumes.withLock { $0 } == 1)
        #expect(harness.proxy.outcome == .lost(.sessionChange))
    }

    @Test func relayNeverRecoversAForkOrUnsubscribeOnARefusal() throws {
        let harness = try RelayHarness()
        defer { harness.tearDown() }
        #expect(
            try harness.client(
                """
                connection = connect()
                resume(connection, 1)
                send(connection, {'id': 2, 'method': 'thread/fork', 'params': {'threadId': thread, 'fixture': 'refuse'}})
                assert 'error' in receive(connection)
                send(connection, {'id': 3, 'method': 'thread/unsubscribe', 'params': {'threadId': thread, 'fixture': 'refuse'}})
                assert 'error' in receive(connection)
                assert resumes() == 0
                assert suspensions() == ['sessionChanged:fork'], suspensions()
                resume(connection, 4)
                assert resumes() == 1
                send(connection, {'id': 5, 'method': 'thread/unsubscribe', 'params': {'threadId': thread, 'fixture': 'refuse'}})
                assert 'error' in receive(connection)
                assert resumes() == 1
                assert suspensions()[-1] == 'sessionChanged:unsubscribe', suspensions()
                connection.close()
                """) == 0)
        #expect(harness.proxy.outcome == .lost(.sessionChange))
    }

    @Test func relayForeignEventDuringAPendingStartBlocksTheRefusalRecovery() throws {
        let harness = try RelayHarness()
        defer { harness.tearDown() }
        #expect(
            try harness.client(
                """
                connection = connect()
                resume(connection, 1)
                send(connection, {'id': 2, 'method': 'thread/start', 'params': {'fixture': 'silent'}})
                foreign = '00000000-0000-4000-8000-0000000000ff'
                emit(connection, 3, [{'method': 'thread/status/changed', 'params': {'threadId': foreign}}, refusal(2)])
                assert resumes() == 0
                resume(connection, 4)
                assert resumes() == 1
                connection.close()
                """) == 0)
        #expect(harness.probe.causes.withLock { $0.first } == .threadStart)
    }

    @Test func relayIgnoresAStaleRefusal() throws {
        let harness = try RelayHarness()
        defer { harness.tearDown() }
        // An unknown id, then the pending one.
        #expect(
            try harness.client(
                """
                connection = connect()
                resume(connection, 1)
                send(connection, {'id': 2, 'method': 'thread/start', 'params': {'fixture': 'silent'}})
                emit(connection, 3, [refusal(9)])
                assert resumes() == 0
                emit(connection, 4, [refusal(2)])
                assert resumes() == 1
                connection.close()
                """) == 0)
        #expect(harness.awaitSuspension())
        #expect(harness.awaitSuspension())
        // A refusal on a newer connection for a start of the replaced one.
        #expect(
            try harness.client(
                """
                first = connect()
                # The reconnect restores the transport loss of the first phase.
                resume(first, 1)
                assert resumes() == 2
                send(first, {'id': 2, 'method': 'thread/start', 'params': {'fixture': 'silent'}})
                # The relay handled the start before the answer to this one.
                emit(first, 5, [])
                second = connect()
                assert closed(first)
                emit(second, 3, [refusal(2)])
                assert resumes() == 2
                resume(second, 4)
                assert resumes() == 3
                second.close()
                """) == 0)
    }

    @Test func relayKeepsTheLinkDownWhenTheStartAnswerIsTooLargeToRead() throws {
        let harness = try RelayHarness()
        defer { harness.tearDown() }
        #expect(
            try harness.client(
                """
                connection = connect()
                resume(connection, 1)
                send(connection, {'id': 2, 'method': 'thread/start', 'params': {'fixture': 'large-refuse'}})
                assert receive(connection)['id'] == 2
                assert resumes() == 0
                resume(connection, 3)
                assert resumes() == 1
                connection.close()
                """) == 0)
    }

    @Test func relayKeepsTheLinkDownWhenTheAppRefusesTheResume() throws {
        let harness = try RelayHarness()
        defer { harness.tearDown() }
        harness.probe.refusesResume.withLock { $0 = true }
        #expect(
            try harness.client(
                """
                connection = connect()
                resume(connection, 1)
                send(connection, {'id': 2, 'method': 'thread/start', 'params': {'fixture': 'refuse'}})
                assert 'error' in receive(connection)
                resume(connection, 3)
                connection.close()
                """) == 0)
        // Each proof frame asked once; the link stayed down.
        #expect(harness.probe.attempts.withLock { $0 } == 2)
        #expect(harness.probe.resumes.withLock { $0 } == 0)
        #expect(harness.proxy.outcome == .lost(.sessionChange))
        harness.probe.refusesResume.withLock { $0 = false }
        #expect(
            try harness.client(
                """
                connection = connect()
                resume(connection, 1)
                assert resumes() == 1
                connection.close()
                """) == 0)
    }

    @Test func relayReplacesAnActiveConnectionWithANewerOneWithoutALoss() throws {
        let harness = try RelayHarness()
        defer { harness.tearDown() }
        #expect(
            try harness.client(
                """
                first = connect()
                resume(first, 1)
                second = connect()
                assert closed(first)
                resume(second, 1)
                second.close()
                """) == 0)
        // Only the last close suspends: the replaced connection was not a loss.
        #expect(harness.awaitSuspension())
        #expect(harness.probe.suspensions.withLock { $0 } == [.transportLost])
        #expect(harness.probe.resumes.withLock { $0 } == 0)
        #expect(harness.proxy.outcome == .intact)
    }

    /// The incident's last server frame carried exactly 65,536 bytes of command
    /// output, the session's first frame with a 64-bit length.
    @Test(arguments: [("plain", 70 * 1_024), ("plain", 65_536), ("mixed", 65_536)])
    func relayForwardsLargeServerNotifications(kind: String, size: Int) throws {
        let harness = try RelayHarness()
        defer { harness.tearDown() }
        #expect(
            try harness.client(
                """
                connection = connect()
                send(connection, {'id': 1, 'method': 'fixture/notify', 'params': {'threadId': thread, 'size': \(size), 'kind': '\(kind)'}})
                note = receive(connection)
                assert note['method'] == 'item/completed'
                assert len(note['params']['item']['aggregatedOutput'].encode()) == \(size)
                assert receive(connection)['id'] == 1
                connection.close()
                """) == 0)
        #expect(harness.awaitSuspension())
        // The notification itself did not end the connection.
        #expect(harness.probe.suspensions.withLock { $0 } == [.transportLost])
        #expect(harness.proxy.outcome == .intact)
    }

    @Test func largeResponseEnvelopeRequiresCanonicalResponseAndBoundedID() {
        #expect(CanvasCodexProxy.responseID(Data(#"{ "id" : 7, "result": "#.utf8)) == "7")
        #expect(CanvasCodexProxy.responseID(Data(#"{"id":"a\"b","error":"#.utf8)) != nil)
        #expect(CanvasCodexProxy.responseID(Data(#"{"id":7,"method":"#.utf8)) == nil)
        #expect(CanvasCodexProxy.responseID(Data(#"{"params":{},"id":7,"result":"#.utf8)) == nil)
        #expect(CanvasCodexProxy.responseID(Data(#"{"id":true,"result":"#.utf8)) == nil)
    }

    @Test func proxyRejectsOtherThreadAndCachedRuntimeIdentity() {
        let expected = UUID().uuidString
        #expect(
            !CanvasCodexProxy.requiresSuspension(
                ["method": "thread/resume", "params": ["threadId": expected]], threadID: expected,
                outgoing: true))
        #expect(
            CanvasCodexProxy.requiresSuspension(
                ["method": "thread/resume", "params": ["threadId": UUID().uuidString]],
                threadID: expected, outgoing: true))
        #expect(
            CanvasCodexProxy.requiresSuspension(
                ["method": "thread/unsubscribe", "params": ["threadId": expected]],
                threadID: expected, outgoing: true))
        #expect(
            CanvasCodexProxy.requiresSuspension(
                ["method": "thread/started", "params": ["thread": ["id": UUID().uuidString]]],
                threadID: expected, outgoing: false))
    }

    @Test func linkEventsClassifyFramesWithoutState() {
        let bound = UUID().uuidString
        let other = UUID().uuidString
        func event(_ object: [String: Any], outgoing: Bool) -> CanvasCodexProxy.LinkEvent {
            CanvasCodexProxy.linkEvent(object, threadID: bound, outgoing: outgoing)
        }
        #expect(
            event(["id": 4, "method": "thread/start", "params": [String: Any]()], outgoing: true)
                == .start(id: "4"))
        #expect(
            event(["method": "thread/start", "params": [String: Any]()], outgoing: true)
                == .start(id: nil))
        #expect(
            event(
                ["id": 1, "method": "thread/fork", "params": ["threadId": bound]], outgoing: true)
                == .navigation(.fork))
        #expect(
            event(
                ["id": 1, "method": "thread/unsubscribe", "params": ["threadId": bound]],
                outgoing: true) == .navigation(.unsubscribe))
        #expect(
            event(["id": 1, "method": "turn/start", "params": ["threadId": other]], outgoing: true)
                == .navigation(.foreignRequest))
        #expect(
            event(["id": 1, "method": "turn/start", "params": ["threadId": bound]], outgoing: true)
                == .boundRequest(proof: true))
        #expect(
            event(
                ["id": 1, "method": "thread/resume", "params": ["threadId": bound]], outgoing: true)
                == .boundRequest(proof: true))
        // A bound request that is not a turn or a resume proves nothing.
        #expect(
            event(
                ["id": 1, "method": "thread/read", "params": ["threadId": bound]], outgoing: true)
                == .boundRequest(proof: false))
        // A notification (no id) is not a request.
        #expect(
            event(["method": "turn/start", "params": ["threadId": bound]], outgoing: true) == .none)
        #expect(
            event(["id": 4, "error": ["code": 1]], outgoing: false)
                == .answer(id: "4", refused: true, thread: nil))
        #expect(
            event(["id": 4, "result": ["thread": ["id": other]]], outgoing: false)
                == .answer(id: "4", refused: false, thread: other))
        #expect(
            event(
                ["method": "thread/started", "params": ["thread": ["id": other]]], outgoing: false)
                == .foreignEvent([other]))
        #expect(
            event(["method": "item/completed", "params": ["threadId": bound]], outgoing: false)
                == .none)
    }

    @Test func linkEffectsFollowTheRecoveryRule() {
        typealias Proxy = CanvasCodexProxy
        let bound = UUID().uuidString
        let other = UUID().uuidString
        func facts(
            _ link: Proxy.LinkPhase = .away, navigated: Bool = false, others: [String] = [],
            pending: [String] = [], active: Bool = true
        ) -> Proxy.LinkFacts {
            Proxy.LinkFacts(
                link: link, navigated: navigated, otherThreads: others, pendingStarts: pending,
                active: active, threadID: bound)
        }
        // A start suspends and waits for its answer. A fifth one is unknown.
        var effect = Proxy.linkEffect(.start(id: "1"), facts(.live))
        #expect(effect.suspend == .threadStart)
        #expect(effect.addStart == "1")
        #expect(effect.navigated == nil)
        effect = Proxy.linkEffect(.start(id: "5"), facts(pending: ["1", "2", "3", "4"]))
        #expect(effect.addStart == nil)
        #expect(effect.navigated == true)
        // The refusal of the only pending start recovers, and nothing else does.
        let refusal = Proxy.LinkEvent.answer(id: "1", refused: true, thread: nil)
        #expect(Proxy.linkEffect(refusal, facts(pending: ["1"])).recover)
        #expect(!Proxy.linkEffect(refusal, facts(pending: ["1", "2"])).recover)
        #expect(!Proxy.linkEffect(refusal, facts(navigated: true, pending: ["1"])).recover)
        #expect(!Proxy.linkEffect(refusal, facts(pending: ["1"], active: false)).recover)
        #expect(Proxy.linkEffect(refusal, facts(pending: ["2"])) == Proxy.LinkEffect())
        // A started thread is remembered; its events are then tolerated.
        effect = Proxy.linkEffect(
            .answer(id: "1", refused: false, thread: other), facts(pending: ["1"]))
        #expect(effect.addOtherThreads == [other])
        #expect(effect.navigated == true)
        #expect(!effect.recover)
        #expect(
            Proxy.linkEffect(.foreignEvent([other]), facts(.live, others: [other]))
                == Proxy.LinkEffect())
        // Codex can still name the thread of an unknown event as a subagent.
        let stranger = UUID().uuidString
        effect = Proxy.linkEffect(.foreignEvent([stranger]), facts(.live, others: [other]))
        #expect(effect.suspend == .foreignEvent)
        #expect(effect.navigated == nil)
        #expect(effect.unnamedThreads == [Proxy.UnnamedThread(id: stranger)])
        // A streamed answer is unread: the start may have succeeded.
        effect = Proxy.linkEffect(.streamedAnswer(id: "1"), facts(pending: ["1"]))
        #expect(effect.navigated == true)
        #expect(!effect.recover)
        // The proof needs a turn or resume, the active connection and no start in flight.
        #expect(Proxy.linkEffect(.boundRequest(proof: true), facts(navigated: true)).recover)
        #expect(!Proxy.linkEffect(.boundRequest(proof: false), facts()).recover)
        #expect(!Proxy.linkEffect(.boundRequest(proof: true), facts(pending: ["1"])).recover)
        #expect(!Proxy.linkEffect(.boundRequest(proof: true), facts(active: false)).recover)
        // A transport loss keeps its own restore; a live link does nothing.
        #expect(
            Proxy.linkEffect(.boundRequest(proof: false), facts(.lostInTransport))
                .restoreTransport)
        #expect(Proxy.linkEffect(.boundRequest(proof: true), facts(.live)) == Proxy.LinkEffect())
    }

    /// The order that Codex 0.180.0 sent on 2026-12-26: the item of the parent
    /// first, then the events of the subagent, with no `thread/started`.
    @Test func subagentsOfTheConversationKeepTheLink() {
        typealias Proxy = CanvasCodexProxy
        let bound = UUID().uuidString
        let child = UUID().uuidString
        let grandchild = UUID().uuidString
        let stranger = UUID().uuidString
        var others: [String] = []
        func effect(_ object: [String: Any], outgoing: Bool = false) -> Proxy.LinkEffect {
            let effect = Proxy.linkEffect(
                Proxy.linkEvent(object, threadID: bound, outgoing: outgoing),
                Proxy.LinkFacts(
                    link: .live, navigated: false, otherThreads: others, pendingStarts: [],
                    active: true, threadID: bound))
            others += effect.addOtherThreads
            return effect
        }
        func activity(of thread: String, in parent: String, kind: String) -> [String: Any] {
            [
                "method": "item/started",
                "params": [
                    "threadId": parent,
                    "item": [
                        "type": "subAgentActivity", "id": "call_1", "kind": kind,
                        "agentThreadId": thread, "agentPath": "/root/one",
                    ],
                ],
            ]
        }
        func status(_ thread: String) -> [String: Any] {
            ["method": "thread/status/changed", "params": ["threadId": thread]]
        }

        // Without the item, the same event is another conversation.
        #expect(effect(status(child)).suspend == .foreignEvent)
        #expect(effect(activity(of: child, in: bound, kind: "started")).suspend == nil)
        #expect(others == [child])
        #expect(effect(status(child)) == Proxy.LinkEffect())
        #expect(effect(activity(of: grandchild, in: child, kind: "started")).suspend == nil)
        #expect(effect(status(grandchild)) == Proxy.LinkEffect())
        #expect(effect(activity(of: child, in: bound, kind: "completed")).suspend == nil)

        // An item of an unknown conversation proves nothing.
        #expect(
            effect(activity(of: UUID().uuidString, in: stranger, kind: "started")).suspend
                == .foreignEvent)
        #expect(!others.contains(stranger))
        // The user writes to the subagent in the terminal: another conversation.
        let turn: [String: Any] = [
            "id": 7, "method": "turn/start", "params": ["threadId": child],
        ]
        #expect(effect(turn, outgoing: true).suspend == .foreignRequest)
    }

    @Test func onlySubagentsOfTheConversationMayAskThroughRafu() {
        typealias Proxy = CanvasCodexProxy
        let bound = UUID().uuidString
        let subagent = UUID().uuidString
        let started = UUID().uuidString
        let child = UUID().uuidString
        func effect(parent: String, unnamed: [Proxy.UnnamedThread] = []) -> Proxy.LinkEffect {
            Proxy.linkEffect(
                .subagents([child], parent: parent),
                Proxy.LinkFacts(
                    link: .live, navigated: false, otherThreads: [subagent, started],
                    subagentThreads: [subagent], unnamedThreads: unnamed, pendingStarts: [],
                    active: true, threadID: bound))
        }
        #expect(effect(parent: bound).addSubagentThreads == [child])
        #expect(effect(parent: subagent).addSubagentThreads == [child])
        // One that the child named before counts too.
        let deeper = UUID().uuidString
        #expect(
            effect(parent: bound, unnamed: [.init(id: deeper, parent: child)]).addSubagentThreads
                == [child, deeper])
        // The terminal started this one: its events are expected, no more.
        let other = effect(parent: started)
        #expect(other.addOtherThreads == [child])
        #expect(other.addSubagentThreads.isEmpty)
        #expect(effect(parent: UUID().uuidString).addSubagentThreads.isEmpty)
    }

    // MARK: The second form of subagents (Codex 0.180.0)

    /// The frames through a real relay, with made-up ids. `child(1)` is a thread.
    private static let subagentFrames = """
        def child(number):
            return '00000000-0000-4000-9000-%012d' % number
        def spawn(children, parent=thread, place=None, status='completed', method='item/completed'):
            item = {'type': 'collabAgentToolCall', 'id': 'call_1', 'tool': 'spawnAgent', 'status': status,
                    'senderThreadId': parent, 'receiverThreadIds': children, 'agentsStates': {}}
            return {'method': method, 'params': {'threadId': place or parent, 'item': item}}
        def status(number):
            return {'method': 'thread/status/changed', 'params': {'threadId': child(number)}}
        def started(number, parent):
            return {'method': 'thread/started', 'params': {'thread': {'id': child(number), 'parentThreadId': parent}}}
        connection = connect()
        resume(connection, 1)

        """

    @Test(
        "A subagent that Codex names first never takes the link down",
        arguments: [
            // The item first, then a subagent of the subagent.
            "[spawn([child(1), 'not an id']), status(1), spawn([child(2)], child(1)), status(2)]",
            "[spawn([child(1)], method='item/started'), status(1)]",
            // Only the parent of the thread names it.
            "[started(1, thread), status(1), started(2, child(1)), status(2)]",
            // A start that Codex refused names nobody.
            "[spawn([], status='failed'), spawn([], status='failed', method='item/started')]",
        ])
    func namedSubagentKeepsTheLink(frames: String) throws {
        let harness = try RelayHarness()
        defer { harness.tearDown() }
        #expect(
            try harness.client(
                Self.subagentFrames + """
                    emit(connection, 2, \(frames))
                    assert suspensions() == [], suspensions()
                    connection.close()
                    """) == 0)
    }

    @Test(
        "The link comes back when Codex names each unknown thread later",
        arguments: [
            "[status(1), spawn([child(1)])]",
            "[status(1), status(1), started(1, thread)]",
            // Two at one time: the link waits for both names.
            "[status(1), status(2), spawn([child(1), child(2)])]",
            "[status(1), status(2), spawn([child(2)]), spawn([child(1)])]",
            // A subagent of a subagent, in each order.
            "[status(1), spawn([child(1)]), status(2), spawn([child(2)], child(1))]",
            "[status(2), spawn([child(2)], child(1)), spawn([child(1)])]",
            "[started(2, child(1)), status(1), spawn([child(1)])]",
        ])
    func laterNameRestoresTheLink(frames: String) throws {
        let harness = try RelayHarness()
        defer { harness.tearDown() }
        #expect(
            try harness.client(
                Self.subagentFrames + """
                    frames = \(frames)
                    emit(connection, 2, frames[:-1])
                    before = resumes()
                    emit(connection, 3, frames[-1:])
                    assert resumes() == before + 1
                    count = len(suspensions())
                    # The events of a named thread are normal now.
                    emit(connection, 4, [status(1)])
                    assert len(suspensions()) == count
                    connection.close()
                    """) == 0)
        #expect(harness.probe.causes.withLock { $0.first } == .foreignEvent)
    }

    @Test(
        "The link stays down when the terminal may show another conversation",
        arguments: [
            // Not all threads have a name.
            "emit(connection, 2, [status(1), status(2), spawn([child(1)])])",
            // An unknown parent, and a frame that names two parents.
            "emit(connection, 2, [status(1), spawn([child(1)], child(9))])",
            "emit(connection, 2, [status(1), spawn([child(1)], thread, child(9))])",
            "emit(connection, 2, [status(1), spawn([child(1)], child(9), thread)])",
            // The user opened the subagent, or another conversation.
            """
            emit(connection, 2, [status(1)])
            send(connection, {'id': 3, 'method': 'turn/start', 'params': {'threadId': child(1)}})
            receive(connection)
            emit(connection, 4, [spawn([child(1)])])
            """,
            """
            send(connection, {'id': 3, 'method': 'thread/unsubscribe', 'params': {'threadId': thread}})
            receive(connection)
            emit(connection, 4, [status(1), spawn([child(1)])])
            """,
            // More threads than the relay remembers.
            """
            emit(connection, 2, [status(number) for number in range(1, 66)])
            emit(connection, 3, [spawn([child(number) for number in range(1, 34)]), spawn([child(number) for number in range(34, 66)])])
            """,
            // A new connection shows nothing until its first proof frame.
            """
            emit(connection, 2, [status(1)])
            connection = connect()
            emit(connection, 3, [spawn([child(1)])])
            """,
        ])
    func linkStaysDown(steps: String) throws {
        let harness = try RelayHarness()
        defer { harness.tearDown() }
        #expect(
            try harness.client(
                Self.subagentFrames + steps + """

                    assert suspensions() != []
                    assert resumes() == 0
                    # A turn or a resume of the conversation is still the proof.
                    resume(connection, 9)
                    assert resumes() == 1
                    connection.close()
                    """) == 0)
    }

    @Test func aRequestForANamedSubagentStillSuspends() throws {
        let harness = try RelayHarness()
        defer { harness.tearDown() }
        #expect(
            try harness.client(
                Self.subagentFrames + """
                    emit(connection, 2, [status(1), spawn([child(1)])])
                    assert resumes() == 1
                    send(connection, {'id': 3, 'method': 'turn/start', 'params': {'threadId': child(1)}})
                    receive(connection)
                    assert suspensions()[-1] == 'sessionChanged:foreign_request', suspensions()
                    emit(connection, 4, [spawn([child(1)])])
                    assert resumes() == 1
                    connection.close()
                    """) == 0)
    }

    @Test func startupMetadataReadDoesNotSelectAnotherConversation() {
        let expected = UUID().uuidString
        let other = UUID().uuidString
        for params: [String: Any] in [
            ["threadId": other], ["threadId": other, "includeTurns": false],
        ] {
            #expect(
                !CanvasCodexProxy.requiresSuspension(
                    ["method": "thread/read", "params": params], threadID: expected, outgoing: true)
            )
        }
        #expect(
            CanvasCodexProxy.requiresSuspension(
                ["method": "thread/read", "params": ["threadId": other, "includeTurns": true]],
                threadID: expected, outgoing: true))
        #expect(
            CanvasCodexProxy.requiresSuspension(
                ["method": "thread/resume", "params": ["threadId": other]],
                threadID: expected, outgoing: true))
        #expect(
            CanvasCodexProxy.requiresSuspension(
                ["method": "thread/unknown", "params": ["threadId": other]],
                threadID: expected, outgoing: true))
    }

    @Test func startupSummaryTurnQueriesDoNotSelectAnotherConversation() {
        let expected = UUID().uuidString
        let other = UUID().uuidString
        let queries: [[String: Any]] = [
            ["threadId": other, "limit": 1],
            ["threadId": other, "limit": 1, "itemsView": NSNull()],
            ["threadId": other, "itemsView": "notLoaded"],
            ["threadId": other, "itemsView": "summary"],
        ]
        for params in queries {
            #expect(
                !CanvasCodexProxy.requiresSuspension(
                    ["method": "thread/turns/list", "params": params], threadID: expected,
                    outgoing: true))
        }
        for view in ["full", "unknown"] {
            #expect(
                CanvasCodexProxy.requiresSuspension(
                    [
                        "method": "thread/turns/list",
                        "params": ["threadId": other, "itemsView": view],
                    ],
                    threadID: expected, outgoing: true))
        }
    }

    @Test func executableApprovalUsesResolvedInstallPaths() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        #expect(throws: CanvasCodexSession.SessionError.untrustedExecutable) {
            try CanvasCodexSession.validateExecutable(
                fixture.executable.path, approvedPaths: ["/usr/bin/codex"])
        }
        let link = fixture.root.appendingPathComponent("approved-codex")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture.executable)
        try CanvasCodexSession.validateExecutable(
            fixture.executable.path, approvedPaths: [link.path])
    }

    @Test func listenerMayBeOwnedSymlinkToOwnedSocketButNotRegularFile() throws {
        let advertised = try Fixture()
        let actual = try Fixture()
        defer {
            advertised.remove()
            actual.remove()
        }
        let socket = try actual.bindSocket()
        defer { Darwin.close(socket) }
        let link = advertised.root.appendingPathComponent("socket")
        let target = actual.root.appendingPathComponent("socket")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        try CanvasCodexSession.validateEndpoint(advertised.endpoint)
        // The advertised directory remains 0700. Only the resolved parent changes.
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: actual.root.path)
        #expect(throws: CanvasCodexSession.SessionError.invalidEndpoint) {
            try CanvasCodexSession.validateEndpoint(advertised.endpoint)
        }
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o700], ofItemAtPath: actual.root.path)
        let jump = advertised.root.appendingPathComponent("jump")
        try FileManager.default.createSymbolicLink(at: jump, withDestinationURL: actual.root)
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(
            at: link, withDestinationURL: jump.appendingPathComponent("socket"))
        #expect(throws: CanvasCodexSession.SessionError.invalidEndpoint) {
            try CanvasCodexSession.validateEndpoint(advertised.endpoint)
        }
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: actual.executable)
        #expect(throws: CanvasCodexSession.SessionError.invalidEndpoint) {
            try CanvasCodexSession.validateEndpoint(advertised.endpoint)
        }
    }

    @Test func rejectsUnownedOrMalformedEndpointsAndInvalidMessages() async throws {
        for endpoint in [
            "ws://127.0.0.1:1", "unix:///tmp/other/socket", "unix:///tmp/rafu-cdx-../socket",
        ] {
            #expect(throws: CanvasCodexSession.SessionError.invalidEndpoint) {
                try CanvasCodexSession.validateEndpoint(endpoint)
            }
        }
        let fixture = try Fixture()
        defer { fixture.remove() }
        let socket = try fixture.bindSocket()
        defer { Darwin.close(socket) }
        await #expect(throws: CanvasCodexSession.SessionError.invalidMessage) {
            try await CanvasCodexSession.sendApproved(
                executable: fixture.executable.path, endpoint: fixture.endpoint, threadID: "wrong",
                text: "message", approvedPaths: [fixture.executable.path]
            )
        }
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: fixture.root.path)
        #expect(throws: CanvasCodexSession.SessionError.invalidEndpoint) {
            try CanvasCodexSession.validateEndpoint(fixture.endpoint)
        }
    }

    private struct Fixture {
        let root: URL
        let executable: URL
        var endpoint: String { "unix://\(root.path)/socket" }

        init() throws {
            root = URL(fileURLWithPath: "/tmp/rafu-cdx-\(UUID().uuidString)")
            try FileManager.default.createDirectory(
                at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
            )
            executable = root.appendingPathComponent("fake-codex")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes]
            let literal = String(decoding: try encoder.encode(root.path), as: UTF8.self)
            let source = """
                #!/usr/bin/python3
                import base64, hashlib, json, os, signal, socket, struct, sys
                root = \(literal)
                def record(name):
                    with open(root + '/' + name, 'w') as stream:
                        json.dump({'pid': os.getpid(), 'arguments': sys.argv[1:]}, stream)
                if sys.argv[1] == 'app-server':
                    record('server.json')
                    server = socket.socket(socket.AF_UNIX)
                    server.bind(sys.argv[3][len('unix://'):])
                    server.listen(1)
                    print('R', end='', flush=True)
                    def exact(connection, count):
                        data = b''
                        while len(data) < count:
                            chunk = connection.recv(count - len(data))
                            if not chunk:
                                raise EOFError()
                            data += chunk
                        return data
                    def serve(connection):
                        headers = b''
                        while not headers.endswith(b'\\r\\n\\r\\n'):
                            headers += exact(connection, 1)
                        key = [line.split(b':', 1)[1].strip() for line in headers.split(b'\\r\\n') if line.lower().startswith(b'sec-websocket-key:')][0]
                        accept = base64.b64encode(hashlib.sha1(key + b'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest())
                        connection.sendall(b'HTTP/1.1 101 Switching Protocols\\r\\nUpgrade: websocket\\r\\nConnection: Upgrade\\r\\nSec-WebSocket-Accept: ' + accept + b'\\r\\n\\r\\n')
                        methods = []
                        while True:
                            header = exact(connection, 2)
                            length = header[1] & 127
                            if length == 126:
                                length = struct.unpack('!H', exact(connection, 2))[0]
                            elif length == 127:
                                length = struct.unpack('!Q', exact(connection, 8))[0]
                            assert header[1] & 128
                            mask = exact(connection, 4)
                            raw = exact(connection, length)
                            if header[0] & 15 == 8:
                                return
                            request = json.loads(bytes(value ^ mask[index % 4] for index, value in enumerate(raw)))
                            methods.append(request['method'])
                            with open(root + '/requests.json', 'w') as stream:
                                json.dump({'methods': methods, 'suspensionSeen': os.path.exists(root + '/suspended')}, stream)
                            if 'id' not in request:
                                continue
                            result = {'thread': {'id': '00000000-0000-4000-8000-000000000001'}} if request['method'] == 'thread/start' else {}
                            # A test steers one answer with params.fixture: refuse it,
                            # refuse it with a body too large to read, or never answer.
                            steer = (request.get('params') or {}).get('fixture')
                            if steer == 'silent':
                                continue
                            if steer in ('refuse', 'large-refuse'):
                                message = 'x' * 300000 if steer == 'large-refuse' else 'refused'
                                body = json.dumps({'id': request['id'], 'error': {'code': -32600, 'message': message}}).encode()
                                connection.sendall((bytes([129, 127]) + struct.pack('!Q', len(body)) if len(body) > 125 else bytes([129, len(body)])) + body)
                                continue
                            if request['method'] == 'fixture/emit':
                                # Server frames a test chooses, sent before the answer.
                                for frame in request['params']['frames']:
                                    data = json.dumps(frame).encode()
                                    connection.sendall((bytes([129, 127]) + struct.pack('!Q', len(data)) if len(data) > 125 else bytes([129, len(data)])) + data)
                            if os.getenv('RAFU_TEST_RPC_OVERSIZE'):
                                connection.sendall(bytes([129, 127]) + struct.pack('!Q', 262145))
                                continue
                            if request['method'] == 'fixture/large':
                                result = {'padding': 'x' * 524288}
                            if request['method'] == 'fixture/silent':
                                continue
                            if request['method'] == 'fixture/notify':
                                # A command-output notification, as the server sends it after a
                                # tool call. `size` counts the UTF-8 bytes of the output string.
                                params = request['params']
                                size = params['size']
                                if params['kind'] == 'mixed':
                                    unit = '\\x1b[31m\\u00e9\\U0001F600\\x00\\t"\\\\\\n'
                                    count = size // len(unit.encode())
                                    output = unit * count + 'x' * (size - count * len(unit.encode()))
                                else:
                                    output = 'x' * size
                                note = json.dumps({'method': 'item/completed', 'params': {'threadId': params['threadId'], 'item': {'type': 'commandExecution', 'aggregatedOutput': output}}}, ensure_ascii=False).encode()
                                connection.sendall(bytes([129, 127]) + struct.pack('!Q', len(note)) + note)
                            identifier = request['id'] + 99 if os.getenv('RAFU_TEST_PROXY_LARGE') == 'unknown' else request['id']
                            body = json.dumps({'id': identifier, 'result': result}).encode()
                            connection.sendall((bytes([129, 127]) + struct.pack('!Q', len(body)) if len(body) > 125 else bytes([129, len(body)])) + body)
                    while True:
                        connection, _ = server.accept()
                        try:
                            serve(connection)
                        except EOFError:
                            pass
                        finally:
                            connection.close()
                elif sys.argv[1] == 'queue':
                    record('queue.json')
                else:
                    record('terminal.json')
                    sys.exit(23)
                """
            try Data(source.utf8).write(to: executable)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: executable.path)
        }

        func bindSocket() throws -> Int32 {
            let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            #expect(descriptor >= 0)
            var address = try LauncherSocketAddress.make(
                path: root.appendingPathComponent("socket").path)
            let result = withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            #expect(result == 0)
            return descriptor
        }

        func read(_ name: String) throws -> [String: Any] {
            try #require(
                JSONSerialization.jsonObject(
                    with: Data(contentsOf: root.appendingPathComponent(name))) as? [String: Any]
            )
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }
}
