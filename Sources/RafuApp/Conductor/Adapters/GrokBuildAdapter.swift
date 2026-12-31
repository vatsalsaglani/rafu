import Darwin
import Foundation
import RafuCore
import Synchronization

/// xAI's Grok Build (`grok`) adapter. Grok Build took the place of the
/// Cursor CLI: on a 2.x install `cursor-agent`, `agent` and `grok` are the
/// same program. Rafu starts `grok` only in a visible terminal (the Agent
/// Terminal sheet or an Ensemble terminal node). No headless role run is
/// verified, so `invocation(...)` always fails closed.
///
/// Verified against `grok` 2.0.13 on 2026-12-07:
///
/// - `--version` prints `grok 2.0.13 (<commit>, public <n>) [unified]`. An
///   old Cursor build prints a date version (`2026.07.23-e383d2b`), so it
///   reads as not installed.
/// - `whoami --format json` prints one JSON object with `isAuthenticated`;
///   the object also holds the user's name and email, so only the Boolean
///   is read, and the output is never kept, shown or logged. Not signed in
///   prints `Not logged in: <reason>`.
/// - `models` prints two lines of text, then one `  - <id>` row for each
///   model and `  * <id> (default)` for the default.
///
/// The kernel process name of `grok` is `agent-host-<version>-<platform>`;
/// only `argv[0]` is `grok`. See `AgentIdentityMatcher` and the hook
/// helper's ancestor rule.
nonisolated struct GrokBuildAdapter: ConductorCLIAdapter {
    let id = ConductorCLIID.grokBuild
    let defaultEnabled = true
    /// `grok models` answers headlessly, on stdin `/dev/null`, under Rafu's
    /// minimal probe environment. It needs the network and a sign-in, so it
    /// runs only on the user's explicit refresh action.
    let supportsModelDiscovery = true

    /// Fallback only — `discoverModels()` returns the account's live list.
    /// Every id here was read verbatim from `grok models` (2.0.13,
    /// 2026-12-07). The display name is the id.
    static let curatedModelChoices = [
        "grok-4.7", "grok-4.6", "composer-2.5", "claude-opus-5-5", "gpt-6.2-sol",
    ].map { ConductorModelChoice(id: $0, displayName: $0, source: .curated) }

    static let notAuthenticatedHint = "run `grok login` in a terminal"

    /// The program names Rafu looks for, in order. `cursor-agent` is the
    /// same program on a 2.x install.
    static let executableNames = ["grok", "cursor-agent"]

    static let maximumModelOutputBytes = 256 * 1_024
    static let maximumModelRows = 512
    static let maximumModelIDBytes = 256

    private static let outputLimit = 32 * 1_024

    private let cache: GrokBuildExecutableCache
    private let currentPath: String?
    private let timeout: Duration
    private let modelTimeout: Duration

    init(
        currentPath: String? = Self.currentProcessPath(),
        timeout: Duration = .seconds(3),
        // The listing goes over the network, and it is an explicit user
        // action, so it gets a longer but still bounded budget.
        modelTimeout: Duration = .seconds(10),
        cachedExecutableURL: URL? = nil
    ) {
        self.currentPath = currentPath
        self.timeout = timeout
        self.modelTimeout = modelTimeout
        cache = GrokBuildExecutableCache(initialURL: cachedExecutableURL)
    }

    func probe() async -> AdapterProbe {
        guard !Task.isCancelled else { return .notInstalled }
        guard let executableURL = Self.findExecutable(currentPath: currentPath) else {
            return .notInstalled
        }
        guard
            let versionResult = await GrokBuildProbeProcess.run(
                executableURL: executableURL,
                arguments: ["--version"],
                environment: Self.probeEnvironment(for: executableURL),
                timeout: timeout,
                outputLimit: Self.outputLimit,
                resourceName: "Grok Build version probe")
        else {
            return .notInstalled
        }
        guard !Task.isCancelled else { return .notInstalled }
        let probe = Self.classifyProbe(executableURL: executableURL, versionResult: versionResult)
        if probe.installed {
            cache.store(executableURL)
        }
        return probe
    }

    /// Runs `grok whoami --format json` and reads only `isAuthenticated`.
    func authStatus() async -> AdapterAuthStatus {
        guard !Task.isCancelled else { return .unknown() }
        guard let executableURL = cache.load() ?? Self.findExecutable(currentPath: currentPath)
        else {
            return .unknown()
        }
        guard
            let result = await GrokBuildProbeProcess.run(
                executableURL: executableURL,
                arguments: ["whoami", "--format", "json"],
                environment: Self.probeEnvironment(for: executableURL),
                timeout: timeout,
                outputLimit: Self.outputLimit,
                resourceName: "Grok Build sign-in probe")
        else {
            return .unknown()
        }
        return Self.classifyAuthStatus(output: result.output, timedOut: result.timedOut)
    }

    func curatedModels() -> [ConductorModelChoice] { Self.curatedModelChoices }

    /// Runs `grok models`. Bounded output, bounded timeout, stdin on
    /// `/dev/null`, and the curated list for every failure: a listing that
    /// could not run must never show as an empty list.
    func discoverModels() async -> [ConductorModelChoice]? {
        guard let executableURL = cache.load() ?? Self.findExecutable(currentPath: currentPath)
        else {
            return curatedModels()
        }
        guard
            let result = await GrokBuildProbeProcess.run(
                executableURL: executableURL,
                arguments: ["models"],
                environment: Self.probeEnvironment(for: executableURL),
                timeout: modelTimeout,
                outputLimit: Self.maximumModelOutputBytes,
                resourceName: "Grok Build model listing"),
            result.succeeded,
            let parsed = Self.parseDiscoveredModels(result.output)
        else {
            return curatedModels()
        }
        return parsed
    }

    /// Parses `grok models`.
    ///
    /// Verified shape (`grok` 2.0.13):
    ///
    /// ```text
    /// You are logged in with cursor.com.
    /// Available models:
    ///   * grok-4.7 (default)
    ///   - grok-4.6
    ///   …
    /// ```
    ///
    /// Only rows `^\s+[-*] <id>( \(default\))?$` are kept; the id `default`
    /// is skipped. Returns `nil` when nothing parsed, which the caller
    /// answers with the curated list.
    static func parseDiscoveredModels(_ output: String) -> [ConductorModelChoice]? {
        guard !output.isEmpty, output.utf8.count <= maximumModelOutputBytes else { return nil }

        let lines = stripANSI(output).split(whereSeparator: \.isNewline)
        guard !lines.isEmpty, lines.count <= maximumModelRows else { return nil }

        let allowedPunctuation = CharacterSet(charactersIn: "-._/@:+")
        var seen = Set<String>()
        var choices: [ConductorModelChoice] = []
        choices.reserveCapacity(lines.count)

        for line in lines {
            guard let id = modelID(inRow: line),
                id != "default",
                id.utf8.count <= maximumModelIDBytes,
                id.unicodeScalars.allSatisfy({
                    $0.isASCII
                        && (CharacterSet.alphanumerics.contains($0)
                            || allowedPunctuation.contains($0))
                }),
                seen.insert(id).inserted
            else { continue }
            choices.append(ConductorModelChoice(id: id, displayName: id, source: .discovered))
        }

        return choices.isEmpty ? nil : choices
    }

    /// The id of one model row (`  - <id>` or `  * <id> (default)`), or
    /// `nil` for every other line. The row must be indented.
    private static func modelID(inRow line: Substring) -> String? {
        guard let first = line.first, first == " " || first == "\t" else { return nil }
        let body = line.drop(while: { $0 == " " || $0 == "\t" })
        guard let marker = body.first, marker == "-" || marker == "*" else { return nil }
        let rest = body.dropFirst()
        guard rest.first == " " else { return nil }
        var id = rest.dropFirst()
        if id.hasSuffix(" (default)") {
            id = id.dropLast(" (default)".count)
        }
        guard !id.isEmpty, !id.contains(where: \.isWhitespace) else { return nil }
        return String(id)
    }

    /// No headless role run for `grok` is verified, and no caller needs one.
    /// Fails closed for every autonomy: a role run that reached this adapter
    /// must fail the step, never run `grok` with a guessed argument vector.
    func invocation(
        prompt: String,
        model: String,
        autonomy: ConductorAutonomy,
        workingDirectory: URL,
        runDirectory: URL,
        handoffDirectory: URL
    ) -> AdapterInvocation {
        invocationForLaunch(
            ConductorStubInvocation.placeholder(
                runDirectory: runDirectory, handoffDirectory: handoffDirectory),
            autonomy: autonomy)
    }

    /// Installed only when `--version` ran and its first line starts with
    /// `grok `. An old Cursor build (a date version) or a failed run reads
    /// as not installed.
    static func classifyProbe(
        executableURL: URL, versionResult: GrokBuildProbeProcessResult
    ) -> AdapterProbe {
        guard versionResult.succeeded, let version = parsedVersion(versionResult.output),
            isGrokVersion(version)
        else { return .notInstalled }
        return AdapterProbe(installed: true, executableURL: executableURL, version: version)
    }

    /// Whether the first line of `--version` names Grok Build.
    static func isGrokVersion(_ line: String) -> Bool {
        line.hasPrefix("grok ")
    }

    /// Reads only the Boolean `isAuthenticated` of `whoami --format json`.
    /// Nothing else of the output is kept: it holds the user's name and
    /// email.
    static func classifyAuthStatus(output: String, timedOut: Bool = false) -> AdapterAuthStatus {
        guard !timedOut else { return .unknown() }
        let plain = stripANSI(output)
        if plain.split(whereSeparator: \.isNewline).contains(where: {
            $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("not logged in")
        }) {
            return .notAuthenticated(hint: notAuthenticatedHint)
        }
        guard let open = plain.firstIndex(of: "{"), let close = plain.lastIndex(of: "}"),
            open < close,
            let object = try? JSONSerialization.jsonObject(
                with: Data(plain[open...close].utf8)) as? [String: Any],
            let flag = object["isAuthenticated"] as? Bool
        else { return .unknown() }
        return flag ? .authenticated : .notAuthenticated(hint: notAuthenticatedHint)
    }

    static func findExecutable(
        currentPath: String?,
        fileManager: FileManager = .default
    ) -> URL? {
        let combinedPath = [
            currentPath.map(RafuConductorEnvironment.withoutLauncherFolders),
            RafuConductorEnvironment.discoverySearchPath(),
        ]
        .compactMap(\.self)
        .joined(separator: ":")
        let directories = combinedPath.split(separator: ":", omittingEmptySubsequences: true)
            .map(String.init)
        for name in executableNames {
            var visited = Set<String>()
            for directory in directories {
                guard directory.hasPrefix("/"), visited.insert(directory).inserted else {
                    continue
                }
                let candidate = URL(fileURLWithPath: directory, isDirectory: true)
                    .appendingPathComponent(name, isDirectory: false)
                    .standardizedFileURL
                if fileManager.isExecutableFile(atPath: candidate.path) {
                    return candidate
                }
            }
        }
        return nil
    }

    /// `HOME`, `PATH` and `RAFU_AGENT_EVENTS_IGNORE=1`. No credential, no
    /// terminal state; the ignore key keeps a hook of the probe out of the
    /// activity list.
    static func probeEnvironment(for executableURL: URL) -> [String: String] {
        [
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            RafuConductorEnvironment.path: childPath(for: executableURL),
            AgentHookHelperPolicy.ignoreEventsKey: "1",
        ]
    }

    private static func currentProcessPath() -> String? {
        guard let path = getenv("PATH") else { return nil }
        return String(cString: path)
    }

    private static func childPath(for executableURL: URL) -> String {
        let executableDirectory = executableURL.deletingLastPathComponent().standardizedFileURL.path
        let curatedDirectories = Set(
            RafuConductorEnvironment.curatedPath
                .split(separator: ":", omittingEmptySubsequences: true)
                .map(String.init))
        if curatedDirectories.contains(executableDirectory) {
            return RafuConductorEnvironment.curatedPath
        }
        return "\(executableDirectory):\(RafuConductorEnvironment.curatedPath)"
    }

    private static func parsedVersion(_ output: String) -> String? {
        stripANSI(output)
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
    }

    /// ICU regular expressions do not read Swift's `\u{…}` escape, so the
    /// pattern is `\x1B` (ICU's form) inside a raw string.
    private static func stripANSI(_ value: String) -> String {
        value.replacingOccurrences(
            of: #"\x1B\[[0-?]*[ -/]*[@-~]"#,
            with: "",
            options: .regularExpression)
    }
}

