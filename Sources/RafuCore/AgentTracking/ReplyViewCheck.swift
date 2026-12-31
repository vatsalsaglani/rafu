import Foundation

/// What the `Stop` hook of an agent answers when the last reply has a `rafu` view
/// block that Rafu cannot draw: the agent then writes the block again, in the same
/// turn (`ChatViewCheckNote`).
///
/// The helper decides alone, from the payload, its environment and one marker file
/// of the app. Each doubt gives no output, and the turn ends as before.
public struct ReplyViewCheck: Equatable, Sendable {
    /// The app writes this empty file while the user wants the check. It is beside
    /// the spool, so the two app identities never share it.
    let marker: URL
    private let applicationRoot: URL

    public init(spool: URL) {
        let tracking = spool.standardizedFileURL.deletingLastPathComponent()
        marker = tracking.appending(path: "view-check", directoryHint: .isDirectory)
            .appending(path: "on", directoryHint: .notDirectory)
        applicationRoot = tracking.deletingLastPathComponent()
    }

    // MARK: The switch

    public var isOn: Bool {
        var status = stat()
        return !AgentTrackingFileCheck.isSymbolicLink(marker.deletingLastPathComponent())
            && lstat(marker.path, &status) == 0 && status.st_mode & S_IFMT == S_IFREG
    }

    /// Returns `false` when the file could not be changed.
    @discardableResult
    public func setOn(_ isOn: Bool) -> Bool {
        let folder = marker.deletingLastPathComponent()
        guard !AgentTrackingFileCheck.isSymbolicLink(folder) else { return false }
        guard isOn else { return unlink(marker.path) == 0 || errno == ENOENT }
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
        } catch {
            return false
        }
        let descriptor = open(marker.path, O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return false }
        close(descriptor)
        return true
    }

    // MARK: The answer

    /// The JSON for the agent, or nothing.
    public func stopOutput(
        provider: AgentHookProvider, payload: Data?, environment: [String: String]
    ) -> Data {
        guard let payload, provider != .agy,
            !AgentHookHelperPolicy.ignoresEvents(environment: environment),
            isRafuTerminal(environment), isOn,
            let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
            object["hook_event_name"] as? String == "Stop",
            // With `true`, a hook already continued this turn. A program that does
            // not say it could go on without an end.
            object["stop_hook_active"] as? Bool == false,
            object["agent_id"] == nil, object["subagentType"] == nil,
            provider != .grok
                || object["reason"] as? String == AgentHookGrokInput.turnEndReason,
            let reply = (object["last_assistant_message"] ?? object["lastAssistantMessage"])
                as? String,
            let note = ChatViewCheckNote.text(for: reply)
        else { return Data() }
        return Self.output(note, for: provider)
    }

    /// The hooks of Rafu and of Rafu Lightning can both be in the settings of one
    /// agent. Only the app that has the terminal answers.
    private func isRafuTerminal(_ environment: [String: String]) -> Bool {
        guard environment[AgentHookAntigravityInput.canvasTokenKey]?.isEmpty == false,
            let socket = environment["RAFU_CANVAS_SOCKET"], socket.hasPrefix("/")
        else { return false }
        // `<root>/ipc/v1.sock`: see `LauncherIPCSocketPath`.
        let root = URL(filePath: socket, directoryHint: .notDirectory).standardizedFileURL
            .deletingLastPathComponent().deletingLastPathComponent()
        return root.path(percentEncoded: false) == applicationRoot.path(percentEncoded: false)
    }

    /// Claude Code shows a `block` as an error of a hook, and `additionalContext`
    /// as a quiet line. The others know only `block`.
    private static func output(_ note: String, for provider: AgentHookProvider) -> Data {
        let object: [String: Any] =
            switch provider {
            case .claude:
                [
                    "hookSpecificOutput": [
                        "hookEventName": "Stop", "additionalContext": note,
                    ]
                ]
            case .codex, .grok, .agy: ["decision": "block", "reason": note]
            }
        guard
            let data = try? JSONSerialization.data(
                withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return Data() }
        return data + Data("\n".utf8)
    }
}
