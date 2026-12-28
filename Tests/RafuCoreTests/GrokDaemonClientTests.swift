import Darwin
import Foundation
import Synchronization
import Testing

@testable import RafuCore

private let session = "0f8fad5b-d9cb-469f-a165-70867728950e"
private let otherSession = "7c9e6679-7425-40de-944b-e07fc1f90ae7"
private let shortTimeouts = GrokDaemonClient.Timeouts(
    connect: .milliseconds(500), call: .milliseconds(400), total: .seconds(2))

private func idleRow(_ id: String = session, events: UInt64 = 17) -> GrokDaemonSessionRow {
    GrokDaemonSessionRow(id: id, status: GrokDaemonSchema.SessionStatus.idle, lastEventID: events)
}

@discardableResult
private func withDaemon<T>(
    lookup: FakeGrokDaemon.Reply = .rows([idleRow()]),
    send: FakeGrokDaemon.Reply = .sent(turnID: "turn-9", deliveredAs: 1),
    socketMode: mode_t = 0o600, folderMode: mode_t = 0o700,
    _ body: (FakeGrokDaemon) async throws -> T
) async throws -> T {
    let daemon = try FakeGrokDaemon(
        script: .init(lookup: lookup, send: send), socketMode: socketMode, folderMode: folderMode)
    defer { daemon.stop() }
    let result = try await body(daemon)
    #expect(daemon.askedOnlyPermittedMethods)
    return result
}

@Suite("Grok daemon client against a fake daemon")
struct GrokDaemonClientTests {
    @Test("Lookup and send on one connection")
    func success() async throws {
        try await withDaemon { daemon in
            let client = try GrokDaemonClient(
                socketPath: daemon.socketPath, timeouts: shortTimeouts)
            #expect(try client.lookupSession(id: session) == [idleRow()])
            #expect(!client.sendActionStarted)
            #expect(
                try client.sendAction(sessionID: session, text: "hi")
                    == GrokDaemonSendResult(turnID: "turn-9", deliveredAs: 1))
            #expect(client.sendActionStarted)
            #expect(daemon.paths == GrokDaemonSchema.Method.allCases.map(\.path))
        }
    }

    @Test("A list with no scope gets gRPC status 3, as from grok 2.0.21")
    func noScope() async throws {
        try await withDaemon { daemon in
            let client = try GrokDaemonClient(
                socketPath: daemon.socketPath, timeouts: shortTimeouts)
            var unscoped = GrokProtobuf.Writer()
            unscoped.field(3, varint: 8)
            unscoped.field(13, bytes: [])
            #expect(throws: GrokDaemonClient.Failure.grpcStatus(3)) {
                try client.call(.listSessions, body: unscoped.bytes)
            }
            // The same connection still works for the scoped lookup.
            #expect(try client.lookupSession(id: session).count == 1)
        }
    }

    @Test("gRPC status 7 on send, RST_STREAM, GOAWAY, silence")
    func sendFailures() async throws {
        let cases: [(FakeGrokDaemon.Reply, GrokDaemonClient.Failure)] = [
            (.status(7), .grpcStatus(7)), (.reset, .http2), (.goAway, .http2),
            (.silence, .timeout),
        ]
        for (reply, failure) in cases {
            try await withDaemon(send: reply) { daemon in
                let client = try GrokDaemonClient(
                    socketPath: daemon.socketPath, timeouts: shortTimeouts)
                _ = try client.lookupSession(id: session)
                #expect(throws: failure) { try client.sendAction(sessionID: session, text: "hi") }
                #expect(client.sendActionStarted)
            }
        }
    }

    @Test("Wrong socket mode or folder mode: refused before connect")
    func ownerChecks() async throws {
        try await withDaemon(socketMode: 0o666) { daemon in
            #expect(throws: GrokDaemonClient.Failure.socketOwner) {
                try GrokDaemonClient(socketPath: daemon.socketPath, timeouts: shortTimeouts)
            }
            #expect(daemon.paths.isEmpty)
        }
        try await withDaemon(folderMode: 0o755) { daemon in
            #expect(throws: GrokDaemonClient.Failure.socketOwner) {
                try GrokDaemonClient(socketPath: daemon.socketPath, timeouts: shortTimeouts)
            }
        }
    }

    @Test("A missing socket and a path that does not fit")
    func pathChecks() {
        #expect(throws: GrokDaemonClient.Failure.socketMissing) {
            try GrokDaemonClient(socketPath: "/tmp/rafu-no-such-folder-\(UUID().uuidString)/d.sock")
        }
        #expect(throws: GrokDaemonClient.Failure.pathLength) {
            try GrokDaemonClient(socketPath: "/tmp/" + String(repeating: "x", count: 120))
        }
    }

    @Test("A cancelled task stops before the first byte")
    func cancelled() async throws {
        try await withDaemon { daemon in
            let path = daemon.socketPath
            let task = Task.detached { () -> GrokDaemonClient.Failure? in
                withUnsafeCurrentTask { $0?.cancel() }
                do {
                    _ = try GrokDaemonClient(socketPath: path, timeouts: shortTimeouts)
                    return nil
                } catch {
                    return error as? GrokDaemonClient.Failure
                }
            }
            #expect(await task.value == .cancelled)
            #expect(daemon.paths.isEmpty)
        }
    }
}

