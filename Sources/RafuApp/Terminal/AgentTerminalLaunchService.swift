import Foundation
import RafuCore

nonisolated enum AgentTerminalAvailability: Equatable, Sendable {
    case ready(URL)
    case notInstalled
    case notAuthenticated(String)

    var executableURL: URL? {
        guard case .ready(let url) = self else { return nil }
        return url
    }

    var reason: String? {
        switch self {
        case .ready:
            nil
        case .notInstalled:
            "Not installed — install this CLI to open an Agent Terminal."
        case .notAuthenticated(let hint):
            hint
        }
    }
}

nonisolated struct AgentTerminalOption: Equatable, Identifiable, Sendable {
    let id: ConductorCLIID
    let displayName: String
    let icon: FileIconProvider.Icon
    let availability: AgentTerminalAvailability
    let curatedModels: [String]
    let defaultModel: String?
    /// Visible when a launch shape could not be verified locally. The CLI
    /// still launches bare; Rafu never guesses a vendor model flag.
    let launchVerificationNote: String?
    /// The installed CLI and its version, also when it is not signed in.
    /// For the Agents pane's About row; no extra process runs for them.
    var installedExecutableURL: URL? = nil
    var version: String? = nil

    var isReady: Bool {
        availability.executableURL != nil
    }
}

nonisolated enum AgentTerminalLaunchVerification: Equatable, Sendable {
    case verified
    case hypothesis(String)

    var note: String? {
        guard case .hypothesis(let reason) = self else { return nil }
        return reason
    }
}

/// The interactive invocation table verified from installed CLI `--help`
/// output on 2026-07-26. Kimi was absent and therefore deliberately has no
/// model flag: it launches bare until a future probe verifies the shape.
nonisolated struct AgentTerminalLaunchShape: Equatable, Sendable {
    let interactiveArguments: [String]
    let modelFlag: String?
    let verification: AgentTerminalLaunchVerification

    static func forCLI(_ id: ConductorCLIID) -> AgentTerminalLaunchShape {
        switch id {
        case .claudeCode:
            AgentTerminalLaunchShape(
                interactiveArguments: [], modelFlag: "--model", verification: .verified)
        case .codex:
            AgentTerminalLaunchShape(
                interactiveArguments: [], modelFlag: "--model", verification: .verified)
        case .openCode:
            AgentTerminalLaunchShape(
                interactiveArguments: [], modelFlag: "--model", verification: .verified)
        case .cline:
            AgentTerminalLaunchShape(
                interactiveArguments: ["--tui"], modelFlag: "--model", verification: .verified)
        case .kimi:
            AgentTerminalLaunchShape(
                interactiveArguments: [],
                modelFlag: nil,
                verification: .hypothesis(
                    "Kimi CLI was not installed during verification. Rafu will launch it bare and omit the model until `kimi --help` confirms the flag."
                ))
        case .geminiCLI:
            AgentTerminalLaunchShape(
                interactiveArguments: [], modelFlag: "--model", verification: .verified)
        case .grokBuild:
            // `grok` 2.0.13 `--help`: `--model` sets the session model.
            // Rafu passes no permission mode and no `--always-approve`.
            AgentTerminalLaunchShape(
                interactiveArguments: [], modelFlag: "--model", verification: .verified)
        case .antigravity:
            // `agy` 1.5.20 `--help`: `--model` sets the session model. No
            // `--mode`, no skip-permissions flag: Rafu passes neither.
            AgentTerminalLaunchShape(
                interactiveArguments: [], modelFlag: "--model", verification: .verified)
        }
    }

    func arguments(model: String?) -> [String] {
        var result = interactiveArguments
        let trimmed = model?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty, let modelFlag {
            result += [modelFlag, trimmed]
        }
        return result
    }
}

nonisolated enum AgentTerminalLaunchError: Error, Equatable, Sendable {
    case unavailable
    case startingDirectoryOutsideWorkspace
    /// The profile belongs to the other agent (a Codex profile for Claude
    /// Code, or a profile for an agent that has none).
    case profileForOtherAgent
    /// The profile's folder is not a folder now. The start fails; it never
    /// falls back to the default account.
    case profileFolderMissing
}

/// Resolves the adapter registry into launch options, then maps one ready
/// option to the existing terminal process-spec seam. It performs no spawn
/// and gives the child a small fixed environment: the curated `PATH`, and
/// with an agent profile the one folder variable of that profile's kind
/// (`CLAUDE_CONFIG_DIR` or `CODEX_HOME`).
@MainActor
struct AgentTerminalLaunchService {
    private let workspaceRoot: URL
    private let adapters: [any ConductorCLIAdapter]
    private let defaultModelStore: ConductorDefaultModelStore
    private let folderExists: (String) -> Bool

    init(
        workspaceRoot: URL,
        adapters: [any ConductorCLIAdapter] = ConductorAdapterRegistry.all,
        defaultModelStore: ConductorDefaultModelStore = ConductorDefaultModelStore(),
        folderExists: @escaping (String) -> Bool = AgentProfileStore.folderExists
    ) {
        self.workspaceRoot = workspaceRoot.standardizedFileURL
        self.adapters = adapters
        self.defaultModelStore = defaultModelStore
        self.folderExists = folderExists
    }