nonisolated struct GrokBuildProbeProcessResult: Equatable, Sendable {
    let exitCode: Int32
    let output: String
    let timedOut: Bool

    var succeeded: Bool { exitCode == 0 && !timedOut }
}

private nonisolated final class GrokBuildExecutableCache: Sendable {
    private let storage: Mutex<URL?>

    init(initialURL: URL?) {
        storage = Mutex(initialURL)
    }

    func load() -> URL? {
        storage.withLock { $0 }
    }

    func store(_ url: URL) {
        storage.withLock { $0 = url }
    }
}

private nonisolated final class GrokBuildProbeCancellation: Sendable {
    private let state = Mutex((pid: pid_t?.none, cancelled: false))

    func install(pid: pid_t) {
        let shouldTerminate = state.withLock { state in
            state.pid = pid
            return state.cancelled
        }
        if shouldTerminate {
            Darwin.kill(pid, SIGTERM)
        }
    }

    func clear() {
        state.withLock { $0.pid = nil }
    }

    func cancel() {
        let pid = state.withLock { state in
            state.cancelled = true
            return state.pid
        }
        if let pid {
            Darwin.kill(pid, SIGTERM)
        }
    }
}

private nonisolated final class GrokBuildBoundedOutput: Sendable {
    private let limit: Int
    private let storage = Mutex(Data())

    init(limit: Int) {
        self.limit = limit
    }

    func append(_ data: Data) {
        storage.withLock { stored in
            guard stored.count < limit else { return }
            stored.append(data.prefix(limit - stored.count))
        }
    }

    func string() -> String {
        storage.withLock { String(decoding: $0, as: UTF8.self) }
    }
}

