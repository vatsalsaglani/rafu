import Foundation
import RafuCore
import SwiftTerm

/// The Conductor contract surface (ADR 0018, conductor/C0-shim.md): every
/// later phase (C1–C7) compiles against the names in this file verbatim —
/// treat them as a binding, additive-only surface. `ConductorAdapterRegistry`
/// lists the eight roster adapters; `ConductorCLIAdapter` is the one seam a
/// vendor CLI is reached through, and no view or engine ever switches on
/// `ConductorCLIID` directly.
///
/// Every type here is a pure value type declared `nonisolated` directly in
/// its PRIMARY declaration (never a bare `extension`) — `RafuApp`'s
/// `.defaultIsolation(MainActor.self)` does not propagate `nonisolated` into
/// a later `extension` block, which would otherwise silently become
/// `@MainActor` and trap (`SIGTRAP`) the first time it ran off-main (see
/// `docs/references/nonisolated-extension-isolation-trap.md`, and
/// `UsageProviderCore.swift` for the established pattern this file follows).

// MARK: - Identity

/// The supported agent-CLI roster (conductor/README.md). Case order is
/// binding: `ConductorAdapterRegistry.all` is pinned to `allCases` order and
/// a completeness test asserts the two stay in lockstep.
///
/// Deliberately no custom `init(from:)`: unlike `WorkspaceNavigatorMode`
/// (whose tolerant decode protects window restoration), a provider this
/// build does not know is not something to silently rewrite — an agent file
/// naming an unknown provider must fail loudly, not quietly bind the role to
/// a different vendor's subscription.
nonisolated enum ConductorCLIID: String, CaseIterable, Codable, Sendable {
    case claudeCode
    case codex
    case openCode
    case cline
    case kimi
    case geminiCLI
    /// xAI's Grok Build (`grok`). It took the place of the Cursor CLI row:
    /// on a 2.x install `cursor-agent` is the same program.
    case grokBuild
    case antigravity

    /// Human-readable label for Settings rows and role pickers. Pure — no
    /// localization table, no I/O.
    var displayName: String {
        switch self {
        case .claudeCode: "Claude Code"
        case .codex: "Codex"
        case .openCode: "OpenCode"
        case .cline: "Cline"
        case .kimi: "Kimi CLI"
        case .geminiCLI: "Gemini CLI"
        case .grokBuild: "Grok Build"
        case .antigravity: "Antigravity"
        }
    }
}

/// How much a role may mutate (ADR 0018: "Rafu creates worktrees; models
/// never do"). There is deliberately NO "full access to the main checkout"
/// level — a mutating role is always confined to a Rafu-created worktree, so
/// the blast radius is bounded by construction. A `readOnly` role may not
/// write to the repository, but it must be able to write its one required
/// artifact inside the run's `RAFU_HANDOFF` directory.
nonisolated enum ConductorAutonomy: String, CaseIterable, Codable, Hashable, Sendable {
    /// Reads the checkout without repository writes. Writes inside the run's
    /// `RAFU_HANDOFF` directory are required and allowed.
    case readOnly
    /// Writes freely, but only inside the Rafu-created `rafu/run-<id>`
    /// worktree.
    case worktreeWrite
}

/// One selectable model for a role. `source` records where the choice came
/// from so the UI can distinguish a shipped default from something the CLI
/// listed at runtime or the user typed by hand.
nonisolated struct ConductorModelChoice: Codable, Equatable, Hashable, Identifiable, Sendable {
    /// The exact string handed to the CLI (`--model <id>`), and this
    /// choice's `Identifiable` identity.
    let id: String
    let displayName: String
    let source: ModelSource

    nonisolated enum ModelSource: String, CaseIterable, Codable, Sendable {
        /// Shipped with the adapter.
        case curated
        /// Returned by the CLI's own listing command at runtime.
        case discovered
        /// Typed by the user; Rafu makes no claim it exists.
        case custom
    }

}

// MARK: - Adapter contract

/// What a binary-discovery probe found. `installed == false` is an honest,
/// expected answer — adapters degrade rather than guess (ADR 0018).
nonisolated struct AdapterProbe: Equatable, Sendable {
    let installed: Bool
    /// ABSOLUTE path to the CLI. Never a bare command name: the terminal's
    /// base environment carries no `PATH` at all (see
    /// `TerminalProcessSpec.resolvedLaunch()`), and the curated
    /// `RafuConductorEnvironment.curatedPath` handed to the child is not
    /// guaranteed to contain wherever this CLI was actually installed.
    let executableURL: URL?
    let version: String?

    /// The "we looked and it is not here" answer every stub adapter returns.
    static let notInstalled = AdapterProbe(installed: false, executableURL: nil, version: nil)
}

