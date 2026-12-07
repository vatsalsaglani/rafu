import Foundation
import Synchronization
import Testing

@testable import RafuApp

// No test here starts the real `grok`, and no test writes to the real
// temporary run folder: each test injects a fake runner, a fake locator, a
// fake consent and its own private folder.

/// A fake hidden process. `.finish` yields its output and ends; `.hang`
/// yields its output and runs until `terminate()`.
private final class FakeGrokHandle: MeetingAgentProcessHandle {
    enum Script: Sendable {
        case finish(Data, exit: Int32)
        case hang(Data)
    }

    private struct State {
        var termination: MeetingAgentTermination?
        var waiters: [CheckedContinuation<MeetingAgentTermination, Never>] = []
        var terminateCalls = 0
    }

    let output: AsyncStream<Data>
    private let continuation: AsyncStream<Data>.Continuation
    private let state = Mutex(State())

    init(_ script: Script) {
        (output, continuation) = AsyncStream<Data>.makeStream(bufferingPolicy: .unbounded)
        switch script {
        case .finish(let data, let exit):
            if !data.isEmpty { continuation.yield(data) }
            continuation.finish()
            resolve(.exited(exit))
        case .hang(let data):
            if !data.isEmpty { continuation.yield(data) }
        }
    }

    var terminateCalls: Int { state.withLock { $0.terminateCalls } }

    func terminate() {
        state.withLock { $0.terminateCalls += 1 }
        continuation.finish()
        resolve(.signalled(15))
    }

    private func resolve(_ termination: MeetingAgentTermination) {
        let waiters = state.withLock {
            state -> [CheckedContinuation<MeetingAgentTermination, Never>] in
            guard state.termination == nil else { return [] }
            state.termination = termination
            defer { state.waiters = [] }
            return state.waiters
        }
        for waiter in waiters { waiter.resume(returning: termination) }
    }

    func termination() async -> MeetingAgentTermination {
        await withCheckedContinuation { continuation in
            let done = state.withLock { state -> MeetingAgentTermination? in
                if let termination = state.termination { return termination }
                state.waiters.append(continuation)
                return nil
            }
            if let done { continuation.resume(returning: done) }
        }
    }
}

/// Records each spec and hands out scripted handles.
private final class FakeGrokRunner: MeetingAgentProcessRunning {
    private let scripts: Mutex<[FakeGrokHandle.Script]>
    private let recorded = Mutex<([MeetingAgentProcessSpec], [FakeGrokHandle])>(([], []))
    private let onStart: (@Sendable () -> Void)?

    init(_ scripts: [FakeGrokHandle.Script], onStart: (@Sendable () -> Void)? = nil) {
        self.scripts = Mutex(scripts)
        self.onStart = onStart
    }

    var specs: [MeetingAgentProcessSpec] { recorded.withLock { $0.0 } }
    var handles: [FakeGrokHandle] { recorded.withLock { $0.1 } }
    var starts: Int { specs.count }

    func start(_ spec: MeetingAgentProcessSpec) throws -> any MeetingAgentProcessHandle {
        let script = scripts.withLock { scripts in
            scripts.isEmpty ? .finish(Data(), exit: 0) : scripts.removeFirst()
        }
        let handle = FakeGrokHandle(script)
        recorded.withLock {
            $0.0.append(spec)
            $0.1.append(handle)
        }
        onStart?()
        return handle
    }
}

private let grokTestNow = Date(timeIntervalSince1970: 2_000_000_000)
private let fakeGrok = URL(fileURLWithPath: "/fake/bin/grok")

private func grokContext(now: Date = grokTestNow) -> UsageFetchContext {
    UsageFetchContext(
        now: now,
        readFile: { _ in nil },
        http: .noop,
        credential: { _ in nil },
        cookieHeader: { _ in nil })
}