/// An open-files reader whose answers a test changes between reads.
private final class LeaseReads: Sendable {
    private let answers: Mutex<[[String]?]>
    private let count = Mutex(0)

    init(_ answers: [[String]?]) { self.answers = Mutex(answers) }

    var reads: Int { count.withLock { $0 } }

    func read() -> [String]? {
        count.withLock { $0 += 1 }
        return answers.withLock { list in list.count > 1 ? list.removeFirst() : list.first ?? nil }
    }
}

@Suite("Grok daemon delivery against a fake daemon")
struct GrokDaemonDeliveryTests {
    static let grok = GrokProcessIdentity(
        name: "agent-host-2.0.",
        executablePath: "/x/.grok/downloads/agent-host-2.0.21-macos-aarch64")

    private func lease(_ home: String, _ id: String = session) -> String {
        GrokDaemonSchema.leaseDirectory(home: home) + id + ".lock"
    }

    private func makeDelivery(
        _ daemon: FakeGrokDaemon, identity: GrokProcessIdentity? = grok, reads: LeaseReads? = nil
    ) -> (GrokDaemonDelivery, LeaseReads) {
        let reads = reads ?? LeaseReads([["/dev/null", lease(daemon.home)]])
        let delivery = GrokDaemonDelivery(
            home: daemon.home, describe: { _ in identity }, openPaths: { _ in reads.read() },
            timeouts: shortTimeouts)
        return (delivery, reads)
    }

    private func run(_ delivery: GrokDaemonDelivery, recheck: Bool = true) async
        -> GrokProtocolOutcome
    {
        await delivery.deliver(
            text: "Rafu: Ensemble messages wait.", processID: FakeGrokDaemon.processID,
            recheck: { recheck })
    }

    @Test("All checks pass: sent, with two lease reads")
    func sent() async throws {
        try await withDaemon { daemon in
            let (delivery, reads) = makeDelivery(daemon)
            #expect(await run(delivery) == .sent)
            #expect(reads.reads == 2)
            #expect(daemon.paths == GrokDaemonSchema.Method.allCases.map(\.path))
        }
    }

    @Test("Lookup results that refuse before any SendAction byte")
    func lookupRefusals() async throws {
        let cases: [(FakeGrokDaemon.Reply, GrokProtocolOutcome)] = [
            (.rows([]), .unavailable("lease-unlisted")),
            (.rows([idleRow(), idleRow()]), .unavailable("lease-unlisted")),
            (.rows([idleRow(otherSession)]), .unavailable("lease-unlisted")),
            (.rows([idleRow(events: 0)]), .unavailable("lease-unloaded")),
            (
                .rows([
                    GrokDaemonSessionRow(
                        id: session, status: GrokDaemonSchema.SessionStatus.running, lastEventID: 3,
                        hasRunningTurn: true)
                ]), .unavailable("state=2")
            ),
            (
                .rows([
                    GrokDaemonSessionRow(
                        id: session, status: GrokDaemonSchema.SessionStatus.awaitingInput,
                        lastEventID: 3)
                ]), .unavailable("state=3")
            ),
            (
                .rows([
                    GrokDaemonSessionRow(
                        id: session, status: GrokDaemonSchema.SessionStatus.idle, lastEventID: 3,
                        queuedTurns: 1)
                ]), .unavailable("state=1")
            ),
            (.status(3), .unavailable("grpc-status")),
            (.reset, .unavailable("http2")),
            (.silence, .unavailable("timeout")),
        ]
        for (reply, outcome) in cases {
            try await withDaemon(lookup: reply) { daemon in
                let (delivery, _) = makeDelivery(daemon)
                #expect(await run(delivery) == outcome)
                #expect(daemon.paths == [GrokDaemonSchema.Method.listSessions.path])
            }
        }
        #expect(GrokProtocolOutcome.unavailable("state=2").isNotIdle)
        #expect(!GrokProtocolOutcome.unavailable("timeout").isNotIdle)
    }

