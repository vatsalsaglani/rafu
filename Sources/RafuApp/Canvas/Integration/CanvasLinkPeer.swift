import Darwin
import Foundation
import RafuCore

/// One running process, and never a later one that got the same id.
nonisolated struct ProcessIdentity: Hashable, Sendable {
    let processID: Int32
    /// The start time from the kernel, in microseconds.
    let startedAt: UInt64

    /// The process at the other end of a connected Unix socket. Read it when the
    /// connection is accepted. Nil when the kernel gives no process.
    static func peer(ofSocket descriptor: Int32) -> ProcessIdentity? {
        var processID: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERPID, &processID, &length) == 0 else {
            return nil
        }
        return CanvasLinkPeer.Processes.record(of: processID)?.identity
    }
}

/// Which Claude Code conversation does the tool helper at the other end of a
/// socket serve?
///
/// The helper claims nothing. The kernel names its process, and all other facts
/// come from that process and its parent. A fact that is not there, or that
/// changes during the check, gives no answer. Nothing here logs a path or an
/// argument, and only the conversation id leaves the arguments.
nonisolated enum CanvasLinkPeer {
    /// The Claude Code process that started the helper.
    struct Conversation: Equatable, Sendable {
        /// In lower case.
        let id: String
        let process: ProcessIdentity
    }

    struct Record: Equatable, Sendable {
        let identity: ProcessIdentity
        let parent: Int32
    }

    /// The reads that a test replaces.
    struct Processes: Sendable {
        var record: @Sendable (Int32) -> Record? = { record(of: $0) }
        /// Where the program of a process is now, and where it was at its start.
        var programPaths: @Sendable (Int32) -> [String] = {
            DarwinTerminalProcessInspector().programPaths(processID: $0)
        }
        var describe: @Sendable (Int32) -> TerminalProcessDescription? = {
            DarwinTerminalProcessInspector().describe(
                processID: $0, argumentLimit: maximumArguments)
        }

        static func record(of processID: Int32) -> Record? {
            guard processID > 1 else { return nil }
            var info = proc_bsdinfo()
            let size = Int32(MemoryLayout<proc_bsdinfo>.size)
            guard proc_pidinfo(processID, PROC_PIDTBSDINFO, 0, &info, size) == size else {
                return nil
            }
            return Record(
                identity: ProcessIdentity(
                    processID: processID,
                    startedAt: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec),
                parent: Int32(bitPattern: info.pbi_ppid))
        }
    }

    static let maximumArguments = 16

    /// - Parameter commandLineTool: The tool of this app. Rafu and Rafu Lightning
    ///   have different ones, so a helper of one never passes in the other.
    @concurrent
    static func conversation(
        of peer: ProcessIdentity, commandLineTool: URL = CLIInstaller().source,
        processes: Processes = Processes()
    ) async -> Conversation? {
        guard let helper = processes.record(peer.processID), helper.identity == peer,
            isProgram(processes.programPaths(peer.processID), commandLineTool),
            let claude = processes.record(helper.parent),
            let description = processes.describe(helper.parent),
            TerminalForegroundClassifier.classify(description) == .agent(.claudeCode),
            let id = sessionID(in: description.arguments),
            // The reads were slow. Both must still be the same two processes.
            processes.record(peer.processID) == helper,
            processes.record(helper.parent)?.identity == claude.identity
        else { return nil }
        return Conversation(id: id, process: claude.identity)
    }

    /// The Claude Code process that started the helper `peer`. Nil when another
    /// program started it.
    @concurrent
    static func claude(
        of peer: ProcessIdentity, commandLineTool: URL = CLIInstaller().source,
        processes: Processes = Processes()
    ) async -> ProcessIdentity? {
        guard let helper = processes.record(peer.processID), helper.identity == peer,
            isProgram(processes.programPaths(peer.processID), commandLineTool),
            let claude = processes.record(helper.parent),
            TerminalForegroundClassifier.classify(processes.describe(helper.parent))
                == .agent(.claudeCode),
            // The reads were slow. Both must still be the same two processes.
            processes.record(peer.processID) == helper,
            processes.record(helper.parent)?.identity == claude.identity
        else { return nil }
        return claude.identity
    }

    /// An update of Rafu moves or deletes the file of a helper that runs, and the
    /// kernel then gives another path or none. The path at the start stays.
    static func isProgram(_ paths: [String], _ tool: URL) -> Bool {
        let accepted = [tool.standardizedFileURL, tool.resolvingSymlinksInPath()]
            .map { $0.path(percentEncoded: false) }
        return paths.contains(where: accepted.contains)
    }

    /// The one `--session-id` of the arguments, in lower case.
    static func sessionID(in arguments: [String]) -> String? {
        let option = "--session-id"
        var values: [String] = []
        var words = arguments.dropFirst().prefix { $0 != "--" }[...]
        while let word = words.popFirst() {
            if word == option {
                values.append(words.popFirst() ?? "")
            } else if word.hasPrefix(option + "=") {
                values.append(String(word.dropFirst(option.count + 1)))
            }
        }
        guard values.count == 1, let id = values.first, UUID(uuidString: id) != nil else {
            return nil
        }
        return id.lowercased()
    }
}

/// How the bridge learns which helper belongs to the conversation on a screen.
/// The parts that a test replaces.
struct CanvasLinkPeerParts {
    /// By terminal: the Claude Code conversation that it shows in place of the
    /// session that started in it, in lower case. The user's own `/resume` is the
    /// only source of it (`AgentShownSessions`). Every terminal of the app counts.
    var shownConversations: @MainActor () -> [UUID: String] = {
        let store = AgentActivityStore.shared
        var shown: [UUID: String] = [:]
        for snapshot in WorkspaceWindowRegistry.shared.sessionSnapshots() {
            for controller in snapshot.session.terminal.sessions {
                shown[controller.id] = store.shownSessionID(for: controller)?.lowercased()
            }
        }
        return shown
    }
    /// The process chain that the hooks told for a live conversation. Nil when
    /// they told nothing about it.
    var hookProcesses: @MainActor (String) -> [Int32]? = { id in
        AgentActivityStore.shared.sessions.first {
            $0.provider == .claude && $0.state != .ended && $0.sessionID.lowercased() == id
        }?.ancestorProcessIDs
    }
    var conversation: @Sendable (ProcessIdentity) async -> CanvasLinkPeer.Conversation? = {
        await CanvasLinkPeer.conversation(of: $0)
    }
    /// The Claude Code process that started a helper.
    var claude: @Sendable (ProcessIdentity) async -> ProcessIdentity? = {
        await CanvasLinkPeer.claude(of: $0)
    }
    /// One read from the kernel. A later process with the same id does not count.
    var isRunning: @MainActor (ProcessIdentity) -> Bool = {
        CanvasLinkPeer.Processes.record(of: $0.processID)?.identity == $0
    }
}
