import Darwin
import Foundation
import RafuCore
import os

/// Reads Grok Build plan usage with a hidden `grok usage --json` run. This is
/// the first strategy of the `grokBuild` provider and wins when `grok` is
/// installed and the user pressed Connect.
///
/// The run is fixed (the decision record about a hidden `grok usage --json`
/// run for the Grok Build usage card): `grok` by its path in the curated
/// search path, arguments exactly `["usage", "--json"]`, standard input
/// `/dev/null`, a private empty folder of Rafu as the working folder, and an
/// environment of `PATH`, `HOME`, `USER`, `LOGNAME` and
/// `RAFU_AGENT_EVENTS_IGNORE=1`. No user text, file, Rafu-held credential or
/// `RAFU_CANVAS_*` value goes to the process. At most one run in 15 minutes,
/// one at a time, 15 s and 4 KB at most. The command starts Grok's own
/// background service for about 3 seconds and stops it at exit.
///
/// It reuses the hidden process runner of the meeting agent
/// (`MeetingAgentProcessRunning`): process-group end (SIGTERM, then SIGKILL
/// after 2 s, and SIGKILL of the group when the root ends, because Grok's
/// supervisor shell ignores SIGTERM), the quit path and the test seam.
nonisolated struct GrokBuildCLIUsageStrategy: UsageFetchStrategy {
    let id = "grok-build.cli-usage"

    typealias Locate = @Sendable () -> URL?

    /// The marker that tells Rafu's own agent-event hook helper to do
    /// nothing for this run, so it never makes a ghost session.
    static let ignoreEventsKey = "RAFU_AGENT_EVENTS_IGNORE"
    static let arguments = ["usage", "--json"]
    static let defaultTimeLimit: Duration = .seconds(15)

    private let locate: Locate
    private let runner: any MeetingAgentProcessRunning
    private let gate: GrokBuildUsageRunGate
    private let folder: URL
    private let timeLimit: Duration
    private let environment: @Sendable () -> [String: String]
    private let hasConsent: @Sendable () -> Bool

    init(
        locate: @escaping Locate = { GrokBuildCLILocator.locate() },
        runner: any MeetingAgentProcessRunning = MeetingAgentSystemProcessRunner(),
        gate: GrokBuildUsageRunGate = .shared,
        folder: URL = GrokBuildUsageRunFolder.defaultURL,
        timeLimit: Duration = Self.defaultTimeLimit,
        environment: @escaping @Sendable () -> [String: String] = {
            GrokBuildCLIUsageStrategy.makeEnvironment()
        },
        hasConsent: @escaping @Sendable () -> Bool = {
            UsageNetworkConsentStore().hasConsent(for: .grokBuild)
        }
    ) {
        self.locate = locate
        self.runner = runner
        self.gate = gate
        self.folder = folder
        self.timeLimit = timeLimit
        self.environment = environment
        self.hasConsent = hasConsent
    }

    /// The four keys of each hidden agent run plus the ignore marker.
    static func makeEnvironment() -> [String: String] {
        var environment = MeetingAgentEnvironment.make()
        environment[ignoreEventsKey] = "1"
        return environment
    }

    /// A file check only. Connect calls this before the consent exists, so it
    /// must never start a process and must not need the consent.
    func isAvailable(_ context: UsageFetchContext) async -> Bool {
        locate() != nil
    }

    func fetch(_ context: UsageFetchContext) async throws -> UsageSnapshot {
        // The registry reader already skips a provider that has no consent;
        // this check keeps a process from starting if another caller asks.
        guard hasConsent() else { throw GrokBuildCLIUsageError.notConnected }
        guard let executable = locate() else { throw GrokBuildCLIUsageError.notFound }
        let spec = MeetingAgentProcessSpec(
            executableURL: executable,
            arguments: Self.arguments,
            environment: environment(),
            currentDirectoryURL: folder,
            standardInput: nil)
        let runner = runner
        let timeLimit = timeLimit
        let reading = try await gate.reading(now: context.now) {
            try await GrokBuildUsageRun.run(spec: spec, runner: runner, timeLimit: timeLimit)
        }
        return UsageSnapshot(
            providerID: .grokBuild,
            windows: reading.windows,
            costLine: reading.costLine,
            identity: nil,
            source: .localReport)
    }

    /// No consent or no `grok`: nothing started, so the token and cookie
    /// strategies may still serve a Mac that has them. A read that started
    /// and failed never falls back: the user connected the card for the
    /// `grok` run only.
    func shouldFallback(on error: Error) -> Bool {
        guard let error = error as? GrokBuildCLIUsageError else { return false }
        return error == .notConnected || error == .notFound
    }
}