/// Delegated auth status (ADR 0018: Rafu never stores, reads, copies, or
/// proxies any provider credential for inference). An adapter may check for
/// the PRESENCE of a vendor credential file and read its expiry metadata; it
/// must NEVER read a token value, and the `hint` is user-facing instruction
/// text ("run `codex login` in a terminal"), never a secret.
///
/// Deliberately NOT `Codable`: auth status is a live probe result, never
/// something Rafu persists.
nonisolated enum AdapterAuthStatus: Equatable, Sendable {
    case authenticated
    case notAuthenticated(hint: String)
    /// Rafu could not determine sign-in state. `reason` explains WHY when the
    /// adapter knows — e.g. the CLI offers no non-interactive status command —
    /// so the row can say something better than a bare shrug. `nil` means the
    /// probe simply returned nothing conclusive.
    ///
    /// Unknown NEVER blocks a run: auth status is informational, and the CLI
    /// itself remains the authority at launch time (ADR 0018 delegated auth).
    case unknown(reason: String? = nil)
}

/// One resolved child-process launch. Argument ARRAY only — never a shell
/// string (standing invariant; ADR 0018 restates it for agent CLIs).
nonisolated struct AdapterInvocation: Equatable, Sendable {
    /// Absolute path to the CLI binary.
    let executableURL: URL
    let arguments: [String]
    /// Minimal, explicit additions to the child environment; always a
    /// superset of `RafuConductorEnvironment.childEnvironment(...)`, so it
    /// always carries `RAFU_HANDOFF`, `RAFU_RUN_DIR`, and the curated
    /// `PATH`. An adapter may add what its own CLI needs; nothing is
    /// inherited from the user's environment.
    let environment: [String: String]
}

/// Whether an adapter can enforce the `readOnly` contract while still
/// permitting the required handoff write. An unverified mapping is
/// unsupported: Rafu must reject it before a paid agent process starts.
nonisolated enum ConductorReadOnlyHandoffSupport: Equatable, Sendable {
    case supported
    case unsupported(reason: String)
}

/// The one seam an external agent CLI is reached through.
///
/// Explicitly `nonisolated` on the protocol itself (mirrors
/// `UsageFetchStrategy` and the shipped `AISecretStoring`) — without it,
/// `RafuApp`'s default `MainActor` isolation would infer every requirement
/// as `@MainActor`, making conforming types unusable from the off-main probe
/// and run pipelines. This is NON-NEGOTIABLE for later phases.
nonisolated protocol ConductorCLIAdapter: Sendable {
    var id: ConductorCLIID { get }

    /// Whether this adapter is offered by default before the user has ever
    /// touched its Settings toggle. Enabling only makes the CLI SELECTABLE;
    /// nothing executes without a visible, user-initiated run (ADR 0018).
    var defaultEnabled: Bool { get }

    /// `true` when `discoverModels()` can actually list models, so Settings
    /// can decide whether to offer "Refresh models" WITHOUT performing I/O
    /// at construction. Pure — never probes.
    var supportsModelDiscovery: Bool { get }

    /// Whether this adapter can keep repository files read-only while it
    /// permits writes only inside `RAFU_HANDOFF`.
    var readOnlyHandoffSupport: ConductorReadOnlyHandoffSupport { get }

    /// Binary path, version string, `installed`.
    func probe() async -> AdapterProbe

    /// Presence/metadata checks ONLY; never reads a token value.
    func authStatus() async -> AdapterAuthStatus

    /// Shipped defaults. MUST be pure and synchronous — Settings calls this
    /// while building its rows, before any refresh.
    func curatedModels() -> [ConductorModelChoice]

    /// `nil` when the CLI has no listing command.
    func discoverModels() async -> [ConductorModelChoice]?

    /// Maps a role invocation onto this CLI's headless mode. Pure: builds
    /// argv, never spawns.
    ///
    /// `runDirectory` and `handoffDirectory` are BOTH passed explicitly and
    /// NEITHER is derived from the other:
    ///
    /// - `runDirectory` is the run root, `.rafu/runs/<id>/` — the run's whole
    ///   evidence directory (ADR 0018: "the diff is the gate").
    /// - `handoffDirectory` is where THIS step writes its artifact.
    ///
    /// They may be the same directory (a single-step run writing straight
    /// into the run root) or the handoff may sit inside the run root
    /// (`.rafu/runs/<id>/<step>/`). Deriving one from the other by walking
    /// parents is forbidden: getting it wrong once would point
    /// `RAFU_RUN_DIR` at the SHARED `.rafu/runs/` root, where a
    /// `worktreeWrite` role could read and clobber other runs' evidence,
    /// silently and with nothing to fail.
    func invocation(
        prompt: String,
        model: String,
        autonomy: ConductorAutonomy,
        workingDirectory: URL,
        runDirectory: URL,
        handoffDirectory: URL
    ) -> AdapterInvocation
}

