import Foundation

/// `codex resume <thread UUID>` in an Ensemble terminal: which form Rafu's
/// launcher binds to the message bridge.
///
/// CHECKED with codex-cli 0.180.0 (docs/references/codex-full-access.md): a new
/// private server continues the thread with this id, the terminal then names
/// only this thread, and `-c model` and `-c model_reasoning_effort` take effect.
/// A permission option makes the terminal exit with an error.
public nonisolated enum CanvasCodexResume {
    /// The line that the launcher prints for `runsWithoutBridge`.
    public static let withoutBridgeNotice =
        "Rafu: Codex refuses permission options when it resumes a linked conversation. This Codex session has no Ensemble tools or message links."

    /// The thread that the launcher binds, or nil when the start stays as the
    /// user typed it: `--last`, no id, a session name, `fork`, the user's own
    /// server, or a permission option. The bypass flag does not count: the
    /// launcher takes it from the arguments (`CanvasAgentFullAccess`).
    public static func boundThread(_ arguments: [String]) -> String? {
        hasPermissionOption(arguments) ? nil : thread(arguments)
    }

    /// Codex continues a thread by its id, and Rafu cannot link it.
    public static func runsWithoutBridge(_ arguments: [String]) -> Bool {
        hasPermissionOption(arguments) && thread(arguments) != nil
    }

    private static let valuedOptions: Set<String> = [
        "-c", "--config", "-C", "--cd", "-m", "--model", "-p", "--profile", "-a",
        "--ask-for-approval", "-s", "--sandbox", "--add-dir", "--enable", "--disable", "-i",
        "--image", "--local-provider",
    ]
    /// These select another conversation, another server, or only print.
    private static let otherForms: Set<String> = [
        "--last", "--all", "--remote", "--remote-auth-token-env", "--cloud", "--env", "--help",
        "-h", "--version", "-V",
    ]
    private static let permissionOptions: Set<String> = [
        "-s", "--sandbox", "-a", "--ask-for-approval", "--approve-for-me",
    ]
    private static let permissionKeys = [
        "sandbox", "approval", "permission", "default_permissions",
    ]

    private static func thread(_ arguments: [String]) -> String? {
        var words: [String] = []
        var skipsValue = false
        for argument in arguments {
            if skipsValue {
                skipsValue = false
            } else if argument == "--" {
                break
            } else if otherForms.contains(name(argument)) {
                return nil
            } else if valuedOptions.contains(argument) {
                skipsValue = true
            } else if !argument.hasPrefix("-") {
                words.append(argument)
            }
        }
        guard words.count >= 2, words[0] == "resume", UUID(uuidString: words[1]) != nil else {
            return nil
        }
        // Codex writes its ids in lowercase, and the relay compares the text.
        return words[1].lowercased()
    }

    private static func hasPermissionOption(_ arguments: [String]) -> Bool {
        for (index, argument) in arguments.enumerated() {
            if argument == "--" { return false }
            if permissionOptions.contains(name(argument)) { return true }
            var setting: Substring?
            if argument == "-c" || argument == "--config" {
                setting = arguments.dropFirst(index + 1).first?[...]
            } else if argument.hasPrefix("--config=") {
                setting = argument.dropFirst("--config=".count)
            } else if argument.hasPrefix("-c"), !argument.hasPrefix("--") {
                setting = argument.dropFirst(2)
            }
            if let setting, permissionKeys.contains(where: setting.hasPrefix) { return true }
        }
        return false
    }

    /// `--sandbox` for `--sandbox=read-only`.
    private static func name(_ argument: String) -> String {
        guard argument.hasPrefix("--"), let equals = argument.firstIndex(of: "=") else {
            return argument
        }
        return String(argument[..<equals])
    }
}
