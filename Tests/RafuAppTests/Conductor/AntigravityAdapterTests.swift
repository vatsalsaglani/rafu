import Foundation
import Testing

@testable import RafuApp

/// Fixture executables throughout: no test starts the developer's real `agy`.
@Suite("AntigravityAdapter")
struct AntigravityAdapterTests {
    @Test("Registry, identity and curated models stay honest")
    func registryAndModels() throws {
        let adapter = AntigravityAdapter(currentPath: "")

        #expect(adapter.id == .antigravity)
        #expect(ConductorCLIID.antigravity.displayName == "Antigravity")
        #expect(ConductorCLIID.allCases.last == .antigravity)
        #expect(ConductorAdapterRegistry.adapter(for: .antigravity) is AntigravityAdapter)
        #expect(adapter.defaultEnabled)
        #expect(adapter.supportsModelDiscovery)
        #expect(adapter.curatedModels().allSatisfy { $0.source == .curated })

        // Every curated slug and label was read from a real `agy models`.
        let listed = try #require(
            AntigravityAdapter.parseDiscoveredModels(AntigravityTranscriptFixtures.models))
        let listedNames = Dictionary(
            uniqueKeysWithValues: listed.map { ($0.id, $0.displayName) })
        for choice in adapter.curatedModels() {
            #expect(listedNames[choice.id] == choice.displayName, "\(choice.id) is not listed")
        }
    }

    @Test("The real `agy models` output parses to slug + label")
    func parsesModelsFixture() throws {
        let parsed = try #require(
            AntigravityAdapter.parseDiscoveredModels(AntigravityTranscriptFixtures.models))

        #expect(parsed.count == 27)
        #expect(parsed.first?.id == "gemini-4-neon-high")
        #expect(parsed.first?.displayName == "Gemini 4 Neon (High)")
        #expect(parsed.last?.id == "gpt-oss-120b-medium")
        #expect(parsed.last?.displayName == "GPT-OSS 120B (Medium)")
        #expect(parsed.contains { $0.id == "gemini-3.8-flash-medium" })
        // The status line has no tab and does not become a row.
        #expect(!parsed.contains { $0.id.contains("Fetching") || $0.displayName.contains("...") })
        #expect(parsed.allSatisfy { $0.source == .discovered })
    }

    @Test("Unusable listing lines are dropped, and nothing parsed gives nil")
    func rejectsUnusableOutput() {
        #expect(AntigravityAdapter.parseDiscoveredModels("") == nil)
        #expect(AntigravityAdapter.parseDiscoveredModels("Fetching available models...\n") == nil)
        // No tab: not a row.
        #expect(AntigravityAdapter.parseDiscoveredModels("gemini-4-neon-high Gemini\n") == nil)
        // Shell metacharacters in a slug are never forwarded to `--model`.
        #expect(AntigravityAdapter.parseDiscoveredModels("$(whoami)\tSneaky\n") == nil)
        // An empty label or slug is not a row.
        #expect(AntigravityAdapter.parseDiscoveredModels("gemini-4-neon-high\t\n") == nil)
        #expect(AntigravityAdapter.parseDiscoveredModels("\tLabel only\n") == nil)

        let longSlug = String(repeating: "a", count: AntigravityAdapter.maximumModelIDBytes + 1)
        let mixed = "\(longSlug)\tToo long\nok-model\tOK\nok-model\tDuplicate\n"
        let parsed = AntigravityAdapter.parseDiscoveredModels(mixed)
        #expect(parsed?.map(\.id) == ["ok-model"])
        #expect(parsed?.first?.displayName == "OK")

        // ANSI colour codes are removed before the rows are read.
        let coloured =
            "\u{001B}[2mFetching available models...\u{001B}[0m\n"
            + "\u{001B}[1mgemini-4-neon-high\u{001B}[0m\tGemini 4 Neon (High)\n"
        #expect(
            AntigravityAdapter.parseDiscoveredModels(coloured)?.map(\.id) == ["gemini-4-neon-high"])

        // Output larger than the cap is refused as a whole.
        let huge = String(
            repeating: "x", count: AntigravityAdapter.maximumModelOutputBytes + 1)
        #expect(AntigravityAdapter.parseDiscoveredModels(huge) == nil)
    }

    @Test("Discovery runs `models`, and every failure gives the curated list")
    func discoveryFallsBackToCurated() async throws {
        let listing = try makeExecutable(
            body: """
                if [ "$1" = models ]; then
                  echo 'Fetching available models...' >&2
                  printf 'gemini-4-neon-high\\tGemini 4 Neon (High)\\n'
                  printf 'gpt-oss-120b-medium\\tGPT-OSS 120B (Medium)\\n'
                  exit 0
                fi
                exit 64
                """)
        defer { try? FileManager.default.removeItem(at: listing.directory) }
        let listingAdapter = AntigravityAdapter(
            currentPath: "", cachedExecutableURL: listing.executable)
        let discovered = try #require(await listingAdapter.discoverModels())
        #expect(discovered.map(\.id) == ["gemini-4-neon-high", "gpt-oss-120b-medium"])

        let failing = try makeExecutable(body: "exit 3")
        defer { try? FileManager.default.removeItem(at: failing.directory) }
        let failingAdapter = AntigravityAdapter(
            currentPath: "", cachedExecutableURL: failing.executable)
        #expect(await failingAdapter.discoverModels() == failingAdapter.curatedModels())

        let empty = try makeExecutable(body: "echo 'Fetching available models...' >&2")
        defer { try? FileManager.default.removeItem(at: empty.directory) }
        let emptyAdapter = AntigravityAdapter(
            currentPath: "", cachedExecutableURL: empty.executable)
        #expect(await emptyAdapter.discoverModels() == emptyAdapter.curatedModels())

        let hanging = try makeExecutable(body: "while [ $SECONDS -lt 60 ]; do :; done")
        defer { try? FileManager.default.removeItem(at: hanging.directory) }
        let hangingAdapter = AntigravityAdapter(
            currentPath: "",
            modelTimeout: .milliseconds(25),
            cachedExecutableURL: hanging.executable)
        #expect(await hangingAdapter.discoverModels() == hangingAdapter.curatedModels())
    }

    @Test("With no usable `agy`, discovery still answers with the curated list")
    func discoveryWithNoBinary() async {
        // A cached path whose file is gone: the spawn fails, the answer is
        // the curated list, never nil and never empty.
        let gone = AntigravityAdapter(
            currentPath: "",
            cachedExecutableURL: URL(fileURLWithPath: "/nonexistent-rafu-\(UUID().uuidString)/agy"))
        #expect(await gone.discoverModels() == gone.curatedModels())
    }

    @Test("findExecutable finds `agy` on the given PATH")
    func findsExecutableOnPath() throws {
        let fixture = try makeExecutable(body: "exit 0")
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        #expect(
            AntigravityAdapter.findExecutable(currentPath: fixture.directory.path)
                == fixture.executable.standardizedFileURL)
    }

    @Test("Version and help fixtures classify the installed CLI")
    func probeFixtureClassification() {
        let executable = URL(fileURLWithPath: "/Users/tester/.local/bin/agy")
        let probe = AntigravityAdapter.classifyProbe(
            executableURL: executable,
            versionResult: AntigravityProbeProcessResult(
                exitCode: 0, output: AntigravityTranscriptFixtures.version, timedOut: false),
            helpResult: AntigravityProbeProcessResult(
                exitCode: 0, output: AntigravityTranscriptFixtures.help, timedOut: false))
        #expect(probe.installed)
        #expect(probe.version == "1.5.20")
        #expect(
            AntigravityAdapter.helpSupportsInteractiveLaunch(AntigravityTranscriptFixtures.help))
        // `--input-format` contains "-i" but is not the `-i` flag.
        #expect(
            !AntigravityAdapter.helpSupportsInteractiveLaunch(
                "--input-format\n--model\n--conversation"))
        #expect(!AntigravityAdapter.helpSupportsInteractiveLaunch("-i\n--model"))
    }

    @Test("A bounded probe reads the version from a fixture `agy`; auth is unknown")
    func probeAndAuthStatus() async throws {
        let fixture = try makeExecutable(
            body: """
                case "$1" in
                  --version) printf '%s\\n' '1.5.20' ;;
                  --help) printf '%s\\n' '  -i  x' '  --model  x' '  --conversation  x' ;;
                  *) exit 64 ;;
                esac
                """)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let adapter = AntigravityAdapter(currentPath: fixture.directory.path)
        let probe = await adapter.probe()
        #expect(probe.installed)
        #expect(probe.executableURL == fixture.executable.standardizedFileURL)
        #expect(probe.version == "1.5.20")
        #expect(await adapter.authStatus() == .unknown())
    }

    @Test("The probe environment holds HOME and PATH only, with no credential key")
    func probeEnvironmentHasNoCredential() {
        let environment = AntigravityAdapter.probeEnvironment(
            for: URL(fileURLWithPath: "/Users/tester/.local/bin/agy"))
        #expect(Set(environment.keys) == ["HOME", "PATH"])
        #expect(environment["PATH"]?.hasPrefix("/Users/tester/.local/bin:") == true)
        #expect(!AntigravityAdapter.containsCredentialEnvironmentKey(environment))
        #expect(AntigravityAdapter.containsCredentialEnvironmentKey(["GEMINI_API_KEY": "x"]))
    }

    @Test("A role run fails closed for every autonomy, even with a probed `agy`")
    func invocationFailsClosed() {
        let adapter = AntigravityAdapter(
            cachedExecutableURL: URL(fileURLWithPath: "/Users/tester/.local/bin/agy"))
        for autonomy in ConductorAutonomy.allCases {
            let invocation = adapter.invocation(
                prompt: "do the thing",
                model: "gemini-4-neon-high",
                autonomy: autonomy,
                workingDirectory: URL(fileURLWithPath: "/tmp/work"),
                runDirectory: URL(fileURLWithPath: "/tmp/run"),
                handoffDirectory: URL(fileURLWithPath: "/tmp/run/step"))
            #expect(invocation.executableURL.path == "/usr/bin/false")
            #expect(invocation.arguments.isEmpty)
            #expect(invocation.environment["RAFU_RUN_DIR"] == "/tmp/run")
        }
    }

    private func makeExecutable(body: String) throws -> (directory: URL, executable: URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rafu-agy-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        let executable = directory.appendingPathComponent("agy")
        try "#!/bin/sh\n\(body)\n".write(to: executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: executable.path)
        return (directory, executable)
    }
}