nonisolated extension ConductorCLIAdapter {
    /// Fail closed until a real vendor CLI probe proves the scoped-write
    /// contract. Adapters with verified support override this value.
    var readOnlyHandoffSupport: ConductorReadOnlyHandoffSupport {
        .unsupported(
            reason:
                "\(id.displayName) does not have a verified read-only mode that permits the required Ensemble handoff write."
        )
    }

    /// Carries a fail-closed decision through `TerminalProcessSpec`, whose
    /// process seam otherwise has no adapter or autonomy metadata. The
    /// launcher consumes and rejects this marker before it creates a terminal
    /// session, so it never reaches a child process.
    func environmentForLaunch(
        _ environment: [String: String],
        autonomy: ConductorAutonomy
    ) -> [String: String] {
        guard autonomy == .readOnly,
            case .unsupported(let reason) = readOnlyHandoffSupport
        else {
            return environment
        }
        var result = environment
        result[RafuConductorEnvironment.readOnlyHandoffUnsupportedReason] = reason
        return result
    }

    func invocationForLaunch(
        _ invocation: AdapterInvocation,
        autonomy: ConductorAutonomy
    ) -> AdapterInvocation {
        AdapterInvocation(
            executableURL: invocation.executableURL,
            arguments: invocation.arguments,
            environment: environmentForLaunch(invocation.environment, autonomy: autonomy))
    }
}

// MARK: - Child-process environment

