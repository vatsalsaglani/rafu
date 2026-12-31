import Darwin
import Foundation
import Synchronization

/// Antigravity CLI (`agy`) adapter. Rafu starts `agy` only in a visible
/// terminal (the Agent Terminal sheet or an Ensemble terminal node). No
/// headless role run is verified for `agy`, so `invocation(...)` always fails
/// closed.
///
/// Verified against `agy` 1.5.20 on 2026-11-29: `--version` prints one line
/// (`1.5.20`); `--help` lists `-i`/`--prompt-interactive`, `--model` and
/// `--conversation`; `agy models` prints one `<slug>\t<label>` row for each
/// model on standard output, after a "Fetching available models..." status
/// line on standard error. There is no auth-status command, and Rafu reads no
/// credential file.
nonisolated struct AntigravityAdapter: ConductorCLIAdapter {
    let id = ConductorCLIID.antigravity
    let defaultEnabled = true
    /// `agy models` answers headlessly, on stdin `/dev/null`, under Rafu's
    /// minimal probe environment. It needs the network and a sign-in, so it
    /// runs only on the user's explicit refresh action.
    let supportsModelDiscovery = true

    /// Fallback only — `discoverModels()` returns the account's live list.
    /// Every slug and label here was read verbatim from `agy models` (1.5.20,
    /// 2026-11-29). A slug carries its effort (`…-high`), so the picker shows
    /// it as it is.
    static let curatedModelChoices = [
        ConductorModelChoice(
            id: "gemini-4-neon-high", displayName: "Gemini 4 Neon (High)", source: .curated),
        ConductorModelChoice(
            id: "gemini-4-carbon-medium", displayName: "Gemini 4 Carbon (Medium)",
            source: .curated),
        ConductorModelChoice(
            id: "gemini-3.8-flash-medium", displayName: "Gemini 3.8 Flash (Medium)",
            source: .curated),
        ConductorModelChoice(
            id: "claude-opus-5-5-medium", displayName: "Claude Opus 5.5 (Medium)",
            source: .curated),
        ConductorModelChoice(
            id: "claude-sonnet-5-5-medium", displayName: "Claude Sonnet 5.5 (Medium)",
            source: .curated),
        ConductorModelChoice(
            id: "gpt-oss-120b-medium", displayName: "GPT-OSS 120B (Medium)", source: .curated),
    ]

    /// The 1.5.20 list is 27 rows and about 1 KB. The caps are far above
    /// that, so a format change cannot stream unbounded output into the app.
    static let maximumModelOutputBytes = 64 * 1_024
    static let maximumModelRows = 512
    static let maximumModelIDBytes = 256
    static let maximumModelDisplayNameBytes = 256

    private static let outputLimit = 32 * 1_024
    /// Keys that would hand `agy` a credential. Rafu never sets them; the
    /// probe environment is `HOME` + `PATH` only.
    private static let credentialEnvironmentKeys = [
        "GEMINI_API_KEY",
        "GOOGLE_API_KEY",
        "GOOGLE_APPLICATION_CREDENTIALS",
    ]

    private let cache: AntigravityExecutableCache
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
        cache = AntigravityExecutableCache(initialURL: cachedExecutableURL)
    }

    func probe() async -> AdapterProbe {
        guard !Task.isCancelled else { return .notInstalled }
        guard let executableURL = Self.findExecutable(currentPath: currentPath) else {
            return .notInstalled
        }

        let environment = Self.probeEnvironment(for: executableURL)
        guard
            let versionResult = await AntigravityProbeProcess.run(
                executableURL: executableURL,
                arguments: ["--version"],
                environment: environment,
                timeout: timeout,
                outputLimit: Self.outputLimit,
                resourceName: "Antigravity version probe")
        else {
            return Task.isCancelled
                ? .notInstalled
                : AdapterProbe(installed: true, executableURL: executableURL, version: nil)
        }
        guard !Task.isCancelled else { return .notInstalled }

        let helpResult = await AntigravityProbeProcess.run(
            executableURL: executableURL,
            arguments: ["--help"],
            environment: environment,
            timeout: timeout,
            outputLimit: Self.outputLimit,
            resourceName: "Antigravity help probe")
        guard !Task.isCancelled else { return .notInstalled }

        let probe = Self.classifyProbe(
            executableURL: executableURL,
            versionResult: versionResult,
            helpResult: helpResult)
        if versionResult.succeeded,
            let helpResult,
            helpResult.succeeded,
            Self.helpSupportsInteractiveLaunch(helpResult.output)
        {
            cache.store(executableURL)
        }
        return probe
    }

    /// `agy` has no non-interactive auth-status command. Rafu does not infer
    /// a sign-in by opening `~/.gemini` files or reading key variables; the
    /// CLI itself is the authority.
    func authStatus() async -> AdapterAuthStatus { .unknown() }

    func curatedModels() -> [ConductorModelChoice] { Self.curatedModelChoices }

    /// Runs `agy models`. Bounded output, bounded timeout, stdin on
    /// `/dev/null`, and the curated list for every failure: a listing that
    /// could not run must never show as an empty list, and this never
    /// returns `nil` (the capability test runs on Macs with no `agy`).
    func discoverModels() async -> [ConductorModelChoice]? {
        guard let executableURL = cache.load() ?? Self.findExecutable(currentPath: currentPath)
        else {
            return curatedModels()
        }
        guard
            let result = await AntigravityProbeProcess.run(
                executableURL: executableURL,
                arguments: ["models"],
                environment: Self.probeEnvironment(for: executableURL),
                timeout: modelTimeout,
                outputLimit: Self.maximumModelOutputBytes,
                resourceName: "Antigravity model listing"),
            result.succeeded,
            let parsed = Self.parseDiscoveredModels(result.output)
        else {
            return curatedModels()
        }
        return parsed
    }

    /// Parses `agy models`.
    ///
    /// Verified shape (`agy` 1.5.20, 28 lines with standard error merged):
    ///
    /// ```text
    /// Fetching available models...
    /// gemini-4-neon-high<TAB>Gemini 4 Neon (High)
    /// …
    /// gpt-oss-120b-medium<TAB>GPT-OSS 120B (Medium)
    /// ```
    ///
    /// Only `<slug><TAB><label>` rows are kept; every line with no tab (the
    /// status line, any future prose) is dropped. Returns `nil` when nothing
    /// parsed, which the caller answers with the curated list.
    static func parseDiscoveredModels(_ output: String) -> [ConductorModelChoice]? {
        guard !output.isEmpty, output.utf8.count <= maximumModelOutputBytes else { return nil }

        let lines = stripANSI(output).split(whereSeparator: \.isNewline)
        guard !lines.isEmpty, lines.count <= maximumModelRows else { return nil }

        let allowedPunctuation = CharacterSet(charactersIn: "-._/@:+")
        var seen = Set<String>()
        var choices: [ConductorModelChoice] = []
        choices.reserveCapacity(lines.count)

        for line in lines {
            guard let separator = line.firstIndex(of: "\t") else { continue }
            let id = String(line[line.startIndex..<separator])
                .trimmingCharacters(in: .whitespaces)
            let displayName = String(line[line.index(after: separator)...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty,
                !displayName.isEmpty,
                id.utf8.count <= maximumModelIDBytes,
                displayName.utf8.count <= maximumModelDisplayNameBytes,
                id.unicodeScalars.allSatisfy({
                    $0.isASCII
                        && (CharacterSet.alphanumerics.contains($0)
                            || allowedPunctuation.contains($0))
                }),
                seen.insert(id).inserted
            else { continue }
            choices.append(
                ConductorModelChoice(id: id, displayName: displayName, source: .discovered))
        }

        return choices.isEmpty ? nil : choices
    }

    /// No headless role run for `agy` is verified, and no caller needs one.
    /// Fails closed for every autonomy: a role run that reached this adapter
    /// must fail the step, never run `agy` with a guessed argument vector.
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

    static func classifyProbe(
        executableURL: URL,
        versionResult: AntigravityProbeProcessResult,
        helpResult: AntigravityProbeProcessResult?
    ) -> AdapterProbe {
        let version = versionResult.succeeded ? parsedVersion(versionResult.output) : nil
        return AdapterProbe(
            installed: true,
            executableURL: executableURL,
            version: version)
    }

    /// The interactive launch Rafu uses needs `-i` (first prompt), `--model`
    /// and `--conversation` (resume).
    static func helpSupportsInteractiveLaunch(_ output: String) -> Bool {
        let plain = stripANSI(output)
        let hasShortPromptFlag = plain.split(whereSeparator: \.isNewline).contains { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            return trimmed == "-i" || trimmed.hasPrefix("-i ") || trimmed.hasPrefix("-i,")
                || trimmed.hasPrefix("-i\t")
        }
        return hasShortPromptFlag
            && ["--model", "--conversation"].allSatisfy { plain.contains($0) }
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
        var visited = Set<String>()
        for component in combinedPath.split(separator: ":", omittingEmptySubsequences: true) {
            let directory = String(component)
            guard directory.hasPrefix("/"), visited.insert(directory).inserted else { continue }
            let candidate = URL(fileURLWithPath: directory, isDirectory: true)
                .appendingPathComponent("agy", isDirectory: false)
                .standardizedFileURL
            if fileManager.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    static func probeEnvironment(for executableURL: URL) -> [String: String] {
        [
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            RafuConductorEnvironment.path: childPath(for: executableURL),
        ]
    }

    static func containsCredentialEnvironmentKey(_ environment: [String: String]) -> Bool {
        !Set(environment.keys).isDisjoint(with: credentialEnvironmentKeys)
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

nonisolated struct AntigravityProbeProcessResult: Equatable, Sendable {
    let exitCode: Int32
    let output: String
    let timedOut: Bool

    var succeeded: Bool { exitCode == 0 && !timedOut }
}

private nonisolated final class AntigravityExecutableCache: Sendable {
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

private nonisolated final class AntigravityProbeCancellation: Sendable {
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

private nonisolated final class AntigravityBoundedOutput: Sendable {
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

private nonisolated enum AntigravityProbeProcess {
    @concurrent
    static func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String],
        timeout: Duration,
        outputLimit: Int,
        resourceName: String
    ) async -> AntigravityProbeProcessResult? {
        let cancellation = AntigravityProbeCancellation()
        return await withTaskCancellationHandler {
            guard !Task.isCancelled else { return nil }

            let process = Process()
            let stdout = Pipe()
            let stderr = Pipe()
            let output = AntigravityBoundedOutput(limit: outputLimit)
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
            return AntigravityProbeProcessResult(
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
