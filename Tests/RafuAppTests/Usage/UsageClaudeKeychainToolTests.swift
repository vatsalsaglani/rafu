import Foundation
import Synchronization
import Testing

@testable import RafuApp

// No test here starts `/usr/bin/security` or reads a keychain: each one gives
// the read a fake process runner. Every value is invented.

private final class FakeKeychainHandle: MeetingAgentProcessHandle {
    enum Script: Sendable {
        case finish(Data, exit: Int32)
        /// Yields the output, then runs until `terminate()`.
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
    var isRunning: Bool { state.withLock { $0.termination == nil } }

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

private final class FakeKeychainRunner: MeetingAgentProcessRunning {
    private struct StartError: Error {}
    private let script: FakeKeychainHandle.Script?
    private let recorded = Mutex<([MeetingAgentProcessSpec], [FakeKeychainHandle])>(([], []))
    /// Yields at each start.
    let started: AsyncStream<Void>
    private let startedContinuation: AsyncStream<Void>.Continuation

    /// `nil`: the start fails.
    init(_ script: FakeKeychainHandle.Script?) {
        self.script = script
        (started, startedContinuation) = AsyncStream<Void>.makeStream()
    }

    var specs: [MeetingAgentProcessSpec] { recorded.withLock { $0.0 } }
    var handles: [FakeKeychainHandle] { recorded.withLock { $0.1 } }

    func start(_ spec: MeetingAgentProcessSpec) throws -> any MeetingAgentProcessHandle {
        guard let script else {
            recorded.withLock { $0.0.append(spec) }
            throw StartError()
        }
        let handle = FakeKeychainHandle(script)
        recorded.withLock {
            $0.0.append(spec)
            $0.1.append(handle)
        }
        startedContinuation.yield()
        return handle
    }
}

private let testService = "Claude Code-credentials-0a1b2c3d"
private let secretJSON = #"{"claudeAiOauth":{"accessToken":"invented","expiresAt":1}}"#

private func hex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func read(
    _ script: FakeKeychainHandle.Script?, timeLimit: Duration = .seconds(60)
) async -> (UsageClaudeKeychainReadResult, FakeKeychainRunner) {
    let runner = FakeKeychainRunner(script)
    let result = await UsageClaudeKeychainTool.read(
        service: testService, timeLimit: timeLimit, runner: runner)
    return (result, runner)
}

@Suite("Claude Code Keychain read with /usr/bin/security")
struct UsageClaudeKeychainToolTests {
    @Test("The run is fixed: program, four arguments, three environment keys, no input")
    func fixedSpec() async throws {
        let (_, runner) = await read(.finish(Data((secretJSON + "\n").utf8), exit: 0))
        #expect(runner.specs.count == 1)
        let spec = try #require(runner.specs.first)
        #expect(spec.executableURL.path == "/usr/bin/security")
        #expect(spec.arguments == ["find-generic-password", "-s", testService, "-w"])
        #expect(
            spec.environment == [
                "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                "USER": NSUserName(), "LOGNAME": NSUserName(),
            ])
        #expect(spec.currentDirectoryURL.path == "/")
        #expect(spec.standardInput == nil)
    }

    @Test("The limits: 30 s for Connect, 10 s for a refresh, twice 16 KiB and a newline")
    func limits() {
        #expect(UsageClaudeKeychainTool.connectTimeLimit == .seconds(30))
        #expect(UsageClaudeKeychainTool.backgroundTimeLimit == .seconds(10))
        #expect(UsageClaudeKeychainTool.maximumOutputBytes == 32_769)
    }

    @Test("Plain output and hex output give the same credential")
    func plainAndHex() async {
        let value = Data(secretJSON.utf8)
        let (plain, _) = await read(.finish(value + Data("\n".utf8), exit: 0))
        let (hexed, _) = await read(.finish(Data((hex(value) + "\n").utf8), exit: 0))
        #expect(plain == .credential(secretJSON))
        #expect(hexed == plain)

        // The form that makes the program print hex: a non-ASCII byte.
        let accented = secretJSON.replacingOccurrences(of: "invented", with: "inventé")
        let (decoded, _) = await read(
            .finish(Data((hex(Data(accented.utf8)) + "\n").utf8), exit: 0))
        #expect(decoded == .credential(accented))
    }