/// The environment variables every Conductor child receives. Named constants
/// because adapters, the run engine, and role prompts all have to agree on
/// them verbatim.
nonisolated enum RafuConductorEnvironment {
    /// Directory the role must write its handoff artifact into.
    static let handoff = "RAFU_HANDOFF"
    /// The run's `.rafu/runs/<id>/` root.
    static let runDirectory = "RAFU_RUN_DIR"
    /// Search path for the child and anything it shells out to.
    static let path = "PATH"
    /// Internal launch marker for a read-only adapter that cannot permit the
    /// required handoff write. The workspace launcher removes the run from
    /// the spawn path before this value can reach a child.
    static let readOnlyHandoffUnsupportedReason =
        "RAFU_INTERNAL_READ_ONLY_HANDOFF_UNSUPPORTED_REASON"

    /// A CURATED search path — deliberately NOT the user's inherited
    /// `PATH`.
    ///
    /// A PTY child gets no `PATH` at all (`SwiftTerm.Terminal
    /// .getEnvironmentVariables()` omits it), and `execvp` would then fall
    /// back to `confstr(_CS_PATH)` — roughly `/usr/bin:/bin` — which reaches
    /// neither Homebrew nor a user-local bin directory. Every agent CLI on
    /// the roster is a Node/Bun program that resolves an interpreter through
    /// a shebang and then shells out to `git` and friends, so an empty
    /// search path fails the child at its first subprocess.
    ///
    /// Forwarding the user's real `PATH` would be the easy fix and the wrong
    /// one: it is unbounded, user-mutable trust reaching an agent process
    /// (ADR 0018 keeps the child environment minimal and explicit). This
    /// fixed list is auditable in a diff instead. An adapter whose probe
    /// found the CLI somewhere else may PREPEND that executable's own
    /// directory; nothing here inherits.
    ///
    /// `~/.local/bin` is included because several roster CLIs install there by
    /// default. It is the one home-relative entry, expanded from
    /// `FileManager.homeDirectoryForCurrentUser` rather than read from the
    /// environment, so it stays as auditable as the fixed entries. Version
    /// managers that resolve an interpreter through a per-version shim
    /// directory (nvm, fnm, volta) are deliberately NOT guessed at here: an
    /// adapter that probes such an install is responsible for prepending the
    /// directory its own executable needs.
    static var curatedPath: String {
        let localBin = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/bin", isDirectory: true).path
        return "/usr/local/bin:/opt/homebrew/bin:\(localBin):/usr/bin:/bin:/usr/sbin:/sbin"
    }

    /// Directories where Node/Bun version managers put globally installed
    /// CLIs. **DISCOVERY ONLY** — this is never handed to a child process;
    /// the child's `PATH` stays `curatedPath` plus, at most, the parent
    /// directory of the executable an adapter actually resolved (ADR 0018's
    /// minimal, explicit, non-inherited child environment).
    ///
    /// Why this exists: Rafu.app launched from Finder inherits launchd's
    /// minimal `PATH` (`/usr/bin:/bin:/usr/sbin:/sbin`) — NOT the login
    /// shell's. A CLI installed under nvm therefore resolves fine when you
    /// run `which cline` in Terminal and is invisible to the running app,
    /// which reads as a flatly wrong "Not found on this Mac".
    ///
    /// nvm keeps a directory per installed Node version, so those are
    /// enumerated newest-name-first; everything else is a single fixed
    /// directory. Nonexistent entries are dropped, so this costs one shallow
    /// directory read on a machine that uses none of them.
    static var versionManagerBinDirectories: [URL] {
        let manager = FileManager.default
        let home = manager.homeDirectoryForCurrentUser
        var directories: [URL] = []

        // nvm / nodenv / n keep one directory per installed version.
        let versioned: [(root: String, suffix: String)] = [
            (".nvm/versions/node", "bin"),
            (".fnm/node-versions", "installation/bin"),
            ("n/versions/node", "bin"),
            (".nodenv/versions", "bin"),
        ]
        for entry in versioned {
            let root = home.appendingPathComponent(entry.root, isDirectory: true)
            guard
                let children = try? manager.contentsOfDirectory(
                    at: root, includingPropertiesForKeys: nil)
            else { continue }
            for child in children.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }) {
                directories.append(child.appendingPathComponent(entry.suffix, isDirectory: true))
            }
        }

        // Single fixed directories.
        for fixed in [
            ".volta/bin",
            ".asdf/shims",
            ".bun/bin",
            ".deno/bin",
            ".config/yarn/global/node_modules/.bin",
            ".yarn/bin",
            ".npm-global/bin",
        ] {
            directories.append(home.appendingPathComponent(fixed, isDirectory: true))
        }

        return directories.filter { url in
            var isDirectory: ObjCBool = false
            let exists = manager.fileExists(atPath: url.path, isDirectory: &isDirectory)
            return exists && isDirectory.boolValue
        }
    }

    /// The search path adapters DISCOVER with: the host's own `PATH` (rich
    /// when Rafu was launched from a shell, near-useless under launchd),
    /// then the curated entries, then version-manager directories.
    /// Deduplicated, absolute components only.
    ///
    /// Deliberately distinct from `curatedPath`: widening where Rafu will
    /// LOOK for a CLI is not the same as widening what a child inherits, and
    /// only the former is safe to derive from the user's environment.
    ///
    /// Rafu's own Ensemble launcher folders (`rafu-canvas-shell-<id>`) never
    /// appear. When Rafu is started from one of its own terminals, that
    /// folder leads the inherited `PATH`; its `claude` and `codex` scripts
    /// run `$RAFU_CANVAS_BRIDGE_CLI`, which a curated child environment does
    /// not have, so a discovered wrapper exits at once with status 127.
    static func discoverySearchPath(
        hostSearchPath: String = ProcessInfo.processInfo.environment[
            RafuConductorEnvironment.path] ?? ""
    ) -> String {
        var seen: Set<String> = []
        var components: [String] = []
        let candidates =
            withoutLauncherFolders(hostSearchPath).split(separator: ":").map(String.init)
            + curatedPath.split(separator: ":").map(String.init)
            + versionManagerBinDirectories.map(\.path)
        for component in candidates
        where component.hasPrefix("/") && seen.insert(component).inserted {
            components.append(component)
        }
        return components.joined(separator: ":")
    }

    /// `path` without any Rafu Ensemble launcher folder (a component whose
    /// last name starts with `CanvasBridgeLaunch.wrapperDirectoryPrefix`).
    /// The other components keep their order.
    static func withoutLauncherFolders(_ path: String) -> String {
        path.split(separator: ":", omittingEmptySubsequences: false)
            .filter { component in
                let name = component.split(separator: "/").last.map(String.init) ?? ""
                return !name.hasPrefix(CanvasBridgeLaunch.wrapperDirectoryPrefix)
            }
            .joined(separator: ":")
    }

    /// The minimal, explicit environment every Conductor child receives: the
    /// two `RAFU_` directories plus the curated `PATH`, and nothing
    /// inherited (ADR 0018: minimal explicit child env; no credentials are
    /// ever forwarded).
    ///
    /// Both directories are passed EXPLICITLY and neither is derived from
    /// the other — see `ConductorCLIAdapter.invocation` for why walking
    /// parent directories to find the run root is forbidden. Adapters may
    /// add keys their own CLI needs on top of these.
    static func childEnvironment(runDirectory: URL, handoffDirectory: URL) -> [String: String] {
        [
            handoff: handoffDirectory.path,
            self.runDirectory: runDirectory.path,
            path: curatedPath,
        ]
    }
}