private nonisolated enum GrokBuildProbeProcess {
    @concurrent
    static func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String],
        timeout: Duration,
        outputLimit: Int,
        resourceName: String
    ) async -> GrokBuildProbeProcessResult? {
        let cancellation = GrokBuildProbeCancellation()
        return await withTaskCancellationHandler {
            guard !Task.isCancelled else { return nil }

            let process = Process()
            let stdout = Pipe()
            let stderr = Pipe()
            let output = GrokBuildBoundedOutput(limit: outputLimit)
            process.executableURL = executableURL
            process.arguments = arguments
            process.environment = environment
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = stdout
            process.standardError = stderr
            stdout.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                // Empty at the end of the output: without this the handler runs
                // again at once, in a loop, until the process is gone.
                guard !data.isEmpty else {
                    handle.readabilityHandler = nil
                    return
                }
                output.append(data)
            }
            stderr.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                // Empty at the end of the output: without this the handler runs
                // again at once, in a loop, until the process is gone.
                guard !data.isEmpty else {
                    handle.readabilityHandler = nil
                    return
                }
                output.append(data)
            }

            do {
                try process.run()
            } catch {
                stdout.fileHandleForReading.readabilityHandler = nil
                stderr.fileHandleForReading.readabilityHandler = nil
                return nil
            }

            let registryID = UUID()
            let pid = process.processIdentifier
            cancellation.install(pid: pid)
            await ProcessResourceRegistry.shared.register(
                id: registryID, name: resourceName, kind: .other, pid: pid)

            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: timeout)
            var timedOut = false
            do {
                while process.isRunning {
                    try Task.checkCancellation()
                    if clock.now >= deadline {
                        timedOut = true
                        terminate(process, pid: pid)
                        break
                    }
                    try await Task.sleep(for: .milliseconds(10))
                }
            } catch {
                terminate(process, pid: pid)
            }
            if process.isRunning {
                terminate(process, pid: pid)
            }

            stdout.fileHandleForReading.readabilityHandler = nil
            stderr.fileHandleForReading.readabilityHandler = nil
            output.append(stdout.fileHandleForReading.readDataToEndOfFile())
            output.append(stderr.fileHandleForReading.readDataToEndOfFile())
            cancellation.clear()
            await ProcessResourceRegistry.shared.unregister(id: registryID)

            guard !Task.isCancelled else { return nil }
            return GrokBuildProbeProcessResult(
                exitCode: process.terminationStatus,
                output: output.string(),
                timedOut: timedOut)
        } onCancel: {
            cancellation.cancel()
        }
    }

    private static func terminate(_ process: Process, pid: pid_t) {
        if process.isRunning {
            Darwin.kill(pid, SIGTERM)
        }
        for _ in 0..<20 where process.isRunning {
            usleep(10_000)
        }
        if process.isRunning {
            Darwin.kill(pid, SIGKILL)
        }
    }
}