/// A private parent folder; the strategy's run folder is `<parent>/run`,
/// which does not exist yet.
private func makeGrokRunParent() throws -> URL {
    let parent = FileManager.default.temporaryDirectory
        .appendingPathComponent("GrokBuildCLIUsageTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    return parent
}

private func makeGrokStrategy(
    runner: FakeGrokRunner,
    folder: URL,
    gate: GrokBuildUsageRunGate = GrokBuildUsageRunGate(),
    found: Bool = true,
    consent: Bool = true,
    timeLimit: Duration = .seconds(60)
) -> GrokBuildCLIUsageStrategy {
    GrokBuildCLIUsageStrategy(
        locate: { found ? fakeGrok : nil },
        runner: runner,
        gate: gate,
        folder: folder,
        timeLimit: timeLimit,
        environment: { GrokBuildCLIUsageStrategy.makeEnvironment() },
        hasConsent: { consent })
}

private let goodGrokScript = FakeGrokHandle.Script.finish(Data(grokUsageFixture.utf8), exit: 0)

@Suite("Grok Build grok usage --json strategy")
struct GrokBuildCLIUsageStrategyTests {
    @Test("isAvailable follows the locator, needs no consent and starts no process")
    func availability() async throws {
        let parent = try makeGrokRunParent()
        defer { try? FileManager.default.removeItem(at: parent) }
        let runner = FakeGrokRunner([goodGrokScript])
        let folder = parent.appendingPathComponent("run")

        #expect(
            await makeGrokStrategy(runner: runner, folder: folder, consent: false)
                .isAvailable(grokContext()))
        #expect(
            await !makeGrokStrategy(runner: runner, folder: folder, found: false)
                .isAvailable(grokContext()))
        #expect(runner.starts == 0)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test("The run is fixed: arguments, five environment keys, private folder, no input")
    func fixedSpec() async throws {
        let parent = try makeGrokRunParent()
        defer { try? FileManager.default.removeItem(at: parent) }
        let runner = FakeGrokRunner([goodGrokScript])
        let folder = parent.appendingPathComponent("run")

        let snapshot = try await makeGrokStrategy(runner: runner, folder: folder)
            .fetch(grokContext())

        let spec = try #require(runner.specs.first)
        #expect(spec.executableURL == fakeGrok)
        #expect(spec.arguments == ["usage", "--json"])
        #expect(
            Set(spec.environment.keys)
                == ["PATH", "HOME", "USER", "LOGNAME", "RAFU_AGENT_EVENTS_IGNORE"])
        #expect(spec.environment["RAFU_AGENT_EVENTS_IGNORE"] == "1")
        #expect(!spec.environment.keys.contains { $0.hasPrefix("RAFU_CANVAS") })
        #expect(spec.currentDirectoryURL == folder)
        #expect(spec.standardInput == nil)

        #expect(snapshot.providerID == .grokBuild)
        #expect(snapshot.source == .localReport)
        #expect(snapshot.windows.count == 1)
        #expect(snapshot.windows.first?.label == "weekly")
        #expect(snapshot.identity == nil)
        #expect(snapshot.costLine == "Premium · pay-as-you-go $0.00 of $5.00")

        var info = stat()
        #expect(lstat(folder.path, &info) == 0)
        #expect(info.st_mode & 0o777 == 0o700)
    }

    @Test("The default time limit is 15 seconds and the default gate floor 15 minutes")
    func defaultLimits() {
        #expect(GrokBuildCLIUsageStrategy.defaultTimeLimit == .seconds(15))
        #expect(GrokBuildUsageRunGate.defaultInterval == 900)
        #expect(GrokBuildUsageReport.maximumBytes == 4_096)
    }

    @Test("Without consent nothing starts, not even the folder")
    func noConsentNoStart() async throws {
        let parent = try makeGrokRunParent()
        defer { try? FileManager.default.removeItem(at: parent) }
        let runner = FakeGrokRunner([goodGrokScript])
        let folder = parent.appendingPathComponent("run")
        await #expect(throws: GrokBuildCLIUsageError.notConnected) {
            _ = try await makeGrokStrategy(runner: runner, folder: folder, consent: false)
                .fetch(grokContext())
        }
        #expect(runner.starts == 0)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test("No grok means not found and no start")
    func notFound() async throws {
        let parent = try makeGrokRunParent()
        defer { try? FileManager.default.removeItem(at: parent) }
        let runner = FakeGrokRunner([goodGrokScript])
        await #expect(throws: GrokBuildCLIUsageError.notFound) {
            _ = try await makeGrokStrategy(
                runner: runner, folder: parent.appendingPathComponent("run"), found: false
            ).fetch(grokContext())
        }
        #expect(runner.starts == 0)
    }

    @Test("A non-zero exit code is a typed failure")
    func failedExit() async throws {
        let parent = try makeGrokRunParent()
        defer { try? FileManager.default.removeItem(at: parent) }
        let runner = FakeGrokRunner([.finish(Data(grokUsageFixture.utf8), exit: 1)])
        await #expect(throws: GrokBuildCLIUsageError.failed(1)) {
            _ = try await makeGrokStrategy(
                runner: runner, folder: parent.appendingPathComponent("run")
            ).fetch(grokContext())
        }
    }

    @Test("Bad output gives no snapshot")
    func badOutput() async throws {
        let parent = try makeGrokRunParent()
        defer { try? FileManager.default.removeItem(at: parent) }
        let runner = FakeGrokRunner([.finish(Data(#"{"status":"error"}"#.utf8), exit: 0)])
        await #expect(throws: GrokBuildCLIUsageError.badOutput) {
            _ = try await makeGrokStrategy(
                runner: runner, folder: parent.appendingPathComponent("run")
            ).fetch(grokContext())
        }
    }

    @Test("Output over 4 KB ends the process and is bad output")
    func tooLong() async throws {
        let parent = try makeGrokRunParent()
        defer { try? FileManager.default.removeItem(at: parent) }
        let runner = FakeGrokRunner([
            .hang(Data(repeating: 0x41, count: GrokBuildUsageReport.maximumBytes + 1))
        ])
        await #expect(throws: GrokBuildCLIUsageError.badOutput) {
            _ = try await makeGrokStrategy(
                runner: runner, folder: parent.appendingPathComponent("run")
            ).fetch(grokContext())
        }
        #expect((runner.handles.first?.terminateCalls ?? 0) >= 1)
    }

    @Test("A process that never ends reaches the time limit and is terminated")
    func timeout() async throws {
        let parent = try makeGrokRunParent()
        defer { try? FileManager.default.removeItem(at: parent) }
        let runner = FakeGrokRunner([.hang(Data())])
        await #expect(throws: GrokBuildCLIUsageError.timeout) {
            _ = try await makeGrokStrategy(
                runner: runner, folder: parent.appendingPathComponent("run"),
                timeLimit: .milliseconds(20)
            ).fetch(grokContext())
        }
        #expect((runner.handles.first?.terminateCalls ?? 0) >= 1)
    }

    @Test("Cancelling the fetch ends the process")
    func cancellation() async throws {
        let parent = try makeGrokRunParent()
        defer { try? FileManager.default.removeItem(at: parent) }
        let (started, startedContinuation) = AsyncStream<Void>.makeStream()
        let runner = FakeGrokRunner([.hang(Data())]) { startedContinuation.yield() }
        let strategy = makeGrokStrategy(
            runner: runner, folder: parent.appendingPathComponent("run"))

        let task = Task { try await strategy.fetch(grokContext()) }
        var iterator = started.makeAsyncIterator()
        _ = await iterator.next()
        task.cancel()
        let result = await task.result
        #expect(throws: CancellationError.self) { try result.get() }
        #expect((runner.handles.first?.terminateCalls ?? 0) >= 1)
    }

    @Test("A folder that is not empty, or is a symbolic link, starts nothing")
    func unsafeFolder() async throws {
        let parent = try makeGrokRunParent()
        defer { try? FileManager.default.removeItem(at: parent) }

        let full = parent.appendingPathComponent("full")
        try FileManager.default.createDirectory(at: full, withIntermediateDirectories: false)
        try Data("x".utf8).write(to: full.appendingPathComponent("AGENTS.md"))
        let runner = FakeGrokRunner([goodGrokScript, goodGrokScript])
        await #expect(throws: GrokBuildCLIUsageError.unsafeFolder) {
            _ = try await makeGrokStrategy(runner: runner, folder: full).fetch(grokContext())
        }

        let target = parent.appendingPathComponent("target")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        let link = parent.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        await #expect(throws: GrokBuildCLIUsageError.unsafeFolder) {
            _ = try await makeGrokStrategy(runner: runner, folder: link).fetch(grokContext())
        }
        #expect(runner.starts == 0)
    }

    @Test("The gate: one start inside 15 minutes, a new start after it")
    func gateFloor() async throws {
        let parent = try makeGrokRunParent()
        defer { try? FileManager.default.removeItem(at: parent) }
        let runner = FakeGrokRunner([goodGrokScript, goodGrokScript])
        let strategy = makeGrokStrategy(
            runner: runner, folder: parent.appendingPathComponent("run"))

        let first = try await strategy.fetch(grokContext())
        let second = try await strategy.fetch(grokContext(now: grokTestNow.addingTimeInterval(10)))
        let third = try await strategy.fetch(
            grokContext(now: grokTestNow.addingTimeInterval(899)))
        #expect(runner.starts == 1)
        #expect(first == second)
        #expect(first == third)

        _ = try await strategy.fetch(grokContext(now: grokTestNow.addingTimeInterval(900)))
        #expect(runner.starts == 2)
    }

    @Test("The gate: a failure inside the floor is not run again before 900 s")
    func gateFailureFloor() async throws {
        let parent = try makeGrokRunParent()
        defer { try? FileManager.default.removeItem(at: parent) }
        let runner = FakeGrokRunner([.finish(Data(), exit: 3), goodGrokScript])
        let strategy = makeGrokStrategy(
            runner: runner, folder: parent.appendingPathComponent("run"))

        await #expect(throws: GrokBuildCLIUsageError.failed(3)) {
            _ = try await strategy.fetch(grokContext())
        }
        await #expect(throws: GrokBuildCLIUsageError.failed(3)) {
            _ = try await strategy.fetch(grokContext(now: grokTestNow.addingTimeInterval(899)))
        }
        #expect(runner.starts == 1)
        let snapshot = try await strategy.fetch(
            grokContext(now: grokTestNow.addingTimeInterval(900)))
        #expect(snapshot.windows.count == 1)
        #expect(runner.starts == 2)
    }

    @Test("The gate: two fetches at the same time start one process")
    func gateOneAtATime() async throws {
        let parent = try makeGrokRunParent()
        defer { try? FileManager.default.removeItem(at: parent) }
        let (started, startedContinuation) = AsyncStream<Void>.makeStream()
        let (joined, joinedContinuation) = AsyncStream<Void>.makeStream()
        let runner = FakeGrokRunner([.hang(Data(grokUsageFixture.utf8)), goodGrokScript]) {
            startedContinuation.yield()
        }
        let gate = GrokBuildUsageRunGate(onJoin: { joinedContinuation.yield() })
        let strategy = makeGrokStrategy(
            runner: runner, folder: parent.appendingPathComponent("run"), gate: gate)

        let first = Task { try await strategy.fetch(grokContext()) }
        var startedIterator = started.makeAsyncIterator()
        _ = await startedIterator.next()
        // Far outside the floor: only the run in flight can stop a second start.
        let second = Task {
            try await strategy.fetch(grokContext(now: grokTestNow.addingTimeInterval(10_000)))
        }
        var joinedIterator = joined.makeAsyncIterator()
        _ = await joinedIterator.next()
        #expect(runner.starts == 1)

        // The hanging run ends as terminated (exit 143), so both callers see
        // the same typed failure from the one run.
        runner.handles.first?.terminate()
        let firstResult = await first.result
        let secondResult = await second.result
        #expect(throws: GrokBuildCLIUsageError.failed(143)) { try firstResult.get() }
        #expect(throws: GrokBuildCLIUsageError.failed(143)) { try secondResult.get() }
        #expect(runner.starts == 1)
    }

    @Test("Only an error before any start falls back to the token or cookie strategies")
    func fallbackOnlyBeforeAStart() {
        let strategy = GrokBuildCLIUsageStrategy(
            locate: { nil }, hasConsent: { false })
        for error in [GrokBuildCLIUsageError.notFound, .notConnected] {
            #expect(strategy.shouldFallback(on: error))
        }
        for error in [
            GrokBuildCLIUsageError.timeout, .failed(1), .badOutput, .unsafeFolder,
        ] {
            #expect(!strategy.shouldFallback(on: error))
        }
        #expect(!strategy.shouldFallback(on: CancellationError()))
    }

    @Test("The descriptor puts the grok run first, stays off, and asks for Connect")
    func descriptor() {
        let descriptor = GrokBuildProvider.descriptor
        #expect(descriptor.id == .grokBuild)
        #expect(!descriptor.defaultEnabled)
        #expect(descriptor.authPattern.connectAffordance == .localSession)
        #expect(
            descriptor.makeStrategies(grokContext()).map(\.id) == [
                "grok-build.cli-usage", "grok-build.local-bearer", "grok-build.cached-cookie",
            ])
        #expect(descriptor.disclosure.contains("`grok usage --json`"))
        #expect(descriptor.disclosure.contains("background service for about 3 seconds"))
        #expect(descriptor.disclosure.contains("no prompt and no file"))
        #expect(!descriptor.disclosure.contains("Canvas"))
        #expect(!descriptor.disclosure.contains("Conductor"))
    }

    @Test("The locator takes only a regular, executable grok and returns the folder entry")
    func locator() throws {
        let parent = try makeGrokRunParent()
        defer { try? FileManager.default.removeItem(at: parent) }
        let empty = parent.appendingPathComponent("empty")
        let bin = parent.appendingPathComponent("bin")
        let links = parent.appendingPathComponent("links")
        for folder in [empty, bin, links] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        }
        #expect(GrokBuildCLILocator.locate(directories: [empty.path]) == nil)

        // A cursor-agent (an old Cursor program, or the same program) is
        // never run for usage.
        let cursorAgent = bin.appendingPathComponent("cursor-agent")
        try Data("#!/bin/sh\n".utf8).write(to: cursorAgent)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: cursorAgent.path)
        #expect(GrokBuildCLILocator.locate(directories: [bin.path]) == nil)

        let grok = bin.appendingPathComponent("grok")
        try Data("#!/bin/sh\n".utf8).write(to: grok)
        #expect(GrokBuildCLILocator.locate(directories: [bin.path]) == nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: grok.path)
        let link = links.appendingPathComponent("grok")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: grok)

        // The result is the link itself: the program reads its own argv[0].
        let found = GrokBuildCLILocator.locate(directories: ["relative", empty.path, links.path])
        #expect(found == link)
    }
}