/// The exact tuple `SwiftTerm`'s `startProcess` takes, produced by
/// `TerminalProcessSpec.resolvedLaunch()` so the mapping is testable without
/// a PTY, an `NSView`, or a spawn.
nonisolated struct TerminalLaunchArguments: Equatable, Sendable {
    let executable: String
    let arguments: [String]
    /// `"KEY=VALUE"` strings — NOT a dictionary. SwiftTerm's `startProcess`
    /// takes `[String]?`.
    let environment: [String]?
    /// `nil` for the Conductor path: `execName` exists to fake a login shell
    /// (`-zsh`), which an agent CLI must not pretend to be.
    let execName: String?
    let currentDirectory: String?
}

/// "Spawn THIS executable with THIS argv, cwd, and env under the terminal
/// PTY, labelled with a role badge" — the C0 seam that lets
/// `WorkspaceTerminalController` host an agent CLI instead of a login shell
/// (conductor/C0-shim.md). Until C1 the spec path is exercised by tests only.
nonisolated struct TerminalProcessSpec: Equatable, Sendable {
    /// ABSOLUTE path — see `resolvedLaunch()`'s note about `PATH`.
    let executableURL: URL
    let arguments: [String]
    let currentDirectoryPath: String
    /// Explicit additions merged OVER the terminal base variables.
    let environment: [String: String]
    /// Short role label ("advisor", "implementor") shown as the session's
    /// name in the terminal tab and panel row.
    let roleBadge: String
    /// The vendor identity for a tokenless interactive Agent Terminal.
    /// `nil` preserves ordinary login shells.
    var agentProvider: ConductorCLIID? = nil
    /// The agent profile name of an Agent Terminal started with a profile
    /// ("Personal"); `nil` for the default account and for other children.
    /// A name only: no folder and no id.
    var agentProfileName: String? = nil
    /// How this child appears in the Resources surface — e.g.
    /// "implementor • Codex". `nil` for a plain login shell, which keeps its
    /// existing "Terminal N" naming (C7 accounting).
    let resourceAttribution: String?

    init(
        executableURL: URL,
        arguments: [String],
        currentDirectoryPath: String,
        environment: [String: String],
        roleBadge: String,
        resourceAttribution: String? = nil,
        agentProvider: ConductorCLIID? = nil,
        agentProfileName: String? = nil
    ) {
        self.executableURL = executableURL
        self.arguments = arguments
        self.currentDirectoryPath = currentDirectoryPath
        self.environment = environment
        self.roleBadge = roleBadge
        self.resourceAttribution = resourceAttribution
        self.agentProvider = agentProvider
        self.agentProfileName = agentProfileName
    }

    /// Pure mapping onto `SwiftTerm.LocalProcessTerminalView.startProcess`.
    /// Declared in the PRIMARY body (never a bare extension) so it stays
    /// genuinely `nonisolated`.
    ///
    /// The base variables come from `SwiftTerm.Terminal
    /// .getEnvironmentVariables()` (TERM, COLORTERM, LANG, plus LOGNAME/
    /// USER/DISPLAY/LC_TYPE/HOME when present). SwiftTerm 1.14.0
    /// deliberately OMITS `PATH` from that set, so a PTY child inherits no
    /// search path — which is exactly why `AdapterInvocation.executableURL`
    /// and `TerminalProcessSpec.executableURL` must be absolute, and why a
    /// Conductor child's `PATH` comes from
    /// `RafuConductorEnvironment.curatedPath` through the adapter's
    /// `environment` rather than from anything the terminal supplies.
    ///
    /// The result is SORTED so it is deterministic and assertable.
    func resolvedLaunch() -> TerminalLaunchArguments {
        var merged: [String: String] = [:]
        for entry in SwiftTerm.Terminal.getEnvironmentVariables() {
            guard let separator = entry.firstIndex(of: "=") else { continue }
            merged[String(entry[entry.startIndex..<separator])] = String(
                entry[entry.index(after: separator)...])
        }
        for (key, value) in environment {
            merged[key] = value
        }
        return TerminalLaunchArguments(
            executable: executableURL.path,
            arguments: arguments,
            environment: merged.map { "\($0.key)=\($0.value)" }.sorted(),
            execName: nil,
            currentDirectory: currentDirectoryPath)
    }
}
