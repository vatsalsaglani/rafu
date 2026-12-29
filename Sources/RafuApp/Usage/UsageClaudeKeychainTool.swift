import Foundation
import os

/// Reads one Claude Code sign-in item of the login keychain with the macOS
/// program `/usr/bin/security` (the decision record about reading Claude
/// Code's Keychain item with the macOS security tool).
///
/// Claude Code itself writes and reads the item with this program. Each of
/// its token renewals resets the item's partition list to that program, so an
/// "Always Allow" for Rafu lasts only until the next renewal, whatever
/// signature Rafu has. The program is the one reader that macOS does not ask
/// about. The caller must hold the person's Connect consent: this type does
/// not check it.
///
/// The run is fixed: the program path, four arguments (no secret, no shell, no
/// keychain path), three environment keys, `/dev/null` as standard input and
/// standard error. The output is bounded, the time is bounded, and
/// cancellation ends the process. It reuses the hidden process runner of the
/// meeting agent (process-group end, the quit path and the test seam).
nonisolated enum UsageClaudeKeychainTool {
    static let executableURL = URL(fileURLWithPath: "/usr/bin/security", isDirectory: false)
    /// The person waits for Connect and can unlock the keychain meanwhile.
    static let connectTimeLimit: Duration = .seconds(30)
    /// A refresh: long enough for a slow start on a busy Mac.
    static let backgroundTimeLimit: Duration = .seconds(10)
    static let maximumSecretBytes = UsageExternalCredentialParser.maximumSourceBytes
    /// The program prints a value with a control or non-ASCII byte as hex (two
    /// characters for each byte), and always one end newline.
    static let maximumOutputBytes = 2 * maximumSecretBytes + 1

    /// Numbers for a failure that has no exit code of the program.
    static let startFailureCode: Int32 = -1
    static let unusableOutputCode: Int32 = -2

    private static let itemNotFoundExit: Int32 = 44
    /// The low bytes of `errSecUserCanceled` (-128) and `errSecAuthFailed`
    /// (-25293). Inferred, not seen in a run; a wrong number here only
    /// changes the Settings text, because each failure stops the reads.
    private static let deniedExits: Set<Int32> = [128, 51]

    private static let log = Logger(subsystem: "dev.vatsalsaglani.rafu", category: "usage")

    static func spec(service: String) -> MeetingAgentProcessSpec {
        let user = NSUserName()
        return MeetingAgentProcessSpec(
            executableURL: executableURL,
            arguments: ["find-generic-password", "-s", service, "-w"],
            environment: [
                "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                "USER": user,
                "LOGNAME": user,
            ],
            currentDirectoryURL: URL(fileURLWithPath: "/", isDirectory: true),
            standardInput: nil)
    }

    /// `@concurrent`: the start of the process never blocks the actor that
    /// asks (`UsageCredentialStore`).
    @concurrent
    static func read(
        service: String,
        timeLimit: Duration,
        runner: any MeetingAgentProcessRunning = MeetingAgentSystemProcessRunner()
    ) async -> UsageClaudeKeychainReadResult {
        guard !Task.isCancelled else { return .cancelled }
        let handle: any MeetingAgentProcessHandle
        do {
            handle = try runner.start(spec(service: service))
        } catch {
            // The error description can name a path, so it is not logged.
            log.notice("Claude Keychain read: state=start-failed")
            return .keychainError(startFailureCode)
        }
        let outcome = await withTaskCancellationHandler {
            await race(handle: handle, timeLimit: timeLimit)
        } onCancel: {
            handle.terminate()
        }
        // Only the state and the exit code: never the output, the service
        // name (a profile's name holds a hash of its path) or an error text.
        switch outcome {
        case .finished(let output, let termination):
            // A cancelled run can end like a normal one: the output is dropped.
            guard !Task.isCancelled else { return .cancelled }
            let result = Self.result(output: output, termination: termination)
            log.notice(
                "Claude Keychain read: state=\(result.logState, privacy: .public) exit=\(termination.exitCode, privacy: .public)"
            )
            return result
        case .tooLong:
            _ = await handle.termination()
            log.notice("Claude Keychain read: state=too-long")
            return .keychainError(unusableOutputCode)
        case .timedOut:
            _ = await handle.termination()
            log.notice("Claude Keychain read: state=timed-out")
            return .timedOut
        case .cancelled:
            _ = await handle.termination()
            log.notice("Claude Keychain read: state=cancelled")
            return .cancelled
        }
    }

    static func result(
        output: Data, termination: MeetingAgentTermination
    ) -> UsageClaudeKeychainReadResult {
        guard case .exited(let code) = termination else {
            return .keychainError(termination.exitCode)
        }
        switch code {
        case 0:
            guard let secret = secret(from: output) else {
                return .keychainError(unusableOutputCode)
            }
            return .credential(secret)
        case itemNotFoundExit:
            return .unavailable
        case let code where deniedExits.contains(code):
            return .denied
        default:
            return .keychainError(code)
        }
    }

    /// The value of the item: one end newline removed, the hex form decoded.
    /// `nil` when it is empty, too long, or not UTF-8.
    static func secret(from output: Data) -> String? {
        var bytes = [UInt8](output)
        if bytes.last == UInt8(ascii: "\n") { bytes.removeLast() }
        if let decoded = hexDecoded(bytes) { bytes = decoded }
        guard !bytes.isEmpty, bytes.count <= maximumSecretBytes else { return nil }
        return String(bytes: bytes, encoding: .utf8)
    }

    /// `nil` when the text is not only hex digits of an even count. A
    /// credential in plain form is a JSON object, so it is never only hex.
    private static func hexDecoded(_ text: [UInt8]) -> [UInt8]? {
        guard !text.isEmpty, text.count.isMultiple(of: 2) else { return nil }
        var decoded: [UInt8] = []
        decoded.reserveCapacity(text.count / 2)
        for index in stride(from: 0, to: text.count, by: 2) {
            guard let high = hexValue(text[index]), let low = hexValue(text[index + 1]) else {
                return nil
            }
            decoded.append(high << 4 | low)
        }
        return decoded
    }

    private static func hexValue(_ byte: UInt8) -> UInt8? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0")
        case UInt8(ascii: "a")...UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
        case UInt8(ascii: "A")...UInt8(ascii: "F"): byte - UInt8(ascii: "A") + 10
        default: nil
        }
    }

    private enum Outcome: Sendable {
        case finished(Data, MeetingAgentTermination)
        case tooLong
        case timedOut
        case cancelled
    }

    /// The first of: the process ends, the output is too long, the time
    /// limit, cancellation. Each outcome except `.finished` has asked the
    /// process to end when this returns.
    private static func race(
        handle: any MeetingAgentProcessHandle, timeLimit: Duration
    ) async -> Outcome {
        await withTaskGroup(of: Outcome.self) { group in
            group.addTask {
                var data = Data()
                for await chunk in handle.output {
                    data.append(chunk)
                    if data.count > maximumOutputBytes { return .tooLong }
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
            if case .finished = first { return first }
            // Also ends a reader child that waits in `termination()`.
            handle.terminate()
            return first
        }
    }
}

nonisolated extension UsageClaudeKeychainReadResult {
    /// A fixed word for the log. Never a value.
    fileprivate var logState: String {
        switch self {
        case .credential: "ok"
        case .unavailable: "not-found"
        case .denied: "denied"
        case .timedOut: "timed-out"
        case .cancelled: "cancelled"
        case .keychainError: "failed"
        }
    }
}