/// One run at a time, at most one start in `minimumInterval`, and the result
/// of the last run. The clock is the `now` of the fetch context, so tests
/// need no sleep. Rafu and Rafu Lightning each have their own gate. The
/// interval is 15 minutes: the quota is for a week, and each run starts
/// Grok's service and leaves a lock file in its folder.
actor GrokBuildUsageRunGate {
    static let shared = GrokBuildUsageRunGate()
    static let defaultInterval: TimeInterval = 900

    private let minimumInterval: TimeInterval
    private let onJoin: (@Sendable () -> Void)?
    private var lastStart: Date?
    private var lastResult: Result<GrokBuildUsageReading, any Error>?
    private var inFlight: Task<GrokBuildUsageReading, any Error>?

    /// `onJoin` is a test seam: it runs when a caller joins a run in flight.
    init(
        minimumInterval: TimeInterval = GrokBuildUsageRunGate.defaultInterval,
        onJoin: (@Sendable () -> Void)? = nil
    ) {
        self.minimumInterval = minimumInterval
        self.onJoin = onJoin
    }

    /// Joins the run in flight; inside the floor returns the result of the
    /// last run (a failure throws again; the refresh model keeps the last good
    /// value as stale); else starts `run` and keeps its result.
    func reading(
        now: Date, run: @escaping @Sendable () async throws -> GrokBuildUsageReading
    ) async throws -> GrokBuildUsageReading {
        if let inFlight {
            onJoin?()
            return try await inFlight.value
        }
        if let lastStart, let lastResult {
            let elapsed = now.timeIntervalSince(lastStart)
            if elapsed >= 0, elapsed < minimumInterval {
                return try lastResult.get()
            }
        }
        lastStart = now
        let task = Task { try await run() }
        inFlight = task
        let result = await withTaskCancellationHandler {
            await task.result
        } onCancel: {
            task.cancel()
        }
        inFlight = nil
        lastResult = result
        return try result.get()
    }
}