    @Test("Send failures after bytes left are uncertain")
    func uncertain() async throws {
        let cases: [(FakeGrokDaemon.Reply, GrokProtocolOutcome)] = [
            (.status(7), .uncertain("grpc-status")), (.reset, .uncertain("http2")),
            (.goAway, .uncertain("http2")), (.silence, .uncertain("timeout")),
            (.sent(turnID: "", deliveredAs: 1), .uncertain("decode")),
            (.sent(turnID: "turn-1", deliveredAs: 2), .uncertain("decode")),
        ]
        for (reply, outcome) in cases {
            try await withDaemon(send: reply) { daemon in
                let (delivery, _) = makeDelivery(daemon)
                #expect(await run(delivery) == outcome)
            }
        }
    }

    @Test("The lease changes between the two reads: no SendAction byte")
    func leaseChanged() async throws {
        try await withDaemon { daemon in
            let cases: [([String]?, GrokProtocolOutcome)] = [
                ([lease(daemon.home, otherSession)], .unavailable("lease-changed")),
                ([], .unavailable("lease=0")),
                (
                    [lease(daemon.home), lease(daemon.home, otherSession)],
                    .unavailable("lease=many")
                ),
                (nil, .unavailable("fds")),
            ]
            for (second, outcome) in cases {
                let reads = LeaseReads([[lease(daemon.home)], second])
                let (delivery, _) = makeDelivery(daemon, reads: reads)
                #expect(await run(delivery) == outcome)
            }
            #expect(!daemon.paths.contains(GrokDaemonSchema.Method.sendAction.path))
        }
    }

    @Test("The terminal changed at the main-actor recheck: no SendAction byte")
    func targetChanged() async throws {
        try await withDaemon { daemon in
            let (delivery, reads) = makeDelivery(daemon)
            #expect(await run(delivery, recheck: false) == .unavailable("target-changed"))
            #expect(reads.reads == 1)
            #expect(daemon.paths == [GrokDaemonSchema.Method.listSessions.path])
        }
    }

    @Test("Refusals before the socket: not grok, another version, no or two leases")
    func earlyRefusals() async throws {
        try await withDaemon { daemon in
            let cases: [(GrokProcessIdentity?, [String]?, GrokProtocolOutcome)] = [
                (nil, [lease(daemon.home)], .unavailable("not-grok")),
                (
                    .init(name: "node", executablePath: Self.grok.executablePath), [],
                    .unavailable("not-grok")
                ),
                (
                    .init(
                        name: Self.grok.name, executablePath: "/x/agent-host-2.0.22-macos-aarch64"),
                    [lease(daemon.home)], .unavailable("version=2.0.22")
                ),
                (.init(name: Self.grok.name, executablePath: nil), [], .unavailable("version")),
                (Self.grok, [], .unavailable("lease=0")),
                (
                    Self.grok, [lease(daemon.home), lease(daemon.home, otherSession)],
                    .unavailable("lease=many")
                ),
                (Self.grok, nil, .unavailable("fds")),
            ]
            for (identity, paths, outcome) in cases {
                let (delivery, _) = makeDelivery(
                    daemon, identity: identity, reads: LeaseReads([paths]))
                #expect(await run(delivery) == outcome)
            }
            #expect(daemon.paths.isEmpty)
        }
    }

    @Test("No socket for the process: socket-missing")
    func socketMissing() async throws {
        try await withDaemon { daemon in
            let reads = LeaseReads([[lease(daemon.home)]])
            let delivery = GrokDaemonDelivery(
                home: daemon.home, describe: { _ in Self.grok }, openPaths: { _ in reads.read() },
                timeouts: shortTimeouts)
            let outcome = await delivery.deliver(
                text: "x", processID: FakeGrokDaemon.processID + 1, recheck: { true })
            #expect(outcome == .unavailable("socket-missing"))
        }
    }
}
