import Darwin
import Foundation
import Synchronization
import Testing

@testable import RafuCore

/// The Codex answer path: a fake app-server and a fake TUI talk through the real
/// proxy, and the test answers a request the way the app would.
@Suite(.serialized)
struct CanvasCodexApprovalTests {
    // MARK: Fixtures

    /// Lines a child process prints, each one JSON. A test waits for a line
    /// with a bounded wait on a signal, never on a fixed sleep.
    private final class Lines: Sendable {
        private let lines = Mutex<[String]>([])
        private let cursor = Mutex(0)
        private let signal = DispatchSemaphore(value: 0)

        init(_ handle: FileHandle) {
            Thread.detachNewThread { [self] in
                var buffer = Data()
                while true {
                    let chunk = handle.availableData
                    if chunk.isEmpty {
                        signal.signal()
                        return
                    }
                    buffer.append(chunk)
                    while let newline = buffer.firstIndex(of: 10) {
                        let line = String(decoding: buffer[..<newline], as: UTF8.self)
                        buffer.removeSubrange(...newline)
                        lines.withLock { $0.append(line) }
                        signal.signal()
                    }
                }
            }
        }

        /// Every line up to and including the first one that `matches`, or nil
        /// after ten seconds. Lines before the match are consumed.
        func collect(until matches: ([String: Any]) -> Bool) -> [[String: Any]]? {
            let deadline = DispatchTime.now() + 10
            while true {
                let found = lines.withLock { lines -> [[String: Any]]? in
                    let start = cursor.withLock { $0 }
                    var taken: [[String: Any]] = []
                    for index in start..<lines.count {
                        let object =
                            (try? JSONSerialization.jsonObject(with: Data(lines[index].utf8)))
                            as? [String: Any] ?? [:]
                        taken.append(object)
                        if matches(object) {
                            cursor.withLock { $0 = index + 1 }
                            return taken
                        }
                    }
                    return nil
                }
                if let found { return found }
                if signal.wait(timeout: deadline) == .timedOut { return nil }
            }
        }

        func next(where matches: ([String: Any]) -> Bool) -> [String: Any]? {
            collect(until: matches)?.last
        }
    }

