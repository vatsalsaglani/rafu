import Darwin
import Foundation
import RafuCore
import os

private func writeError(_ message: String) {
    try? FileHandle.standardError.write(contentsOf: Data("\(message)\n".utf8))
}

private func runOpen(bundleURL: URL, documentURL: URL?) throws -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = ["-a", bundleURL.path] + (documentURL.map { [$0.path] } ?? [])
    try process.run()
    process.waitUntilExit()
    return process.terminationStatus
}

private func normalizedLocalRequest(
    _ request: LauncherOpenRequest,
    path: String
) -> (request: LauncherOpenRequest, fallbackFolder: URL)? {
    let targetURL = URL(fileURLWithPath: path).standardizedFileURL
    var isDirectory: ObjCBool = false
    guard FileManager.default.fileExists(atPath: targetURL.path, isDirectory: &isDirectory)
    else { return nil }

    let fallbackFolder: URL
    if request.sourceLocation != nil {
        guard !isDirectory.boolValue else { return nil }
        fallbackFolder = targetURL.deletingLastPathComponent()
    } else {
        guard isDirectory.boolValue else { return nil }
        fallbackFolder = targetURL
    }

    return (
        LauncherOpenRequest(
            target: .local(path: targetURL.path),
            sourceLocation: request.sourceLocation,
            activationPolicy: request.activationPolicy,
            wait: request.wait
        ),
        fallbackFolder
    )
}

private func coldStartRequest(_ request: LauncherOpenRequest) -> LauncherOpenRequest {
    guard request.activationPolicy == .automatic else { return request }
    return LauncherOpenRequest(
        target: request.target,
        sourceLocation: request.sourceLocation,
        activationPolicy: .newWindow,
        wait: request.wait
    )
}