    @Test("Only one end newline is removed")
    func oneNewline() async {
        let (result, _) = await read(.finish(Data((secretJSON + "\n\n").utf8), exit: 0))
        #expect(result == .credential(secretJSON + "\n"))
    }

    @Test(
        "Each exit code has its result",
        arguments: [
            (44, UsageClaudeKeychainReadResult.unavailable), (128, .denied), (51, .denied),
            (36, .keychainError(36)), (1, .keychainError(1)),
        ] as [(Int32, UsageClaudeKeychainReadResult)])
    func exitCodes(code: Int32, expected: UsageClaudeKeychainReadResult) async {
        // Output of a failed run is never used.
        let (result, _) = await read(.finish(Data(secretJSON.utf8), exit: code))
        #expect(result == expected)
    }

    @Test("A signal is a failure, also when its number looks like an exit code")
    func signalled() {
        #expect(
            UsageClaudeKeychainTool.result(output: Data(), termination: .signalled(9))
                == .keychainError(137))
    }

    @Test("Output that cannot be a credential is a failure")
    func unusableOutput() async {
        let unusable = UsageClaudeKeychainReadResult.keychainError(
            UsageClaudeKeychainTool.unusableOutputCode)
        let outputs: [Data] = [
            Data(), Data("\n".utf8),
            // Not UTF-8, as raw bytes and in the hex form.
            Data([0xFF, 0xFE, 0x0A]), Data("fffe\n".utf8),
            // More than 16 KiB, plain and in the hex form.
            Data(repeating: UInt8(ascii: "{"), count: 16 * 1_024 + 1),
            Data(String(repeating: "7b", count: 16 * 1_024 + 1).utf8),
        ]
        for output in outputs {
            let (result, _) = await read(.finish(output, exit: 0))
            #expect(result == unusable)
        }
    }

    @Test("Bad hex stays plain text, and the parser refuses it")
    func badHex() async {
        for text in ["7b7", "7g7b"] {
            let (result, _) = await read(.finish(Data((text + "\n").utf8), exit: 0))
            #expect(result == .credential(text))
            #expect(UsageExternalCredentialParser.claude(contents: text) == nil)
        }
    }

    @Test("The largest value passes in the hex form")
    func largestHexValue() async {
        let value = String(repeating: "a", count: 16 * 1_024)
        let (result, _) = await read(.finish(Data((hex(Data(value.utf8)) + "\n").utf8), exit: 0))
        #expect(result == .credential(value))
    }

    @Test("Output above the limit ends the process")
    func tooLong() async {
        let (result, runner) = await read(
            .hang(Data(repeating: UInt8(ascii: "a"), count: 32_770)))
        #expect(result == .keychainError(UsageClaudeKeychainTool.unusableOutputCode))
        #expect(runner.handles.map(\.isRunning) == [false])
    }

    @Test("A start failure has its own number")
    func startFailure() async {
        let (result, runner) = await read(nil)
        #expect(result == .keychainError(UsageClaudeKeychainTool.startFailureCode))
        #expect(runner.specs.count == 1)
    }

    @Test("The time limit ends the process")
    func timeLimit() async {
        let (result, runner) = await read(
            .hang(Data(secretJSON.utf8)), timeLimit: .milliseconds(1))
        #expect(result == .timedOut)
        #expect(runner.handles.first?.terminateCalls ?? 0 >= 1)
        #expect(runner.handles.map(\.isRunning) == [false])
    }

    @Test("Cancellation ends the process and drops the output")
    func cancellation() async {
        let runner = FakeKeychainRunner(.hang(Data(secretJSON.utf8)))
        let task = Task {
            await UsageClaudeKeychainTool.read(
                service: testService, timeLimit: .seconds(600), runner: runner)
        }
        for await _ in runner.started { break }
        task.cancel()
        #expect(await task.value == .cancelled)
        #expect(runner.handles.map(\.isRunning) == [false])
    }

    @Test("A cancelled refresh starts no second read inside the gate and is not a failure")
    func cancelledRefresh() async {
        let store = UsageCredentialStore(servicePrefix: "test.\(UUID().uuidString)")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(
            await store.refreshClaudeKeychainCredential(now: now, keychainReader: { .cancelled })
                == nil)
        #expect(!(await store.claimKeychainRefresh(for: .claude, now: now.addingTimeInterval(60))))
        #expect(
            await store.claimKeychainRefresh(
                for: .claude,
                now: now.addingTimeInterval(UsageCredentialStore.keychainRefreshInterval)))
    }
}