    private static let serverScript = #"""
        import base64, hashlib, json, socket, struct, sys, threading
        lock = threading.Lock()
        def emit(value):
            with lock:
                sys.stdout.write(json.dumps(value) + '\n')
                sys.stdout.flush()
        def exact(c, count):
            data = b''
            while len(data) < count:
                chunk = c.recv(count - len(data))
                if not chunk: raise EOFError()
                data += chunk
            return data
        def send(c, value):
            data = json.dumps(value).encode()
            if len(data) < 126: head = bytes([129, len(data)])
            elif len(data) < 65536: head = bytes([129, 126]) + struct.pack('!H', len(data))
            else: head = bytes([129, 127]) + struct.pack('!Q', len(data))
            c.sendall(head + data)
        def serve(c, number):
            headers = b''
            while not headers.endswith(b'\r\n\r\n'): headers += exact(c, 1)
            key = [l.split(b':', 1)[1].strip() for l in headers.split(b'\r\n') if l.lower().startswith(b'sec-websocket-key:')][0]
            accept = base64.b64encode(hashlib.sha1(key + b'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest())
            c.sendall(b'HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ' + accept + b'\r\n\r\n')
            assembled = b''
            while True:
                header = exact(c, 2)
                fin, opcode, masked = header[0] & 128 != 0, header[0] & 15, header[1] & 128 != 0
                length = header[1] & 127
                if length == 126: length = struct.unpack('!H', exact(c, 2))[0]
                elif length == 127: length = struct.unpack('!Q', exact(c, 8))[0]
                mask = exact(c, 4) if masked else bytes(4)
                raw = exact(c, length)
                if opcode == 8: return
                data = bytes(v ^ mask[i % 4] for i, v in enumerate(raw))
                emit({'connection': number, 'frame': True, 'opcode': opcode, 'fin': fin, 'masked': masked})
                assembled += data
                if not fin: continue
                message = json.loads(assembled)
                assembled = b''
                emit({'connection': number, 'message': message, 'masked': masked})
                if 'method' in message and 'id' in message:
                    if message['method'] == 'fixture/send':
                        for frame in message['params']['frames']: send(c, frame)
                    send(c, {'id': message['id'], 'result': message['params'].get('fixtureResult', {})})
        server = socket.socket(socket.AF_UNIX)
        server.bind(sys.argv[1])
        server.listen(8)
        emit({'ready': True})
        count = 0
        while True:
            connection, _ = server.accept()
            count += 1
            def run(connection=connection, number=count):
                try: serve(connection, number)
                except EOFError: pass
                finally: connection.close()
            threading.Thread(target=run, daemon=True).start()
        """#

    private static let clientScript = #"""
        import json, os, socket, struct, sys, threading, time
        lock = threading.Lock()
        def emit(value):
            with lock:
                sys.stdout.write(json.dumps(value) + '\n')
                sys.stdout.flush()
        def exact(c, count):
            data = b''
            while len(data) < count:
                chunk = c.recv(count - len(data))
                if not chunk: raise EOFError()
                data += chunk
            return data
        c = socket.socket(socket.AF_UNIX)
        c.settimeout(20)
        c.connect(sys.argv[1])
        c.sendall(b'GET / HTTP/1.1\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: AAAAAAAAAAAAAAAAAAAAAA==\r\nSec-WebSocket-Version: 13\r\n\r\n')
        header = b''
        while not header.endswith(b'\r\n\r\n'): header += exact(c, 1)
        assert header.startswith(b'HTTP/1.1 101 '), header
        emit({'connected': True})
        def listen():
            try:
                while True:
                    head = exact(c, 2)
                    length = head[1] & 127
                    if length == 126: length = struct.unpack('!H', exact(c, 2))[0]
                    elif length == 127: length = struct.unpack('!Q', exact(c, 8))[0]
                    emit({'received': json.loads(exact(c, length))})
            except Exception:
                emit({'listenerEnded': True})
        threading.Thread(target=listen, daemon=True).start()
        def frame(text, fin, opcode):
            data = text.encode()
            first = (128 if fin else 0) | opcode
            if len(data) < 126: head = bytes([first, 128 | len(data)])
            elif len(data) < 65536: head = bytes([first, 128 | 126]) + struct.pack('!H', len(data))
            else: head = bytes([first, 128 | 127]) + struct.pack('!Q', len(data))
            mask = bytes([1, 2, 3, 4])
            return head + mask + bytes(v ^ mask[i % 4] for i, v in enumerate(data))
        for line in sys.stdin:
            command = json.loads(line)
            if command['cmd'] == 'send':
                c.sendall(frame(json.dumps(command['message']), True, 1))
            elif command['cmd'] == 'fragment':
                c.sendall(frame(command['text'], command['fin'], command['opcode']))
            elif command['cmd'] == 'close':
                break
        c.close()
        # The listener thread writes to stdout when the socket ends. If Python
        # shuts down while it writes, Python aborts with a fatal error and
        # macOS shows a crash dialog. Take the output lock, so no line is half
        # written, and exit with no interpreter shutdown.
        with lock:
            os._exit(0)
        """#

    /// One fake TUI process.
    private final class TUI: Sendable {
        private let process: Process
        private let input: FileHandle
        private let output: Lines
        private let nextID = Mutex(1_000)

        init(socket: String, script: URL) throws {
            process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = [script.path, socket]
            let stdin = Pipe()
            let stdout = Pipe()
            process.standardInput = stdin
            process.standardOutput = stdout
            input = stdin.fileHandleForWriting
            output = Lines(stdout.fileHandleForReading)
            try process.run()
            #expect(output.next { $0["connected"] != nil } != nil)
        }

        private func write(_ object: [String: Any]) {
            let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
            try? input.write(contentsOf: data + Data("\n".utf8))
        }

        /// A request that has the server send `frames` to this TUI, then answer.
        func serverSends(_ frames: [[String: Any]]) {
            let id = nextID.withLock { value -> Int in
                value += 1
                return value
            }
            write([
                "cmd": "send",
                "message": ["id": id, "method": "fixture/send", "params": ["frames": frames]],
            ])
        }

        func send(_ message: [String: Any]) { write(["cmd": "send", "message": message]) }

        func fragment(_ text: String, fin: Bool, opcode: Int) {
            write(["cmd": "fragment", "text": text, "fin": fin, "opcode": opcode])
        }

        /// A request the server answers at once. Its answer proves that every
        /// frame sent before it passed through the proxy.
        func barrier() -> Bool {
            let id = nextID.withLock { value -> Int in
                value += 1
                return value
            }
            send(["id": id, "method": "fixture/echo", "params": [:]])
            return output.next { ($0["received"] as? [String: Any])?["id"] as? Int == id } != nil
        }

        func received(where matches: ([String: Any]) -> Bool) -> [String: Any]? {
            output.next { ($0["received"] as? [String: Any]).map(matches) ?? false }?["received"]
                as? [String: Any]
        }

        func close() {
            write(["cmd": "close"])
            process.waitUntilExit()
        }
    }

    /// What the proxy told the supervisor, or a test standing in for it.
    private final class Hooks: Sendable {
        let requests = Mutex<[CanvasAgentRequest]>([])
        let cleared = Mutex<[UUID]>([])
        /// The shape lines the proxy handed over to record.
        let shapes = Mutex<[String]>([])
        private let requestSignal = DispatchSemaphore(value: 0)
        private let clearSignal = DispatchSemaphore(value: 0)

        var approvals: CanvasCodexProxy.Approvals {
            CanvasCodexProxy.Approvals(
                request: { [self] request in
                    requests.withLock { $0.append(request) }
                    requestSignal.signal()
                },
                clear: { [self] key in
                    cleared.withLock { $0.append(key) }
                    clearSignal.signal()
                },
                recordShape: { [self] shape in shapes.withLock { $0.append(shape) } })
        }

        private let requestsRead = Mutex(0)
        private let clearsRead = Mutex(0)

        /// The next request in arrival order. Each signal stands for one
        /// append, so the n-th wait returns the n-th request even when
        /// several arrive before the test reads them.
        func awaitRequest() -> CanvasAgentRequest? {
            guard requestSignal.wait(timeout: .now() + 10) == .success else { return nil }
            let index = requestsRead.withLock { read in
                defer { read += 1 }
                return read
            }
            return requests.withLock { $0.indices.contains(index) ? $0[index] : nil }
        }

        /// The next cleared key in arrival order.
        func awaitClear() -> UUID? {
            guard clearSignal.wait(timeout: .now() + 10) == .success else { return nil }
            let index = clearsRead.withLock { read in
                defer { read += 1 }
                return read
            }
            return cleared.withLock { $0.indices.contains(index) ? $0[index] : nil }
        }
    }

    private final class SuspensionLog: Sendable {
        let reasons = Mutex<[CanvasCodexProxy.SuspensionReason]>([])
    }

    /// The fake server, the proxy in front of it, and the scripts.
    private final class Harness {
        let root: URL
        let thread = UUID().uuidString
        let server = Process()
        let serverLines: Lines
        let hooks = Hooks()
        let suspensions = SuspensionLog()
        let clientScript: URL
        private(set) var proxy: CanvasCodexProxy!
        var frontend: String { root.appendingPathComponent("terminal").path }

        init(supervisor: CanvasCodexApprovalSupervisor? = nil) throws {
            // A write to a fake TUI that already ended must fail, not end the test run.
            signal(SIGPIPE, SIG_IGN)
            root = URL(fileURLWithPath: "/tmp/rafu-cdx-\(UUID().uuidString)")
            try FileManager.default.createDirectory(
                at: root, withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
            let serverScript = root.appendingPathComponent("server.py")
            clientScript = root.appendingPathComponent("client.py")
            try Data(CanvasCodexApprovalTests.serverScript.utf8).write(to: serverScript)
            try Data(CanvasCodexApprovalTests.clientScript.utf8).write(to: clientScript)
            let backend = root.appendingPathComponent("socket").path
            server.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            server.arguments = [serverScript.path, backend]
            let stdout = Pipe()
            server.standardOutput = stdout
            try server.run()
            serverLines = Lines(stdout.fileHandleForReading)
            #expect(serverLines.next { $0["ready"] != nil } != nil)
            proxy = try CanvasCodexProxy(
                frontend: frontend, backend: "unix://" + backend, threadID: thread,
                approvals: supervisor?.hooks ?? hooks.approvals,
                suspend: { [log = suspensions] reason, _ in
                    log.reasons.withLock { $0.append(reason) }
                })
            supervisor?.attach(proxy)
        }

        func tui() throws -> TUI { try TUI(socket: frontend, script: clientScript) }

        func tearDown() {
            proxy.stop()
            server.terminate()
            server.waitUntilExit()
            try? FileManager.default.removeItem(at: root)
        }

        func approvalFrame(
            id: Any, method: String = "item/commandExecution/requestApproval",
            params: [String: Any] = ["command": "echo hi", "cwd": "/work"], thread: String? = nil
        ) -> [String: Any] {
            var all = params
            all["threadId"] = thread ?? self.thread
            all["turnId"] = "turn-1"
            all["itemId"] = params["itemId"] ?? "item-1"
            return ["id": id, "method": method, "params": all]
        }

        /// The messages the server received in order, up to the next echo.
        func serverMessages(upToEcho tui: TUI) -> [[String: Any]] {
            guard tui.barrier() else { return [] }
            let lines =
                serverLines.collect {
                    ($0["message"] as? [String: Any])?["method"] as? String == "fixture/echo"
                } ?? []
            return lines.compactMap { $0["message"] as? [String: Any] }
        }
    }

    private static func jsonText(_ value: Any?) -> String {
        guard let value,
            let data = try? JSONSerialization.data(
                withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys])
        else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    private static func isAnswer(_ message: [String: Any]) -> Bool {
        message["method"] == nil && message["result"] != nil
    }

    // MARK: Tests

    @Test(arguments: ["41", "\"req-7/a\""])
    func aRequestOpensAndAnInjectedAcceptReachesTheServerWithTheOriginalID(raw: String) throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        let id = try JSONSerialization.jsonObject(
            with: Data(raw.utf8), options: [.fragmentsAllowed])
        tui.serverSends([harness.approvalFrame(id: id)])
        let request = try #require(harness.hooks.awaitRequest())
        #expect(request.kind == .command)
        #expect(request.command == "echo hi")
        // The TUI still gets its own prompt, unchanged.
        let seen = try #require(
            tui.received { $0["method"] as? String == "item/commandExecution/requestApproval" })
        #expect(Self.jsonText(seen["id"]) == Self.jsonText(id))

        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .sent)
        // A second inject finds nothing, so only one frame ever goes up.
        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .unknown)
        let messages = harness.serverMessages(upToEcho: tui)
        let answers = messages.filter(Self.isAnswer)
        #expect(answers.count == 1)
        let answer = try #require(answers.first)
        #expect(Self.jsonText(answer["id"]) == Self.jsonText(id))
        #expect(Self.jsonText(answer["result"]) == #"{"decision":"accept"}"#)
    }

    @Test func theAnswerFrameIsMasked() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([harness.approvalFrame(id: 9)])
        let request = try #require(harness.hooks.awaitRequest())
        #expect(harness.proxy.inject(key: request.key, decision: .decline) == .sent)
        #expect(tui.barrier())
        let line = try #require(
            harness.serverLines.next {
                ($0["message"] as? [String: Any]).map(Self.isAnswer) ?? false
            })
        #expect(line["masked"] as? Bool == true)
    }

    @Test func refusesUnknownKeysAndDecisionsThatDoNotFit() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        #expect(harness.proxy.inject(key: UUID(), decision: .accept) == .unknown)
        tui.serverSends([harness.approvalFrame(id: 3)])
        let request = try #require(harness.hooks.awaitRequest())
        // Not valid for a command: nothing is sent and the request stays open.
        #expect(harness.proxy.inject(key: request.key, decision: .answers(["q": "a"])) == .refused)
        #expect(
            harness.proxy.inject(key: request.key, decision: .acceptForSession) == .sent)
        let answers = harness.serverMessages(upToEcho: tui).filter(Self.isAnswer)
        #expect(answers.count == 1)
        #expect(Self.jsonText(answers.first?["result"]) == #"{"decision":"acceptForSession"}"#)
    }

    @Test func aHumanCheckpointAcceptsOnlyAcceptDeclineAndCancel() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([
            harness.approvalFrame(
                id: 4, params: ["command": "ls", "cwd": "/work", "kind": "humanCommand"])
        ])
        let request = try #require(harness.hooks.awaitRequest())
        #expect(harness.proxy.inject(key: request.key, decision: .acceptForSession) == .refused)
        #expect(harness.proxy.inject(key: request.key, decision: .cancel) == .sent)
    }

    @Test func aRequestOnlyTheTerminalCanAnswerIsNeverInjected() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        // A bell character changes the text, so what the user reads would differ.
        tui.serverSends([
            harness.approvalFrame(id: 6, params: ["command": "echo \u{07}hi", "cwd": "/work"])
        ])
        let request = try #require(harness.hooks.awaitRequest())
        #expect(request.terminalOnly)
        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .refused)
    }

    @Test func aTerminalAnswerClearsTheRequestAndLaterInjectsFindNothing() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([harness.approvalFrame(id: 5)])
        let request = try #require(harness.hooks.awaitRequest())
        tui.send(["id": 5, "result": ["decision": "decline"]])
        #expect(harness.hooks.awaitClear() == request.key)
        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .unknown)
        // The TUI's answer still went through, once.
        let answers = harness.serverMessages(upToEcho: tui).filter(Self.isAnswer)
        #expect(answers.count == 1)
        #expect(Self.jsonText(answers.first?["result"]) == #"{"decision":"decline"}"#)
    }

    @Test func aResolvedNotificationClearsTheRequestAndStillReachesTheTerminal() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([harness.approvalFrame(id: 8)])
        let request = try #require(harness.hooks.awaitRequest())
        tui.serverSends([
            [
                "method": "serverRequest/resolved",
                "params": ["threadId": harness.thread, "requestId": 8],
            ]
        ])
        #expect(harness.hooks.awaitClear() == request.key)
        #expect(
            tui.received { $0["method"] as? String == "serverRequest/resolved" } != nil)
        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .unknown)
    }

    @Test func aResolvedNotificationForAnotherRequestKeepsTheEntry() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([harness.approvalFrame(id: 8)])
        let request = try #require(harness.hooks.awaitRequest())
        tui.serverSends([
            [
                "method": "serverRequest/resolved",
                "params": ["threadId": harness.thread, "requestId": 99],
            ]
        ])
        #expect(tui.received { $0["method"] as? String == "serverRequest/resolved" } != nil)
        #expect(harness.hooks.cleared.withLock { $0.isEmpty })
        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .sent)
    }

    @Test func theEndOfTheTurnClearsEveryRequest() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([harness.approvalFrame(id: 1), harness.approvalFrame(id: 2)])
        _ = try #require(harness.hooks.awaitRequest())
        _ = try #require(harness.hooks.awaitRequest())
        tui.serverSends([
            ["method": "turn/completed", "params": ["threadId": harness.thread, "turn": [:]]]
        ])
        _ = try #require(harness.hooks.awaitClear())
        _ = try #require(harness.hooks.awaitClear())
        #expect(Set(harness.hooks.cleared.withLock { $0 }).count == 2)
        let keys = harness.hooks.requests.withLock { $0.map(\.key) }
        for key in keys { #expect(harness.proxy.inject(key: key, decision: .accept) == .unknown) }
    }

    // MARK: MCP tool approval elicitation

    private static let elicitation = "mcpServer/elicitation/request"

    /// The params of a Codex tool approval. The `_meta` keys follow the Codex
    /// 0.171.0 source (`build_mcp_tool_approval_elicitation_meta`), not a
    /// live capture.
    private static func toolApprovalParams(
        mode: String = "form",
        schema: [String: Any] = ["type": "object", "properties": [String: Any]()],
        meta: Any = [
            "codex_approval_kind": "mcp_tool_call", "persist": ["session", "always"],
            "tool_name": "getJiraIssue", "tool_params": ["issueKey": "ABC-1"],
        ] as [String: Any]
    ) -> [String: Any] {
        [
            "serverName": "atlassian", "environmentId": NSNull(), "mode": mode,
            "message": "Allow the atlassian MCP server to run tool \"getJiraIssue\"?",
            "requestedSchema": schema, "_meta": meta,
        ]
    }

    @Test(arguments: [
        (CanvasAgentRequestDecision.accept, #"{"action":"accept","content":null}"#),
        (CanvasAgentRequestDecision.decline, #"{"action":"decline"}"#),
        (
            CanvasAgentRequestDecision.cancel,
            #"{"_meta":{"codex_approval_cancellation_reason":"user"},"action":"cancel","content":null}"#
        ),
    ])
    func aToolApprovalOpensAndAnInjectedAnswerReachesTheServer(
        decision: CanvasAgentRequestDecision, expected: String
    ) throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([
            harness.approvalFrame(
                id: 41, method: Self.elicitation, params: Self.toolApprovalParams())
        ])
        let request = try #require(harness.hooks.awaitRequest())
        #expect(request.kind == .toolCall)
        #expect(!request.terminalOnly)
        #expect(request.reason == "atlassian: getJiraIssue\nmcp__atlassian__getJiraIssue")
        // The TUI still gets its own prompt.
        #expect(tui.received { $0["method"] as? String == Self.elicitation } != nil)
        #expect(harness.proxy.inject(key: request.key, decision: decision) == .sent)
        let answers = harness.serverMessages(upToEcho: tui).filter(Self.isAnswer)
        #expect(answers.count == 1)
        #expect(Self.jsonText(answers.first?["id"]) == "41")
        #expect(Self.jsonText(answers.first?["result"]) == expected)
    }

    @Test func aSessionAnswerToAToolApprovalIsRefusedAndTheEntryStays() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([
            harness.approvalFrame(
                id: 42, method: Self.elicitation, params: Self.toolApprovalParams())
        ])
        let request = try #require(harness.hooks.awaitRequest())
        #expect(harness.proxy.inject(key: request.key, decision: .acceptForSession) == .refused)
        #expect(harness.proxy.inject(key: request.key, decision: .answers([:])) == .refused)
        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .sent)
    }

    @Test func otherElicitationsAreForwardedAndAnnouncedAsTerminalOnlyNotices() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        let form = Self.toolApprovalParams(
            schema: [
                "type": "object", "properties": ["email": ["type": "string"]],
                "required": ["email"],
            ], meta: NSNull())
        var url = Self.toolApprovalParams(mode: "url")
        url["url"] = "https://example.com"
        url["elicitationId"] = "e1"
        url["message"] = "Sign in"
        tui.serverSends([
            harness.approvalFrame(id: 43, method: Self.elicitation, params: form),
            harness.approvalFrame(id: 44, method: Self.elicitation, params: url),
        ])
        // The TUI still gets both, unchanged.
        #expect(tui.received { Self.jsonText($0["id"]) == "43" } != nil)
        #expect(tui.received { Self.jsonText($0["id"]) == "44" } != nil)
        let formNotice = try #require(harness.hooks.awaitRequest())
        let linkNotice = try #require(harness.hooks.awaitRequest())
        #expect(formNotice.kind == .notice && formNotice.terminalOnly)
        #expect(linkNotice.kind == .notice && linkNotice.text == "Sign in")
        // The terminal answers a notice; Rafu never sends a verdict for it.
        #expect(harness.proxy.inject(key: formNotice.key, decision: .accept) == .refused)
        #expect(harness.proxy.inject(key: linkNotice.key, decision: .cancel) == .refused)
        // Each one has its shape recorded: key names and types only.
        let shapes = harness.hooks.shapes.withLock { $0 }
        #expect(shapes.count == 2)
        #expect(shapes.allSatisfy { $0.hasPrefix(Self.elicitation + " ") })
        #expect(shapes.allSatisfy { !$0.contains("example.com") && !$0.contains("Sign in") })
        // The terminal answering clears the notice.
        tui.send(["id": 43, "result": ["action": "cancel"]])
        #expect(harness.hooks.awaitClear() == formNotice.key)
    }

    @Test func aToolApprovalWithAnUnknownKeyIsAnnouncedTerminalOnlyAndItsShapeRecorded() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        let meta: [String: Any] = [
            "codex_approval_kind": "mcp_tool_call", "tool_name": "getJiraIssue",
            "tool_params": ["issueKey": "ABC-1"], "codex_new_key": "SECRET-VALUE",
        ]
        tui.serverSends([
            harness.approvalFrame(
                id: 48, method: Self.elicitation, params: Self.toolApprovalParams(meta: meta))
        ])
        let request = try #require(harness.hooks.awaitRequest())
        #expect(request.kind == .toolCall && request.terminalOnly)
        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .refused)
        let shapes = harness.hooks.shapes.withLock { $0 }
        #expect(shapes.count == 1)
        #expect(shapes.first?.contains("codex_new_key:string") == true)
        #expect(shapes.first?.contains("SECRET-VALUE") == false)
        #expect(shapes.first?.contains("issueKey") == false)
    }

    @Test func aToolApprovalOfAConnectorAnswersWithEveryRememberKindOnlyUnderAPolicy() throws {
        let request = try #require(
            CanvasAgentRequest.parse(
                method: Self.elicitation,
                params: Self.toolApprovalParams(meta: [
                    "codex_approval_kind": "mcp_tool_call", "persist": ["session", "always"],
                    "tool_name": "google_calendar_create_event",
                    "tool_annotations": ["openWorldHint": true], "source": "connector",
                    "link_id": "link_1", "link_is_implicit": false,
                    "tool_params": ["summary": "test"],
                ])))
        #expect(!request.terminalOnly)
        // Off: no remember answer is written, whatever the caller asks.
        #expect(
            CanvasCodexProxy.answerFrame(
                rpcID: "5", request: request, decision: .acceptAndRemember(.session),
                permissions: nil) == nil)
        for (kind, text) in [
            (CanvasAgentRequest.PersistChoice.Kind.session, "session"), (.always, "always"),
        ] {
            let frame = try #require(
                CanvasCodexProxy.answerFrame(
                    rpcID: "5", request: request, decision: .acceptAndRemember(kind),
                    permissions: nil, policy: .all))
            let result = try Self.result(ofMaskedFrame: frame)
            #expect(
                Self.jsonText(result)
                    == #"{"_meta":{"persist":"\#(text)"},"action":"accept","content":null}"#)
        }
    }

    @Test func aCommandPrefixIsRememberedOnlyUnderAPolicyAndWithTheShownWords() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([
            harness.approvalFrame(
                id: 49,
                params: [
                    "command": "touch y.txt", "cwd": "/work",
                    "proposedExecpolicyAmendment": ["touch", "y.txt"],
                ])
        ])
        let request = try #require(harness.hooks.awaitRequest())
        #expect(request.persistChoices.map(\.kind) == [.rule])
        // Through the live path the policy is off: refused, and the entry stays.
        #expect(
            harness.proxy.inject(key: request.key, decision: .acceptAndRemember(.rule))
                == .refused)
        // The frame itself, under a policy, carries the exact amendment.
        let frame = try #require(
            CanvasCodexProxy.answerFrame(
                rpcID: "49", request: request, decision: .acceptAndRemember(.rule),
                permissions: nil, execpolicyAmendment: ["touch", "y.txt"], policy: .all))
        let result = try Self.result(ofMaskedFrame: frame)
        #expect(
            Self.jsonText(result)
                == #"{"decision":{"acceptWithExecpolicyAmendment":{"execpolicy_amendment":["touch","y.txt"]}}}"#
        )
        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .sent)
    }

    @Test func aNetworkApprovalIsAnnouncedWithItsTargetAndAnswersAcceptOrDecline() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        let params: [String: Any] = [
            "command": "curl https://example.com", "cwd": "/work",
            "networkApprovalContext": ["host": "example.com", "protocol": "https"],
        ]
        tui.serverSends([
            harness.approvalFrame(id: 50, params: params),
            harness.approvalFrame(id: 51, params: params),
        ])
        let accepted = try #require(harness.hooks.awaitRequest())
        let declined = try #require(harness.hooks.awaitRequest())
        #expect(accepted.permissions == ["Network: https example.com"])
        #expect(!accepted.terminalOnly)
        #expect(
            harness.proxy.inject(key: accepted.key, decision: .acceptForSession) == .refused)
        #expect(harness.proxy.inject(key: accepted.key, decision: .accept) == .sent)
        #expect(harness.proxy.inject(key: declined.key, decision: .decline) == .sent)
        let answers = harness.serverMessages(upToEcho: tui).filter(Self.isAnswer)
        let byID = Dictionary(
            uniqueKeysWithValues: answers.map {
                (Self.jsonText($0["id"]), Self.jsonText($0["result"]))
            })
        #expect(byID["50"] == #"{"decision":"accept"}"#)
        #expect(byID["51"] == #"{"decision":"decline"}"#)
    }

    @Test func anOlderApprovalNamesItsThreadByConversationIdAndIsAnnouncedAsANotice() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([
            [
                "id": 52, "method": "execCommandApproval",
                "params": [
                    "conversationId": harness.thread, "callId": "c", "command": ["ls"],
                    "cwd": "/work", "parsedCmd": [Any](),
                ],
            ],
            [
                "id": 53, "method": "applyPatchApproval",
                "params": ["conversationId": "another", "callId": "c", "fileChanges": [:]],
            ],
        ])
        let notice = try #require(harness.hooks.awaitRequest())
        #expect(notice.kind == .notice && notice.terminalOnly)
        #expect(tui.barrier())
        // The request of another conversation is not announced.
        #expect(harness.hooks.requests.withLock { $0.count } == 1)
        #expect(harness.hooks.shapes.withLock { $0.count } == 1)
    }

    @Test func anUnknownServerRequestForTheThreadIsAnnouncedAsANoticeWithItsShape() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([
            ["id": 54, "method": "item/other/request", "params": ["threadId": harness.thread]]
        ])
        let notice = try #require(harness.hooks.awaitRequest())
        #expect(notice.kind == .notice && notice.terminalOnly)
        #expect(
            notice.reason == "Codex sent a request named request. Open the terminal to answer.")
        #expect(
            harness.hooks.shapes.withLock { $0 }.first?.hasPrefix("item/other/request ") == true)
        // The TUI still gets it, and a resolved notice clears the row.
        #expect(tui.received { Self.jsonText($0["id"]) == "54" } != nil)
        tui.serverSends([
            [
                "method": "serverRequest/resolved",
                "params": ["threadId": harness.thread, "requestId": 54],
            ]
        ])
        #expect(harness.hooks.awaitClear() == notice.key)
    }

    /// The `result` object of a masked answer frame from `answerFrame`.
    private static func result(ofMaskedFrame frame: Data) throws -> [String: Any] {
        var offset = 2
        switch frame[1] & 0x7F {
        case 126: offset = 4
        case 127: offset = 10
        default: break
        }
        let mask = Array(frame[offset..<offset + 4])
        let payload = Data(
            frame[(offset + 4)...].enumerated().map { $0.element ^ mask[$0.offset % 4] })
        let object = try #require(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        return try #require(object["result"] as? [String: Any])
    }

    @Test func aToolApprovalForAnotherThreadIsNotAnnounced() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([
            harness.approvalFrame(
                id: 45, method: Self.elicitation, params: Self.toolApprovalParams(),
                thread: "another")
        ])
        #expect(tui.received { Self.jsonText($0["id"]) == "45" } != nil)
        #expect(tui.barrier())
        #expect(harness.hooks.requests.withLock { $0.isEmpty })
    }

    @Test func aResolvedNotificationClearsAToolApproval() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([
            harness.approvalFrame(
                id: 46, method: Self.elicitation, params: Self.toolApprovalParams())
        ])
        let request = try #require(harness.hooks.awaitRequest())
        tui.serverSends([
            [
                "method": "serverRequest/resolved",
                "params": ["threadId": harness.thread, "requestId": 46],
            ]
        ])
        #expect(harness.hooks.awaitClear() == request.key)
        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .unknown)
    }

    @Test func aTerminalAnswerClearsAToolApproval() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([
            harness.approvalFrame(
                id: 47, method: Self.elicitation, params: Self.toolApprovalParams())
        ])
        let request = try #require(harness.hooks.awaitRequest())
        tui.send(["id": 47, "result": ["action": "decline"]])
        #expect(harness.hooks.awaitClear() == request.key)
        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .unknown)
    }

    private static func patchFrame(
        _ harness: Harness, item: String, diff: String = "@@ -1 +1 @@\n-a\n+b",
        kind: [String: Any] = ["type": "update", "move_path": NSNull()]
    ) -> [String: Any] {
        [
            "method": "item/fileChange/patchUpdated",
            "params": [
                "threadId": harness.thread, "turnId": "turn-1", "itemId": item,
                "changes": [["path": "/work/a.swift", "diff": diff, "kind": kind]],
            ],
        ]
    }

    @Test func patchUpdatedFillsTheFileChangeRequest() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([
            Self.patchFrame(harness, item: "i1"),
            harness.approvalFrame(
                id: 81, method: "item/fileChange/requestApproval",
                params: ["itemId": "i1", "reason": "edit"]),
        ])
        let request = try #require(harness.hooks.awaitRequest())
        #expect(request.kind == .fileChange)
        #expect(!request.terminalOnly)
        #expect(request.fileChanges.count == 1)
        #expect(request.fileChanges.first?.path == "/work/a.swift")
        #expect(request.fileChanges.first?.kind == .edit)
        #expect(request.fileChanges.first?.body == "@@ -1 +1 @@\n-a\n+b")
        #expect(request.fileChanges.first?.isDiff == true)
        // The session allow stays off for files.
        #expect(!request.options.contains { $0.decision == .acceptForSession })
        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .sent)
        let answers = harness.serverMessages(upToEcho: tui).filter(Self.isAnswer)
        #expect(answers.map { Self.jsonText($0["result"]) } == [#"{"decision":"accept"}"#])
    }

    @Test func aFileChangeWithoutAPatchStaysTerminalOnly() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([
            // A patch for another item does not fill this request.
            Self.patchFrame(harness, item: "other"),
            harness.approvalFrame(
                id: 82, method: "item/fileChange/requestApproval", params: ["itemId": "i1"]),
            // A patch of a shape Rafu does not know forgets the item.
            Self.patchFrame(harness, item: "i2"),
            Self.patchFrame(harness, item: "i2", kind: ["type": "rename"]),
            harness.approvalFrame(
                id: 83, method: "item/fileChange/requestApproval", params: ["itemId": "i2"]),
        ])
        let first = try #require(harness.hooks.awaitRequest())
        let second = try #require(harness.hooks.awaitRequest())
        #expect(first.terminalOnly)
        #expect(second.terminalOnly)
        #expect(harness.proxy.inject(key: first.key, decision: .accept) == .refused)
    }

    @Test func thePatchCacheClearsWhenTheTurnEnds() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([
            Self.patchFrame(harness, item: "i1"),
            ["method": "turn/completed", "params": ["threadId": harness.thread, "turn": [:]]],
            harness.approvalFrame(
                id: 84, method: "item/fileChange/requestApproval", params: ["itemId": "i1"]),
        ])
        let request = try #require(harness.hooks.awaitRequest())
        #expect(request.terminalOnly)
    }

    @Test func thePatchCacheKeepsAtMostEightItems() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        var frames = (1...9).map { Self.patchFrame(harness, item: "i\($0)") }
        frames.append(
            harness.approvalFrame(
                id: 85, method: "item/fileChange/requestApproval", params: ["itemId": "i1"]))
        frames.append(
            harness.approvalFrame(
                id: 86, method: "item/fileChange/requestApproval", params: ["itemId": "i2"]))
        tui.serverSends(frames)
        let oldest = try #require(harness.hooks.awaitRequest())
        let newer = try #require(harness.hooks.awaitRequest())
        #expect(oldest.terminalOnly)
        #expect(!newer.terminalOnly)
    }

    @Test func theTableHoldsEightAndEverythingStillReachesTheTerminal() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends((1...9).map { harness.approvalFrame(id: $0) })
        for _ in 1...8 { _ = try #require(harness.hooks.awaitRequest()) }
        // The ninth is not announced, but the TUI got it and can answer it.
        #expect(tui.received { ($0["id"] as? Int) == 9 && $0["method"] != nil } != nil)
        // The barrier's answer comes after all nine frames, so the proxy is done with them.
        #expect(tui.barrier())
        #expect(harness.hooks.requests.withLock { $0.count } == 8)
        // Answering one frees a place for the next.
        tui.send(["id": 1, "result": ["decision": "accept"]])
        _ = try #require(harness.hooks.awaitClear())
        tui.serverSends([harness.approvalFrame(id: 10)])
        let tenth = try #require(harness.hooks.awaitRequest())
        #expect(harness.proxy.inject(key: tenth.key, decision: .accept) == .sent)
    }

    @Test func anotherThreadAndOtherMethodsAreNotAnnounced() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        // A notification (no id) and a request that is not a prompt for the
        // user (a dynamic tool call, a token refresh) pass through unannounced.
        tui.serverSends([
            [
                "method": "item/commandExecution/requestApproval",
                "params": ["threadId": harness.thread, "command": "ls"],
            ],
            ["id": 12, "method": "item/tool/call", "params": ["threadId": harness.thread]],
            [
                "id": 14, "method": "account/chatgptAuthTokens/refresh",
                "params": ["threadId": harness.thread],
            ],
            ["method": "item/other/notification", "params": ["threadId": harness.thread]],
        ])
        #expect(tui.barrier())
        #expect(harness.hooks.requests.withLock { $0.isEmpty })
        #expect(harness.hooks.shapes.withLock { $0.isEmpty })
        // Another thread's request revokes the route and is not announced.
        tui.serverSends([harness.approvalFrame(id: 13, thread: UUID().uuidString)])
        #expect(tui.barrier())
        #expect(harness.hooks.requests.withLock { $0.isEmpty })
        #expect(harness.suspensions.reasons.withLock { $0 } == [.sessionChanged])
    }

    // MARK: Subagents and the reviewer of Codex

    /// The item in which the parent names its subagent (Codex 0.180.0).
    private static func subagentItem(
        _ child: String, in parent: String, path: String = "/root/one"
    ) -> [String: Any] {
        [
            "method": "item/started",
            "params": [
                "threadId": parent,
                "item": [
                    "type": "subAgentActivity", "id": "call_1", "kind": "started",
                    "agentThreadId": child, "agentPath": path,
                ],
            ],
        ]
    }

    private static func turnEnd(_ thread: String) -> [String: Any] {
        ["method": "turn/completed", "params": ["threadId": thread, "turn": [:]]]
    }

    /// The case the user saw: a program decides, and no server request comes.
    @Test func aReviewByCodexItselfAnnouncesNothing() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        let params: [String: Any] = ["threadId": harness.thread, "turnId": "turn-1"]
        tui.serverSends([
            ["method": "item/autoApprovalReview/started", "params": params],
            ["method": "item/autoApprovalReview/completed", "params": params],
        ])
        #expect(
            tui.received { $0["method"] as? String == "item/autoApprovalReview/started" } != nil)
        #expect(
            tui.received { $0["method"] as? String == "item/autoApprovalReview/completed" } != nil)
        #expect(tui.barrier())
        #expect(harness.hooks.requests.withLock { $0.isEmpty })
        #expect(harness.suspensions.reasons.withLock { $0.isEmpty })
    }

    @Test func aSubagentRequestIsAnnouncedWithItsNameAndAnsweredByItsID() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        let child = UUID().uuidString
        tui.serverSends([
            Self.subagentItem(child, in: harness.thread),
            harness.approvalFrame(id: 7, thread: child), harness.approvalFrame(id: 8),
        ])
        let asked = try #require(harness.hooks.awaitRequest())
        let own = try #require(harness.hooks.awaitRequest())
        #expect(asked.fromSubagent)
        #expect(asked.subagentName == "one")
        #expect(asked.command == "echo hi")
        #expect(!own.fromSubagent)
        #expect(own.subagentName == nil)
        #expect(harness.suspensions.reasons.withLock { $0.isEmpty })

        // The answer goes to the request of the subagent only.
        #expect(harness.proxy.inject(key: asked.key, decision: .accept) == .sent)
        let answers = harness.serverMessages(upToEcho: tui).filter(Self.isAnswer)
        #expect(answers.map(Self.jsonText) == [#"{"id":7,"result":{"decision":"accept"}}"#])
        #expect(harness.proxy.inject(key: own.key, decision: .decline) == .sent)
    }

    @Test func eachEndClearsOnlyTheRequestsOfItsOwnThread() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        let child = UUID().uuidString
        tui.serverSends([
            Self.subagentItem(child, in: harness.thread),
            harness.approvalFrame(id: 1, thread: child), harness.approvalFrame(id: 2),
        ])
        let first = try #require(harness.hooks.awaitRequest())
        let own = try #require(harness.hooks.awaitRequest())
        // The parent's turn ends; the subagent still waits.
        tui.serverSends([Self.turnEnd(harness.thread)])
        #expect(harness.hooks.awaitClear() == own.key)
        #expect(tui.barrier())
        #expect(harness.hooks.cleared.withLock { $0 } == [own.key])
        tui.serverSends([
            [
                "method": "serverRequest/resolved",
                "params": ["threadId": child, "requestId": 1],
            ]
        ])
        #expect(harness.hooks.awaitClear() == first.key)

        // The subagent's turn ends, then its thread; the parent still waits.
        for (index, end) in [
            Self.turnEnd(child), ["method": "thread/closed", "params": ["threadId": child]],
        ].enumerated() {
            tui.serverSends([
                harness.approvalFrame(id: 10 + index, thread: child),
                harness.approvalFrame(id: 20 + index), end,
            ])
            let asked = try #require(harness.hooks.awaitRequest())
            let kept = try #require(harness.hooks.awaitRequest())
            #expect(harness.hooks.awaitClear() == asked.key)
            #expect(harness.proxy.inject(key: kept.key, decision: .accept) == .sent)
        }
    }

    @Test func aSubagentWithNoNameOrANicknameIsAnnounced() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        let nameless = UUID().uuidString
        let named = UUID().uuidString
        tui.serverSends([
            [
                "method": "item/completed",
                "params": [
                    "threadId": harness.thread,
                    "item": [
                        "type": "collabAgentToolCall", "id": "call_2", "tool": "spawnAgent",
                        "status": "completed", "senderThreadId": harness.thread,
                        "receiverThreadIds": [nameless],
                    ],
                ],
            ],
            harness.approvalFrame(id: 1, thread: nameless),
            [
                "method": "thread/started",
                "params": [
                    "thread": [
                        "id": named, "parentThreadId": nameless, "agentNickname": "Sol",
                    ]
                ],
            ],
            harness.approvalFrame(id: 2, thread: named),
        ])
        let first = try #require(harness.hooks.awaitRequest())
        #expect(first.fromSubagent)
        #expect(first.subagentName == nil)
        // A subagent of a subagent.
        let second = try #require(harness.hooks.awaitRequest())
        #expect(second.fromSubagent)
        #expect(second.subagentName == "Sol")
        #expect(harness.suspensions.reasons.withLock { $0.isEmpty })
    }

    /// The relay knows this thread too, but its answer is not for Rafu to give.
    @Test func aThreadThatTheTerminalStartedIsNotASubagent() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        let other = UUID().uuidString
        let child = UUID().uuidString
        tui.send([
            "id": 500, "method": "thread/start",
            "params": ["fixtureResult": ["thread": ["id": other]]],
        ])
        #expect(tui.barrier())
        tui.serverSends([
            harness.approvalFrame(id: 1, thread: other), Self.subagentItem(child, in: other),
            harness.approvalFrame(id: 2, thread: child),
        ])
        #expect(tui.barrier())
        #expect(harness.hooks.requests.withLock { $0.isEmpty })
    }

    /// Two threads can use one item id. The row must never show the diff of
    /// the other one.
    @Test func aSubagentFileChangeUsesOnlyItsOwnPatch() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        let child = UUID().uuidString
        var childPatch = Self.patchFrame(harness, item: "i2", diff: "@@ -1 +1 @@\n-c\n+d")
        var params = try #require(childPatch["params"] as? [String: Any])
        params["threadId"] = child
        childPatch["params"] = params
        func change(_ id: Int, _ item: String, _ thread: String?) -> [String: Any] {
            harness.approvalFrame(
                id: id, method: "item/fileChange/requestApproval", params: ["itemId": item],
                thread: thread)
        }
        tui.serverSends([
            Self.subagentItem(child, in: harness.thread),
            Self.patchFrame(harness, item: "i1"), change(1, "i1", child),
            Self.patchFrame(harness, item: "i2"), childPatch, change(2, "i2", child),
            change(3, "i2", nil),
        ])
        let foreign = try #require(harness.hooks.awaitRequest())
        #expect(foreign.terminalOnly)
        let own = try #require(harness.hooks.awaitRequest())
        #expect(!own.terminalOnly)
        #expect(own.fileChanges.first?.body == "@@ -1 +1 @@\n-c\n+d")
        let parent = try #require(harness.hooks.awaitRequest())
        #expect(parent.fileChanges.first?.body == "@@ -1 +1 @@\n-a\n+b")
    }

    @Test func aNameInAnyOtherFormIsNoName() {
        func path(_ value: Any) -> [String: String] {
            let item: [String: Any] = [
                "type": "subAgentActivity", "agentThreadId": "t", "agentPath": value,
            ]
            return CanvasCodexProxy.subagentLabels([
                "method": "item/started", "params": ["threadId": "p", "item": item],
            ])
        }
        func nickname(_ value: Any) -> [String: String] {
            CanvasCodexProxy.subagentLabels([
                "method": "thread/started",
                "params": ["thread": ["id": "t", "agentNickname": value]],
            ])
        }
        #expect(path("/root/one") == ["t": "one"])
        #expect(path("/root/one/check_2") == ["t": "check_2"])
        let id = UUID().uuidString.lowercased()
        let long = String(repeating: "a", count: 65)
        for value: Any in [
            "", "one", "root/one", "/root", "/root/", "/root//one", "/root/one/", "/home/one",
            "/root/\(id)", "/root/\(id)/one ", "/root/7", "/root/a\u{202E}b", "/root/a<b>",
            "/root/a:b", "/root/\(long)", 7, NSNull(),
        ] {
            #expect(path(value).isEmpty)
        }
        #expect(nickname("Sol") == ["t": "Sol"])
        for value: Any in ["", " ", " Sol", "a/b", "a:b", id, long, "Sol\n", 7, NSNull()] {
            #expect(nickname(value).isEmpty)
        }
    }

    @Test func permissionAndQuestionAnswersHaveTheShapesCodexExpects() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        let profile: [String: Any] = ["network": ["enabled": true]]
        tui.serverSends([
            harness.approvalFrame(
                id: 21, method: "item/permissions/requestApproval",
                params: ["cwd": "/work", "reason": "fetch", "permissions": profile]),
            harness.approvalFrame(
                id: 22, method: "item/permissions/requestApproval",
                params: ["cwd": "/work", "reason": "fetch", "permissions": profile]),
            harness.approvalFrame(
                id: 23, method: "item/tool/requestUserInput",
                params: [
                    "questions": [
                        [
                            "id": "color", "header": "Color", "question": "Which?",
                            "isOther": false, "isSecret": false,
                            "options": [
                                ["label": "Red", "description": "warm"],
                                ["label": "Blue", "description": "cool"],
                            ],
                        ]
                    ]
                ]),
            harness.approvalFrame(
                id: 24, method: "item/fileChange/requestApproval", params: ["reason": "edit"]),
        ])
        let accept = try #require(harness.hooks.awaitRequest())
        let decline = try #require(harness.hooks.awaitRequest())
        let question = try #require(harness.hooks.awaitRequest())
        let change = try #require(harness.hooks.awaitRequest())
        #expect(accept.kind == .permissions)
        #expect(question.kind == .userInput)
        #expect(harness.proxy.inject(key: accept.key, decision: .acceptForSession) == .sent)
        #expect(harness.proxy.inject(key: decline.key, decision: .decline) == .sent)
        #expect(
            harness.proxy.inject(key: question.key, decision: .answers(["color": "Blue"])) == .sent)
        // A question needs an answer, not a verdict.
        #expect(harness.proxy.inject(key: change.key, decision: .answers(["x": "y"])) == .refused)
        // A file change is terminal-only: no verdict is sent from Rafu.
        #expect(change.kind == .fileChange)
        #expect(change.terminalOnly)
        #expect(harness.proxy.inject(key: change.key, decision: .cancel) == .refused)
        let answers = harness.serverMessages(upToEcho: tui).filter(Self.isAnswer)
        let byID = Dictionary(
            uniqueKeysWithValues: answers.map {
                (Self.jsonText($0["id"]), Self.jsonText($0["result"]))
            })
        #expect(
            byID["21"] == #"{"permissions":{"network":{"enabled":true}},"scope":"session"}"#)
        #expect(byID["22"] == #"{"permissions":{},"scope":"turn"}"#)
        #expect(byID["23"] == #"{"answers":{"color":{"answers":["Blue"]}}}"#)
        #expect(byID["24"] == nil)
    }

    @Test func aFragmentedOutgoingMessageDelaysTheAnswerUntilItEnds() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([harness.approvalFrame(id: 31)])
        let request = try #require(harness.hooks.awaitRequest())
        let first = #"{"id": 77, "method": "fixture/echo", "#
        let second = #""params": {}}"#
        tui.fragment(first, fin: false, opcode: 1)
        // The server saw the first fragment, so the proxy wrote it and is mid-message.
        #expect(
            harness.serverLines.next { $0["frame"] != nil && $0["fin"] as? Bool == false } != nil)
        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .busy)
        tui.fragment(second, fin: true, opcode: 0)
        #expect(
            harness.serverLines.next { ($0["message"] as? [String: Any])?["id"] as? Int == 77 }
                != nil)
        // The entry survived the refusal and goes out between messages.
        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .sent)
    }

    @Test func endingTheConnectionClearsItsRequests() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        tui.serverSends([harness.approvalFrame(id: 51)])
        let request = try #require(harness.hooks.awaitRequest())
        tui.close()
        #expect(harness.hooks.awaitClear() == request.key)
        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .unknown)
    }

    @Test func aNewerConnectionReplacesTheOldOneAndItsRequests() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let first = try harness.tui()
        defer { first.close() }
        first.serverSends([harness.approvalFrame(id: 61)])
        let request = try #require(harness.hooks.awaitRequest())
        let second = try harness.tui()
        defer { second.close() }
        #expect(harness.hooks.awaitClear() == request.key)
        // An ID the old connection held means nothing to the new one.
        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .unknown)
    }

    @Test func aStoppedProxyRefusesToAnswer() throws {
        let harness = try Harness()
        defer { harness.tearDown() }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([harness.approvalFrame(id: 71)])
        let request = try #require(harness.hooks.awaitRequest())
        harness.proxy.stop()
        #expect(harness.proxy.inject(key: request.key, decision: .accept) == .unknown)
    }

    @Test func theAnswerFrameCarriesLongPayloadsAndAMask() throws {
        let paths = (0..<7).map { "/very/long/path/\(String(repeating: "x", count: 200))\($0)" }
        let profile = try JSONSerialization.data(
            withJSONObject: ["fileSystem": ["read": paths]], options: [.sortedKeys])
        let request = CanvasAgentRequest(
            kind: .permissions, permissions: ["Read /a"], terminalOnly: false)
        let frame = try #require(
            CanvasCodexProxy.answerFrame(
                rpcID: "7", request: request, decision: .accept, permissions: profile))
        #expect(frame[0] == 0x81)
        #expect(frame[1] == 0x80 | 126)
        let length = Int(frame[2]) << 8 | Int(frame[3])
        let mask = Array(frame[4..<8])
        let payload = Data(frame[8...].enumerated().map { $0.element ^ mask[$0.offset % 4] })
        #expect(payload.count == length)
        let object = try #require(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        #expect(object["id"] as? Int == 7)
        let result = try #require(object["result"] as? [String: Any])
        #expect(result["scope"] as? String == "turn")
        // A permissions request has no cancel, and accepting needs the profile.
        let cancelled = CanvasCodexProxy.answerFrame(
            rpcID: "7", request: request, decision: .cancel, permissions: profile)
        #expect(cancelled == nil)
        let bare = CanvasCodexProxy.answerFrame(
            rpcID: "7", request: request, decision: .accept, permissions: nil)
        #expect(bare == nil)
    }

    // MARK: Supervisor

    /// Stands in for the app: records the operations and returns a set answer.
    private final class AppProbe: Sendable {
        let operations = Mutex<[CanvasBridgeRequest]>([])
        let answer = Mutex<CanvasAgentRequestAnswer?>(nil)
        let opened = DispatchSemaphore(value: 0)
        let polled = DispatchSemaphore(value: 0)
        let closed = DispatchSemaphore(value: 0)

        func exchange(_ request: CanvasBridgeRequest) throws -> CanvasBridgeResponse {
            operations.withLock { $0.append(request) }
            switch request.operation {
            case CanvasAgentRequest.openOperation: opened.signal()
            case CanvasAgentRequest.pollOperation:
                polled.signal()
                return CanvasBridgeResponse(approvalDecision: answer.withLock { $0 })
            case CanvasAgentRequest.closeOperation: closed.signal()
            default: break
            }
            return CanvasBridgeResponse()
        }

        func count(_ operation: String) -> Int {
            operations.withLock { $0.filter { $0.operation == operation }.count }
        }
    }

    @Test func theSupervisorOpensPollsAnswersClosesAndStopsItsTimer() throws {
        let probe = AppProbe()
        let supervisor = CanvasCodexApprovalSupervisor(
            token: "private-token", endpoint: "unix:///tmp/endpoint", threadID: "thread-1",
            interval: .milliseconds(20), exchange: { try probe.exchange($0) })
        let harness = try Harness(supervisor: supervisor)
        defer {
            supervisor.stop()
            harness.tearDown()
        }
        #expect(!supervisor.isPolling)
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([harness.approvalFrame(id: 90_817_263)])
        #expect(probe.opened.wait(timeout: .now() + 10) == .success)
        let opened = try #require(
            probe.operations.withLock { $0.first { $0.operation == "approvalOpen" } })
        let approval = try #require(opened.approval)
        #expect(approval.command == "echo hi")
        #expect(opened.provider == "codex")
        #expect(opened.endpoint == "unix:///tmp/endpoint")
        #expect(opened.token == "private-token")
        // The JSON-RPC id never leaves the proxy.
        let encoded = String(decoding: try JSONEncoder().encode(opened), as: UTF8.self)
        #expect(!encoded.contains("90817263"))
        // A poll runs while the request waits, and no answer injects nothing.
        #expect(probe.polled.wait(timeout: .now() + 10) == .success)
        #expect(supervisor.isPolling)
        probe.answer.withLock {
            $0 = CanvasAgentRequestAnswer(key: approval.key, decision: .accept)
        }
        #expect(probe.closed.wait(timeout: .now() + 10) == .success)
        supervisor.settle()
        #expect(!supervisor.isPolling)
        // The app kept returning the answer until the close, yet one frame went up.
        let answers = harness.serverMessages(upToEcho: tui).filter(Self.isAnswer)
        #expect(answers.count == 1)
        #expect(Self.jsonText(answers.first?["result"]) == #"{"decision":"accept"}"#)
        #expect(probe.count("approvalClose") == 1)
        let close = try #require(
            probe.operations.withLock { $0.first { $0.operation == "approvalClose" } })
        #expect(close.approvalKey == approval.key)
    }

    @Test func theSupervisorClosesARequestTheTerminalAnsweredAndStopsPolling() throws {
        let probe = AppProbe()
        let supervisor = CanvasCodexApprovalSupervisor(
            token: "t", endpoint: "unix:///tmp/endpoint", threadID: "thread-1",
            interval: .milliseconds(20), exchange: { try probe.exchange($0) })
        let harness = try Harness(supervisor: supervisor)
        defer {
            supervisor.stop()
            harness.tearDown()
        }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([harness.approvalFrame(id: 82)])
        #expect(probe.polled.wait(timeout: .now() + 10) == .success)
        tui.send(["id": 82, "result": ["decision": "accept"]])
        #expect(probe.closed.wait(timeout: .now() + 10) == .success)
        supervisor.settle()
        #expect(!supervisor.isPolling)
        #expect(probe.count("approvalClose") == 1)
    }

    @Test func aRequestTheAppRefusesIsNotPolled() throws {
        final class Refusing: Sendable {
            let operations = Mutex<[String]>([])
            let opened = DispatchSemaphore(value: 0)
        }
        let probe = Refusing()
        let supervisor = CanvasCodexApprovalSupervisor(
            token: "t", endpoint: "unix:///tmp/endpoint", threadID: "thread-1",
            interval: .milliseconds(20),
            exchange: { request in
                probe.operations.withLock { $0.append(request.operation) }
                probe.opened.signal()
                return CanvasBridgeResponse(error: "Too many agent requests wait in this terminal.")
            })
        let harness = try Harness(supervisor: supervisor)
        defer {
            supervisor.stop()
            harness.tearDown()
        }
        let tui = try harness.tui()
        defer { tui.close() }
        tui.serverSends([harness.approvalFrame(id: 83)])
        #expect(probe.opened.wait(timeout: .now() + 10) == .success)
        supervisor.settle()
        #expect(!supervisor.isPolling)
        #expect(probe.operations.withLock { $0 } == ["approvalOpen"])
    }
}