let commandArguments = Array(CommandLine.arguments.dropFirst())
if commandArguments.first == "_canvas-agent", commandArguments.count >= 2 {
    exit(
        CanvasBridgeLaunch.run(
            provider: commandArguments[1], arguments: Array(commandArguments.dropFirst(2))))
}
if commandArguments.first == "_canvas-mcp", commandArguments.count == 2 {
    let environment = ProcessInfo.processInfo.environment
    // The Antigravity entry is global, so `agy` starts this server everywhere.
    // Outside Rafu's own `agy` start in an Ensemble terminal of this app it is
    // inert: an empty tool list, no socket, and no error.
    if commandArguments[1] == "agy",
        !AntigravityToolServerConfiguration.isActive(
            environment: environment,
            executablePath: AntigravityToolServerConfiguration.currentExecutablePath())
    {
        CanvasBridgeMCPServer.runInert()
        exit(0)
    }
    // The Grok Build entry is global too. Grok passes the Ensemble values to
    // the server only through the entry's `env` references; without Rafu's
    // own `grok` start in an Ensemble terminal of this app it is inert.
    if commandArguments[1] == "grok",
        !GrokToolServerConfiguration.isActive(
            environment: environment,
            executablePath: AntigravityToolServerConfiguration.currentExecutablePath())
    {
        CanvasBridgeMCPServer.runInert()
        exit(0)
    }
    guard let token = environment["RAFU_CANVAS_TOKEN"], let path = environment["RAFU_CANVAS_SOCKET"]
    else { exit(EX_USAGE) }
    let client = LauncherIPCClient(
        socketURL: URL(fileURLWithPath: path),
        timeoutSeconds: LauncherIPCClient.canvasBridgeTimeoutSeconds)
    CanvasBridgeMCPServer.run(token: token, provider: commandArguments[1]) { request in
        let response = try client.exchange(
            LauncherIPCEnvelope(kind: .canvasBridge, canvasBridge: request))
        guard case .canvasBridge(let result) = response else {
            throw LauncherIPCClientError.disconnected
        }
        return result
    }
    exit(0)
}
if commandArguments.first == CanvasBridgeMessageWait.cliMode, commandArguments.count == 1 {
    // The `agy` message waiter (`rafu-wait-messages`): one fixed line, exit 0
    // on every path. Outside Rafu's own `agy` start in an Ensemble terminal
    // of this app (a nested or print-mode `agy`, a plain shell) it asks
    // nothing and prints the end line.
    signal(SIGPIPE, SIG_IGN)
    let environment = ProcessInfo.processInfo.environment
    // Diagnostic log in fixed words only: no path, no token, no message text.
    let waitLog = Logger(subsystem: "dev.vatsalsaglani.rafu", category: "EnsembleWait")
    func waitReport(_ text: String) { waitLog.notice("waiter \(text, privacy: .public)") }
    var line = CanvasBridgeMessageWait.endLine
    let executablePath = AntigravityToolServerConfiguration.currentExecutablePath()
    if !AntigravityToolServerConfiguration.isActive(
        environment: environment, executablePath: executablePath)
    {
        let missing = [
            "RAFU_CANVAS_TOKEN", "RAFU_CANVAS_SOCKET", AntigravityToolServerConfiguration.attachKey,
            "RAFU_CANVAS_BRIDGE_CLI",
        ].filter { (environment[$0] ?? "").isEmpty }
        waitReport(
            "not_active missing=\(missing.joined(separator: ",")) ppid=\(getppid())"
                + " same_path=\(executablePath.map { path in environment["RAFU_CANVAS_BRIDGE_CLI"].map { AntigravityToolServerConfiguration.samePath($0, path) } ?? false } ?? false)"
        )
    } else {
        waitReport("start ppid=\(getppid())")
    }
    if AntigravityToolServerConfiguration.isActive(
        environment: environment, executablePath: executablePath),
        let token = environment["RAFU_CANVAS_TOKEN"], let path = environment["RAFU_CANVAS_SOCKET"]
    {
        let client = LauncherIPCClient(
            socketURL: URL(fileURLWithPath: path),
            timeoutSeconds: LauncherIPCClient.canvasBridgeTimeoutSeconds)
        line = CanvasBridgeMessageWait.run(
            token: token,
            exchange: { request in
                let response = try client.exchange(
                    LauncherIPCEnvelope(kind: .canvasBridge, canvasBridge: request))
                guard case .canvasBridge(let result) = response else {
                    throw LauncherIPCClientError.disconnected
                }
                return result
            },
            now: { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 },
            parentAlive: { getppid() != 1 },
            pause: { seconds in usleep(useconds_t(max(0, min(seconds, 10)) * 1_000_000)) },
            report: waitReport)
    }
    print(line)
    exit(0)
}
do {
    let invocation = try LauncherArgumentParser().parse(commandArguments)

    switch invocation {
    case .help:
        print(LauncherHelp.text)

    case .version:
        print("\(RafuBuildInformation.appName) \(RafuBuildInformation.version)")

    case .open(let request):
        switch request.target {
        case .ssh:
            writeError("rafu: SSH workspaces are not available yet.")
            exit(EX_UNAVAILABLE)
        case .local(let path):
            guard let normalized = normalizedLocalRequest(request, path: path) else {
                let expected = request.sourceLocation == nil ? "directory" : "file"
                writeError("rafu: '\(path)' is not a readable \(expected).")
                exit(EX_NOINPUT)
            }

            let client = LauncherIPCClient()
            var response: LauncherIPCResponse?
            var lastError: Error?
            do {
                response = try client.perform(normalized.request)
            } catch {
                lastError = error
            }

            var bundleURL: URL?
            if response == nil,
                let clientError = lastError as? LauncherIPCClientError,
                clientError.isListenerUnavailable
            {
                bundleURL = LauncherAppLocator.enclosingAppBundle()
                if let bundleURL {
                    do {
                        let status = try runOpen(bundleURL: bundleURL, documentURL: nil)
                        if status == 0 {
                            let request = coldStartRequest(normalized.request)
                            for delay in [useconds_t(0)]
                                + LauncherIPCReconnectSchedule.delaysMicroseconds
                            {
                                if delay > 0 { usleep(delay) }
                                do {
                                    response = try client.perform(request)
                                    lastError = nil
                                    break
                                } catch {
                                    lastError = error
                                }
                            }
                        } else {
                            lastError = LauncherIPCClientError.systemCall(
                                name: "open-starter", code: status)
                        }
                    } catch {
                        lastError = error
                    }
                }
            }

            if let response {
                switch response {
                case .accepted(_, _, let waitSupported):
                    print("Opening \(path) in \(RafuBuildInformation.appName).")
                    if normalized.request.wait, !waitSupported {
                        writeError(
                            "rafu: --wait is not yet available; the request was opened without waiting."
                        )
                    }
                case .rejected(let reason):
                    writeError("rafu: Rafu.app rejected the request: \(reason)")
                    exit(EX_UNAVAILABLE)
                case .canvasBridge:
                    writeError("rafu: Rafu.app returned an unexpected launcher response.")
                    exit(EX_UNAVAILABLE)
                }
                break
            }

            if bundleURL == nil {
                bundleURL = LauncherAppLocator.enclosingAppBundle()
            }
            guard let bundleURL else {
                writeError(
                    "rafu: could not locate Rafu.app relative to this CLI. Reinstall the CLI from Rafu's command palette."
                )
                exit(EX_UNAVAILABLE)
            }
            do {
                let status = try runOpen(
                    bundleURL: bundleURL,
                    documentURL: normalized.fallbackFolder
                )
                guard status == 0 else {
                    writeError("rafu: failed to open Rafu.app (open exited \(status)).")
                    exit(EX_UNAVAILABLE)
                }
                print("Opening \(path) in \(RafuBuildInformation.appName) (fallback).")
            } catch {
                if let lastError {
                    writeError("rafu: launcher IPC failed: \(lastError.localizedDescription)")
                }
                writeError("rafu: failed to open Rafu.app: \(error.localizedDescription)")
                exit(EX_UNAVAILABLE)
            }
        }

    case .status, .listSSHHosts:
        writeError(
            "The Rafu CLI request was valid, but this command is not implemented in the pre-initial-push workbench. See docs/plans/phases/phase-0-feasibility.md."
        )
        exit(EX_UNAVAILABLE)
    }
} catch {
    writeError("rafu: \(error.localizedDescription)")
    writeError("Run 'rafu --help' for usage.")
    exit(EX_USAGE)
}
