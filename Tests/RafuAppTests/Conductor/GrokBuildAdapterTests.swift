import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Grok Build adapter")
struct GrokBuildAdapterTests {
    private let executable = URL(fileURLWithPath: "/Users/me/.local/bin/grok")

    private func result(_ output: String, exitCode: Int32 = 0, timedOut: Bool = false)
        -> GrokBuildProbeProcessResult
    {
        GrokBuildProbeProcessResult(exitCode: exitCode, output: output, timedOut: timedOut)
    }

    @Test("Only a version that starts with grok reads as installed")
    func versionClassifier() {
        let grok = GrokBuildAdapter.classifyProbe(
            executableURL: executable,
            versionResult: result("grok 2.0.13 (c886b8920efa, public 1.0.104) [unified]\n"))
        #expect(grok.installed)
        #expect(grok.executableURL == executable)
        #expect(grok.version == "grok 2.0.13 (c886b8920efa, public 1.0.104) [unified]")
        // An old Cursor build prints a date version.
        #expect(
            !GrokBuildAdapter.classifyProbe(
                executableURL: executable, versionResult: result("2026.07.23-e383d2b\n")
            ).installed)
        #expect(
            !GrokBuildAdapter.classifyProbe(executableURL: executable, versionResult: result(""))
                .installed)
        #expect(
            !GrokBuildAdapter.classifyProbe(
                executableURL: executable, versionResult: result("grok 2.0.13", exitCode: 1)
            ).installed)
        #expect(
            !GrokBuildAdapter.classifyProbe(
                executableURL: executable, versionResult: result("grok 2.0.13", timedOut: true)
            ).installed)
    }

    @Test("whoami: only the Boolean is read")
    func authClassifier() {
        #expect(
            GrokBuildAdapter.classifyAuthStatus(
                output: #"{"status":"authenticated","isAuthenticated":true}"#) == .authenticated)
        #expect(
            GrokBuildAdapter.classifyAuthStatus(output: "Not logged in: no credentials\n")
                == .notAuthenticated(hint: GrokBuildAdapter.notAuthenticatedHint))
        #expect(
            GrokBuildAdapter.classifyAuthStatus(output: #"{"isAuthenticated":false}"#)
                == .notAuthenticated(hint: GrokBuildAdapter.notAuthenticatedHint))
        #expect(GrokBuildAdapter.classifyAuthStatus(output: "<html>oops</html>") == .unknown())
        #expect(GrokBuildAdapter.classifyAuthStatus(output: "") == .unknown())
        #expect(
            GrokBuildAdapter.classifyAuthStatus(
                output: #"{"isAuthenticated":true}"#, timedOut: true) == .unknown())
        // A reply with a name and an email gives the status and nothing else.
        let status = GrokBuildAdapter.classifyAuthStatus(
            output:
                #"{"status":"authenticated","isAuthenticated":true,"userInfo":{"name":"Me","email":"me@example.com"}}"#
        )
        #expect(status == .authenticated)
        #expect(!String(describing: status).contains("example.com"))
        #expect(GrokBuildAdapter.notAuthenticatedHint == "run `grok login` in a terminal")
    }

    @Test("The model list parser reads the dash and star rows only")
    func modelParser() {
        let output = """
            You are logged in with cursor.com.
            Available models:
              * grok-4.7 (default)
              - grok-4.6
              - composer-2.5
              - default
              - claude-opus-5-5
              - grok-4.6
            Tip: use --model <id>.
            - not-indented
              - two words
            """
        let models = GrokBuildAdapter.parseDiscoveredModels(output)
        #expect(
            models?.map(\.id) == ["grok-4.7", "grok-4.6", "composer-2.5", "claude-opus-5-5"])
        #expect(models?.allSatisfy { $0.source == .discovered && $0.displayName == $0.id } == true)
        #expect(GrokBuildAdapter.parseDiscoveredModels("Available models:\n") == nil)
        #expect(GrokBuildAdapter.parseDiscoveredModels("") == nil)
    }

    @Test("The model list parser keeps its bounds")
    func modelParserBounds() {
        let longID = String(repeating: "a", count: GrokBuildAdapter.maximumModelIDBytes + 1)
        #expect(GrokBuildAdapter.parseDiscoveredModels("  - \(longID)\n") == nil)
        let rows = (0...GrokBuildAdapter.maximumModelRows).map { "  - m\($0)" }
            .joined(separator: "\n")
        #expect(GrokBuildAdapter.parseDiscoveredModels(rows) == nil)
        let tooLarge = String(
            repeating: "x", count: GrokBuildAdapter.maximumModelOutputBytes + 1)
        #expect(GrokBuildAdapter.parseDiscoveredModels(tooLarge) == nil)
        #expect(GrokBuildAdapter.parseDiscoveredModels("  - bad;id\n") == nil)
    }

    @Test("The curated list holds the checked ids; no headless run")
    func curatedAndInvocation() {
        let adapter = GrokBuildAdapter(currentPath: nil, cachedExecutableURL: executable)
        #expect(adapter.id == .grokBuild)
        #expect(ConductorCLIID.grokBuild.displayName == "Grok Build")
        #expect(
            adapter.curatedModels().map(\.id)
                == ["grok-4.7", "grok-4.6", "composer-2.5", "claude-opus-5-5", "gpt-6.2-sol"])
        let invocation = adapter.invocation(
            prompt: "do it", model: "grok-4.7", autonomy: .worktreeWrite,
            workingDirectory: URL(fileURLWithPath: "/tmp"),
            runDirectory: URL(fileURLWithPath: "/tmp/run"),
            handoffDirectory: URL(fileURLWithPath: "/tmp/run"))
        #expect(invocation.executableURL == ConductorStubInvocation.unimplementedExecutableURL)
        #expect(!invocation.arguments.contains("do it"))
    }

    @Test("The probe environment holds no credential and ignores hook events")
    func probeEnvironment() {
        let environment = GrokBuildAdapter.probeEnvironment(for: executable)
        #expect(
            Set(environment.keys)
                == ["HOME", RafuConductorEnvironment.path, AgentHookHelperPolicy.ignoreEventsKey])
        #expect(environment[AgentHookHelperPolicy.ignoreEventsKey] == "1")
    }

    @Test("grok is found before cursor-agent")
    func findsGrokFirst() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "rafu-grok-bin-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["cursor-agent", "grok"] {
            let file = folder.appending(path: name)
            try Data("#!/bin/sh\n".utf8).write(to: file)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        // The folder comes first in the search, so its `grok` wins over its
        // `cursor-agent` (and over a `grok` installed on this Mac).
        #expect(
            GrokBuildAdapter.findExecutable(currentPath: folder.path)?.path
                == folder.appending(path: "grok").standardizedFileURL.path)
        #expect(GrokBuildAdapter.executableNames == ["grok", "cursor-agent"])
    }

    @Test("The launch shape and the start line use grok")
    func launchShape() {
        let shape = AgentTerminalLaunchShape.forCLI(.grokBuild)
        #expect(shape.interactiveArguments.isEmpty)
        #expect(shape.arguments(model: "grok-4.7") == ["--model", "grok-4.7"])
        #expect(CanvasAgentStartLine.line(.grokBuild) == "grok")
        #expect(AgentSetupUpdateIO.executableName(.grokBuild) == "grok")
        #expect(ConductorCLIIcons.icon(for: .grokBuild).assetName == "agent-grok")
    }
}
