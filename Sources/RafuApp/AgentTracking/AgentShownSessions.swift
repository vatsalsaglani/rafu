import Foundation
import Observation
import RafuCore

/// The one place that knows when a terminal shows another Claude Code
/// conversation than the one that started in it (`ClaudeShownSession`).
///
/// `AgentActivityStore` and `ChatTerminalSignal` read it, and all other parts
/// read those two. It has one watch for each live Claude Code terminal: at rest
/// that is one file watch and no timer. It logs nothing.
@Observable
@MainActor
final class AgentShownSessions {
    static let shared = AgentShownSessions()

    /// A live terminal with a Claude Code session of its own process tree.
    struct Terminal: Equatable {
        var startSessionID: String
        /// These two change when the session file can be new.
        var isProducingOutput = false
        var updatedAt: Date?
    }

    /// The parts that a test replaces.
    struct Parts {
        var terminals: @MainActor () -> [Terminal] = { AgentShownSessions.liveTerminals() }
        /// The folders where the accounts of Claude Code keep their sessions.
        var projectsDirectories: @MainActor () -> [URL] = {
            [AgentHistoryLocations.resolve().claudeProjectsDirectory]
                + CanvasAgentProfiles.current.profiles.filter { $0.kind == .claude }.map {
                    URL(filePath: $0.configDirectory, directoryHint: .isDirectory)
                        .appending(path: "projects", directoryHint: .isDirectory)
                }
        }
        /// The file can come a moment after the session, with no other sign.
        var lateLook: Duration = .seconds(2)
    }

    private struct Watch {
        var terminal: Terminal
        let look: AsyncStream<Void>.Continuation
        let task: Task<Void, Never>
    }

    /// The conversation on the screen, by the id of the start session. Only for
    /// terminals that show another one.
    private var shown: [String: String] = [:]
    @ObservationIgnored private var watches: [String: Watch] = [:]
    @ObservationIgnored private var observation: LiveActivityObservation<[Terminal]>?
    @ObservationIgnored private let parts: Parts

    init(parts: Parts = Parts()) { self.parts = parts }

    func shownSessionID(startSessionID: String) -> String? { shown[startSessionID] }

    /// Called one time, at the app start.
    func start() {
        guard observation == nil else { return }
        let observation = LiveActivityObservation(
            read: { [weak self] in self?.parts.terminals() ?? [] },
            apply: { [weak self] in self?.apply($0) })
        self.observation = observation
        observation.start()
    }

    func stop() {
        observation?.stop()
        observation = nil
        apply([])
    }

    private static func liveTerminals() -> [Terminal] {
        let store = AgentActivityStore.shared
        return WorkspaceWindowRegistry.shared.sessionSnapshots()
            .flatMap { $0.session.terminal.sessions }
            .compactMap { controller in
                // As in `ChatTerminalSignal`: a match by folder is a guess.
                // With the shell in front, Claude Code is no longer there.
                guard let own = store.ownSession(for: controller), own.provider == .claude,
                    let shell = controller.shellProcessID, own.ancestorProcessIDs.contains(shell),
                    controller.agentIdentity.foreground != .shell
                else { return nil }
                return Terminal(
                    startSessionID: own.sessionID,
                    isProducingOutput: controller.isProducingOutput, updatedAt: own.updatedAt)
            }
    }

    private func apply(_ terminals: [Terminal]) {
        let live = Dictionary(
            terminals.map { ($0.startSessionID, $0) }, uniquingKeysWith: { $1 })
        for id in Array(watches.keys) where live[id] == nil {
            watches[id]?.task.cancel()
            watches[id] = nil
            if shown[id] != nil { shown[id] = nil }
        }
        for (id, terminal) in live {
            if let watch = watches[id] {
                guard watch.terminal != terminal else { continue }
                watches[id]?.terminal = terminal
                watch.look.yield()
            } else {
                watches[id] = watch(terminal)
            }
        }
    }

    private func watch(_ terminal: Terminal) -> Watch {
        let id = terminal.startSessionID
        let (looks, look) = AsyncStream.makeStream(
            of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let task = Task { [weak self, parts] in
            guard let file = await Self.startFile(id, looks: looks, look: look, parts: parts)
            else { return }
            for await state in ClaudeShownSession.states(startFile: file, startSessionID: id) {
                // `apply` cancels on this actor, so an old watch never sets a value.
                guard !Task.isCancelled else { return }
                self?.set(state, for: id)
            }
        }
        return Watch(terminal: terminal, look: look, task: task)
    }

    /// Looks now, at each change of the terminal, and one time a moment later.
    private static func startFile(
        _ id: String, looks: AsyncStream<Void>, look: AsyncStream<Void>.Continuation, parts: Parts
    ) async -> URL? {
        func find() async -> URL? {
            await ClaudeShownSession.startFile(
                sessionID: id, projectsDirectories: parts.projectsDirectories())
        }
        if let file = await find() { return file }
        let late = Task {
            try? await Task.sleep(for: parts.lateLook)
            if !Task.isCancelled { look.yield() }
        }
        defer { late.cancel() }
        for await _ in looks {
            if let file = await find() { return file }
        }
        return nil
    }

    private func set(_ state: ClaudeShownSession.State, for id: String) {
        let new: String? =
            if case .background(let session) = state { session.sessionID } else { nil }
        if shown[id] != new { shown[id] = new }
    }
}
