import Foundation
import Observation
import RafuCore

/// The Grok Build tool entry (the Agents pane, Grok Build ▸ Setup): one
/// `[mcp_servers.<entry>]` block in `<grok home>/config.toml`. Rafu writes it
/// only in the reviewed Connect of `AgentIntegrationStatusStore`; this model
/// keeps the state the pane and the Ensemble read. All file work runs off the
/// main actor.
@MainActor
@Observable
final class GrokToolServerSetupModel {
    typealias Status = AntigravityToolServerSetupModel.Status

    private(set) var status: Status = .unknown

    @ObservationIgnored let destination: URL
    @ObservationIgnored let entryName: String
    @ObservationIgnored let cliPath: String

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        cliURL: URL = CLIInstaller().source,
        identity: RafuAppIdentity = .current
    ) {
        destination = GrokToolServerConfiguration.destination(
            home: home, environment: environment)
        entryName = GrokToolServerConfiguration.entryName(for: identity)
        cliPath = cliURL.path
    }

    /// Reads the file off the main actor.
    func refresh() async {
        let result = await GrokToolServerSetupIO.status(
            destination: destination, cliPath: cliPath, entryName: entryName)
        status = Self.status(result)
    }

    /// Records the state from a single-file read (the agent connect notice).
    /// Writes no file.
    func noteStatus(_ status: GrokToolServerConfiguration.Status) {
        self.status = Self.status(status)
    }

    /// Updates the state after a written change.
    func record(_ change: GrokToolServerConfiguration.Change) {
        status = change.removing ? .notConnected : .connected
    }

    static func status(_ status: GrokToolServerConfiguration.Status) -> Status {
        switch status {
        case .notConnected: .notConnected
        case .connected: .connected
        case .stale: .stale
        }
    }

    /// Words for a failure. Never includes file content. When Rafu cannot
    /// edit the file safely, the words give the command that adds the same
    /// entry by hand.
    func explanation(_ error: AgentHookConfigurationError) -> String {
        Self.explanation(
            error,
            manualCommand: GrokToolServerConfiguration.manualCommand(
                cliPath: cliPath, entryName: entryName))
    }

    static func explanation(_ error: AgentHookConfigurationError, manualCommand: String)
        -> String
    {
        switch error {
        case .symlinkedConfiguration:
            "The Grok Build config.toml is a symbolic link. Rafu does not edit linked files; nothing was changed."
        case .unparseableConfiguration, .unexpectedStructure:
            "Rafu cannot edit the Grok Build config.toml safely: it has a form Rafu does not read, or another entry uses Rafu's name. Nothing was changed. To add Rafu's tools by hand, run: \(manualCommand)"
        case .configurationTooLarge:
            "The Grok Build config.toml is larger than 1 MB; nothing was changed."
        case .changedSinceReview:
            "The file changed after the review. Review the change again; nothing was written."
        case .helperMissing, .fileSystemFailure:
            "Rafu could not read or write the Grok Build config.toml. Check its permissions and try again."
        }
    }
}

/// The setup model's blocking work, always off the main actor.
nonisolated enum GrokToolServerSetupIO {
    @concurrent
    static func status(destination: URL, cliPath: String, entryName: String) async
        -> GrokToolServerConfiguration.Status
    {
        GrokToolServerConfiguration.readStatus(
            destination: destination, cliPath: cliPath, entryName: entryName)
    }

    /// `nil` when Rafu cannot read the file.
    @concurrent
    static func statusIfKnown(destination: URL, cliPath: String, entryName: String) async
        -> GrokToolServerConfiguration.Status?
    {
        GrokToolServerConfiguration.readStatusIfKnown(
            destination: destination, cliPath: cliPath, entryName: entryName)
    }

    @concurrent
    static func prepare(destination: URL, cliPath: String, entryName: String, removing: Bool)
        async -> Result<GrokToolServerConfiguration.Change, AgentHookConfigurationError>
    {
        do {
            return .success(
                try GrokToolServerConfiguration.prepare(
                    destination: destination, cliPath: cliPath, entryName: entryName,
                    removing: removing))
        } catch {
            return .failure(error)
        }
    }

    @concurrent
    static func apply(_ change: GrokToolServerConfiguration.Change) async
        -> Result<Void, AgentHookConfigurationError>
    {
        do {
            try GrokToolServerConfiguration.apply(change)
            return .success(())
        } catch {
            return .failure(error)
        }
    }
}

/// The words of the Grok Build tool entry.
nonisolated enum GrokToolServerCopy {
    static let footer =
        "Rafu adds one entry to ~/.grok/config.toml after you review it. The entry stays in the file. It gives tools only to a Grok Build that Rafu's own grok command starts in an Ensemble terminal; everywhere else it gives no tools. The entry names the Ensemble values that Grok passes to Rafu's program; no token is written. Ensemble Agent control still decides each change."

    static func summary(_ change: GrokToolServerConfiguration.Change) -> String {
        if change.isNoOp {
            return change.removing
                ? "Rafu's entry is not in this file." : "Rafu's entry is already in this file."
        }
        return
            "One entry named \(change.entryName) changes. Other tool servers and settings stay as they are, byte for byte."
    }

    static func detail(_ change: GrokToolServerConfiguration.Change) -> String {
        var parts: [String] = []
        if change.before != nil, !change.isNoOp {
            parts.append(
                "Rafu first saves a copy of the file next to it, named \(change.destination.lastPathComponent).rafu-backup-<date>."
            )
        }
        if !change.removing {
            parts.append(
                "Grok Build starts this program each time a session starts. Outside an Ensemble terminal, the program gives no tools and ends with Grok Build. The entry holds no token: each ${…} names a value that Grok Build passes from its own environment."
            )
        }
        return parts.joined(separator: " ")
    }
}