/// The run itself: start, read at most `maximumBytes + 1` bytes, end on the
/// time limit or on cancellation, then parse. Logs only the state and the
/// exit code, never the output.
nonisolated enum GrokBuildUsageRun {
    private static let log = Logger(subsystem: "dev.vatsalsaglani.rafu", category: "usage")

    private enum Outcome: Sendable {
        case finished(Data, MeetingAgentTermination)
        case tooLong
        case timedOut
        case cancelled
    }

    static func run(
        spec: MeetingAgentProcessSpec,
        runner: any MeetingAgentProcessRunning,
        timeLimit: Duration
    ) async throws -> GrokBuildUsageReading {
        do {
            let reading = try await runChecked(spec: spec, runner: runner, timeLimit: timeLimit)
            log.info("Grok Build usage run: state=ok exit=0")
            return reading
        } catch let error as GrokBuildCLIUsageError {
            if case .failed(let code) = error {
                log.info("Grok Build usage run: state=failed exit=\(code, privacy: .public)")
            } else {
                log.info("Grok Build usage run: state=\(error.logState, privacy: .public)")
            }
            throw error
        } catch is CancellationError {
            log.info("Grok Build usage run: state=cancelled")
            throw CancellationError()
        } catch {
            // `Process.run()` failed; its description can name a path.
            log.info("Grok Build usage run: state=start-failed")
            throw error
        }
    }

    private static func runChecked(
        spec: MeetingAgentProcessSpec,
        runner: any MeetingAgentProcessRunning,
        timeLimit: Duration
    ) async throws -> GrokBuildUsageReading {
        try Task.checkCancellation()
        try GrokBuildUsageRunFolder.prepare(spec.currentDirectoryURL)
        let handle = try runner.start(spec)
        let outcome = await withTaskCancellationHandler {
            await race(handle: handle, timeLimit: timeLimit)
        } onCancel: {
            handle.terminate()
        }
        switch outcome {
        case .cancelled:
            handle.terminate()
            _ = await handle.termination()
            throw CancellationError()
        case .timedOut:
            handle.terminate()
            _ = await handle.termination()
            throw GrokBuildCLIUsageError.timeout
        case .tooLong:
            handle.terminate()
            _ = await handle.termination()
            throw GrokBuildCLIUsageError.badOutput
        case .finished(let data, let termination):
            guard termination.exitCode == 0 else {
                throw GrokBuildCLIUsageError.failed(termination.exitCode)
            }
            return try GrokBuildUsageReport.reading(from: data)
        }
    }

    /// The first of: the process ends, the output is too long, the time limit.
    private static func race(
        handle: any MeetingAgentProcessHandle, timeLimit: Duration
    ) async -> Outcome {
        await withTaskGroup(of: Outcome.self) { group in
            group.addTask {
                var data = Data()
                for await chunk in handle.output {
                    data.append(chunk)
                    if data.count > GrokBuildUsageReport.maximumBytes { return .tooLong }
                }
                if Task.isCancelled { return .cancelled }
                return .finished(data, await handle.termination())
            }
            group.addTask {
                do {
                    try await Task.sleep(for: timeLimit, clock: .continuous)
                    return .timedOut
                } catch {
                    return .cancelled
                }
            }
            let first = await group.next() ?? .cancelled
            group.cancelAll()
            // Each child returns at once when cancelled, except the reader in
            // `handle.termination()`, which the caller's terminate() ends.
            if case .finished = first { return first }
            handle.terminate()
            return first
        }
    }
}

/// Finds `grok` as a regular, executable file in the curated search path, in
/// order, after symbolic links resolve. A `grok` in another folder is "not
/// available" for the hidden run. No shell, no `which`; the user's shell
/// `PATH` is never read.
///
/// The URL it returns is the one in the search folder (usually a symbolic
/// link), not the resolved file: the program is one binary that reads its
/// own `argv[0]` (`grok`), and the resolved file is named
/// `agent-host-<version>-<platform>`. The run that was checked live started
/// the link. Only `grok` is run: `cursor-agent` can be an old Cursor
/// program, which reads `usage --json` as a prompt.
nonisolated enum GrokBuildCLILocator {
    static let executableName = "grok"

    static func locate(
        directories: [String] = RafuConductorEnvironment.curatedPath.split(separator: ":").map(
            String.init)
    ) -> URL? {
        for directory in directories where directory.hasPrefix("/") {
            let candidate = URL(fileURLWithPath: directory, isDirectory: true)
                .appendingPathComponent(executableName, isDirectory: false)
            let resolved = candidate.resolvingSymlinksInPath()
            var info = stat()
            guard lstat(resolved.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
                FileManager.default.isExecutableFile(atPath: resolved.path)
            else { continue }
            return candidate
        }
        return nil
    }
}

/// The one fixed, private, empty working folder of the hidden run:
/// `<temporary folder>/GrokUsageRun-<app variant>/`, mode 0700. One fixed
/// folder (not a new one for each run), because `grok` can keep state for
/// each folder. The release app and Rafu Lightning use different folders.
nonisolated enum GrokBuildUsageRunFolder {
    static var defaultURL: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(
            "GrokUsageRun-\(RafuAppIdentity.current.executableName)", isDirectory: true)
    }

    /// Makes the folder when it is absent; then checks that it is a real
    /// folder (not a symbolic link), owned by this user, mode 0700, and empty.
    static func prepare(_ url: URL) throws(GrokBuildCLIUsageError) {
        if mkdir(url.path, 0o700) != 0, errno != EEXIST { throw .unsafeFolder }
        var info = stat()
        guard lstat(url.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
            info.st_uid == getuid(), chmod(url.path, 0o700) == 0
        else { throw .unsafeFolder }
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: url.path),
            entries.isEmpty
        else { throw .unsafeFolder }
    }
}
