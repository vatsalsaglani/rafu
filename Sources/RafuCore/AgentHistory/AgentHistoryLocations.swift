import Foundation

/// Where each agent CLI keeps its transcripts. Resolution follows the CLIs:
/// Claude Code honours `CLAUDE_CONFIG_DIR`, Codex honours `CODEX_HOME`.
/// Antigravity has no such variable: it is always
/// `~/.gemini/antigravity-cli`. The Gemini CLI also uses `~/.gemini`, so only
/// that sub-folder is read. Grok Build honours `GROK_HOME` (an absolute
/// path), else `~/.grok`; Rafu reads only its `agent-host` sub-folder.
///
/// A GUI app opened from Finder or the Dock usually does not inherit the
/// variables a login shell sets, so Settings shows the resolved folders.
public struct AgentHistoryLocations: Equatable, Sendable {
    /// `<config>/projects`, one folder per working directory.
    public let claudeProjectsDirectory: URL
    /// `<codex home>`.
    public let codexHomeDirectory: URL
    /// `~/.gemini/antigravity-cli`, or `nil` when Antigravity is not read
    /// (the default for a hand-built value, so a test never reads the real
    /// home folder).
    public let antigravityDirectory: URL?
    /// `<grok home>/agent-host`, or `nil` when Grok Build is not read (the
    /// default for a hand-built value, as for Antigravity).
    public let grokDirectory: URL?

    /// `sessions/<id>/meta.json`, one folder per Grok Build session.
    public var grokSessionsDirectory: URL? {
        grokDirectory?.appendingPathComponent("sessions", isDirectory: true)
    }

    /// `projects/<folder>/agent-transcripts/<id>/<id>.jsonl`.
    public var grokProjectsDirectory: URL? {
        grokDirectory?.appendingPathComponent("projects", isDirectory: true)
    }

    /// The read-only SQLite index of Antigravity conversations.
    public var antigravitySummariesDatabase: URL? {
        antigravityDirectory?.appendingPathComponent(
            "conversation_summaries.db", isDirectory: false)
    }

    /// `brain/<id>/.system_generated/logs/transcript_full.jsonl` per
    /// conversation.
    public var antigravityBrainDirectory: URL? {
        antigravityDirectory?.appendingPathComponent("brain", isDirectory: true)
    }

    public var codexSessionsDirectory: URL {
        codexHomeDirectory.appendingPathComponent("sessions", isDirectory: true)
    }

    /// Append-only `{"id", "thread_name", ...}` rows; the last row wins.
    public var codexSessionIndexFile: URL {
        codexHomeDirectory.appendingPathComponent("session_index.jsonl", isDirectory: false)
    }

    public init(
        claudeProjectsDirectory: URL, codexHomeDirectory: URL, antigravityDirectory: URL? = nil,
        grokDirectory: URL? = nil
    ) {
        self.claudeProjectsDirectory = claudeProjectsDirectory
        self.codexHomeDirectory = codexHomeDirectory
        self.antigravityDirectory = antigravityDirectory
        self.grokDirectory = grokDirectory
    }

    public static func resolve(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> AgentHistoryLocations {
        let claudeConfig =
            directory(from: environment["CLAUDE_CONFIG_DIR"], home: homeDirectory)
            ?? homeDirectory.appendingPathComponent(".claude", isDirectory: true)
        let codexHome =
            directory(from: environment["CODEX_HOME"], home: homeDirectory)
            ?? homeDirectory.appendingPathComponent(".codex", isDirectory: true)
        return AgentHistoryLocations(
            claudeProjectsDirectory: claudeConfig.appendingPathComponent(
                "projects", isDirectory: true),
            codexHomeDirectory: codexHome,
            antigravityDirectory: homeDirectory.appendingPathComponent(
                ".gemini/antigravity-cli", isDirectory: true),
            grokDirectory: AgentHookGrokConfiguration.grokHome(
                home: homeDirectory, environment: environment
            ).appendingPathComponent("agent-host", isDirectory: true))
    }

    /// Accepts an absolute path or `~/…`. Anything else (empty, relative,
    /// or a list) is ignored and the default folder is used.
    private static func directory(from value: String?, home: URL) -> URL? {
        guard var value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
            !value.isEmpty
        else { return nil }
        if value == "~" {
            return home
        }
        if value.hasPrefix("~/") {
            value = home.path + "/" + value.dropFirst(2)
        }
        guard value.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: AgentHistoryPath.normalized(value), isDirectory: true)
    }
}