    /// The session name of an Agent Terminal: "Claude Code", or with a
    /// profile "Claude Code · Personal". The tab and the session rows show it.
    nonisolated static func title(displayName: String, profileName: String?) -> String {
        guard let profileName else { return displayName }
        return "\(displayName) · \(profileName)"
    }

    /// One stable row per injected registry entry. A CLI whose auth state is
    /// genuinely unknowable remains launchable: the adapter contract makes
    /// the vendor CLI the authority in that case.
    func options() async -> [AgentTerminalOption] {
        var result: [AgentTerminalOption] = []
        result.reserveCapacity(adapters.count)

        for adapter in adapters {
            guard !Task.isCancelled else { break }
            let availability: AgentTerminalAvailability
            let probe = await adapter.probe()
            guard !Task.isCancelled else { break }
            if probe.installed, let executableURL = probe.executableURL {
                let authStatus = await adapter.authStatus()
                guard !Task.isCancelled else { break }
                switch authStatus {
                case .authenticated, .unknown:
                    availability = .ready(executableURL)
                case .notAuthenticated(let hint):
                    availability = .notAuthenticated(hint)
                }
            } else {
                availability = .notInstalled
            }

            let storedDefault = defaultModelStore.defaultModel(for: adapter.id)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let shape = AgentTerminalLaunchShape.forCLI(adapter.id)
            result.append(
                AgentTerminalOption(
                    id: adapter.id,
                    displayName: adapter.id.displayName,
                    icon: ConductorCLIIcons.icon(for: adapter.id),
                    availability: availability,
                    curatedModels: adapter.curatedModels().map(\.id),
                    defaultModel: storedDefault.isEmpty ? nil : storedDefault,
                    launchVerificationNote: shape.verification.note,
                    installedExecutableURL: probe.installed ? probe.executableURL : nil,
                    version: probe.installed ? probe.version : nil
                ))
        }
        return result
    }

    /// Pure process mapping. The selected directory is normalized and must
    /// remain at or below the workspace root.
    ///
    /// `profile` (Claude Code and Codex only) applies the same rules as an
    /// Ensemble node: the kind's one folder variable is set through
    /// `AgentProfileEnvironment`, and a profile whose folder is missing
    /// throws `profileFolderMissing`. It never falls back to the default
    /// account. `nil` is the default account and adds no key.
    func specification(
        option: AgentTerminalOption,
        model: String?,
        startingDirectory: URL,
        profile: AgentProfile? = nil
    ) throws -> TerminalProcessSpec {
        guard let executableURL = option.availability.executableURL else {
            throw AgentTerminalLaunchError.unavailable
        }
        let directory = startingDirectory.standardizedFileURL.resolvingSymlinksInPath()
        guard Self.isStartingDirectory(directory, inside: workspaceRoot) else {
            throw AgentTerminalLaunchError.startingDirectoryOutsideWorkspace
        }

        let shape = AgentTerminalLaunchShape.forCLI(option.id)
        var environment = [
            RafuConductorEnvironment.path: Self.curatedPath(prependingParentOf: executableURL)
        ]
        // `agy` reports its state (working, waiting for approval, done) over
        // OSC 7501 only when the terminal asks for it.
        if option.id == .antigravity {
            environment[AntigravityTerminalStatus.environmentKey] =
                AntigravityTerminalStatus.environmentValue
        }
        if let profile {
            guard profile.kind.cli == option.id else {
                throw AgentTerminalLaunchError.profileForOtherAgent
            }
            guard folderExists(profile.configDirectory) else {
                throw AgentTerminalLaunchError.profileFolderMissing
            }
            environment = AgentProfileEnvironment.apply(profile, to: environment)
        }
        let title = Self.title(displayName: option.displayName, profileName: profile?.name)
        return TerminalProcessSpec(
            executableURL: executableURL,
            arguments: shape.arguments(model: model),
            currentDirectoryPath: directory.path,
            environment: environment,
            roleBadge: title,
            resourceAttribution: "\(title) (agent terminal)",
            agentProvider: option.id,
            agentProfileName: profile?.name
        )
    }

    static func isStartingDirectory(_ candidate: URL, inside workspaceRoot: URL) -> Bool {
        guard candidate.isFileURL, workspaceRoot.isFileURL else { return false }
        let rootPath = workspaceRoot.standardizedFileURL.resolvingSymlinksInPath().path
        let candidatePath = candidate.standardizedFileURL.resolvingSymlinksInPath().path
        return candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/")
    }

    private static func curatedPath(prependingParentOf executableURL: URL) -> String {
        let curated = RafuConductorEnvironment.curatedPath
        let executableDirectory = executableURL.deletingLastPathComponent().standardizedFileURL.path
        let components = curated.split(separator: ":").map(String.init)
        guard !components.contains(executableDirectory) else { return curated }
        return "\(executableDirectory):\(curated)"
    }
}
