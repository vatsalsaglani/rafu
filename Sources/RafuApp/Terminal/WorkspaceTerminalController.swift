import AppKit
import Observation
import RafuCore
import SwiftTerm

/// A terminal session's lifecycle: `.idle` until its view is first mounted
/// (spawn is lazy, ADR 0004), `.running` while the shell is alive, `.bell`
/// while it is alive but has requested attention (BEL received while
/// unfocused — terminal-manager.md T-E; cleared back to `.running` the
/// moment its tab is focused again, `WorkspaceTerminalController
/// .clearAttention()`), and `.exited(code:)` once it has quit — either
/// naturally (SwiftTerm's `processTerminated` delegate callback, `code`
/// carries the real exit status) or via explicit `shutdown()` (`code ==
/// nil`, since no process delivered one there).
nonisolated enum TerminalSessionStatus: Equatable, Sendable {
    case idle
    case running
    case bell
    case exited(code: Int32?)
}

/// Owns the set of terminal sessions for a workspace window (ADR 0004,
/// amended by ADR 0014 and the terminal-manager phase T-A: a session may be
/// parked without an editor tab — see
/// `WorkspaceSession.parkedTerminalSessions`). Sessions are created lazily —
/// the first when the panel opens, more via the tab strip — and all are
/// terminated when the workspace switches.
@Observable
@MainActor
final class WorkspaceTerminalManager {
    private(set) var sessions: [WorkspaceTerminalController] = []
    var selectedID: UUID?

    /// TG-20 is the one owner of Terminal Group metadata. Legacy callers
    /// still create unassigned sessions through the adapters below until
    /// TG-30/TG-42 move them to the aggregate launch API.
    @ObservationIgnored
    private var groupRuntime = TerminalGroupRuntime()
    /// The tracked invalidation point for every immutable Terminal Group
    /// projection. The mutable reducer remains private and unobservable.
    private(set) var terminalGroupRevision: UInt64 = 0
    @ObservationIgnored
    private var capacityReservations:
        [TerminalGroupCapacityReservationID: TerminalGroupCapacityReservationState] = [:]
    @ObservationIgnored
    private var capacityGeneration: UInt64 = 1

    @ObservationIgnored
    private var sessionCounter = 0
    /// Headless construction seam for TG-20 transaction tests. Production
    /// keeps this `nil` and uses the concrete lazy controller constructors.
    @ObservationIgnored
    var terminalGroupControllerFactory:
        (
            @MainActor (Int, TerminalGroupControllerInstantiation) throws ->
                WorkspaceTerminalController
        )?
    @ObservationIgnored
    private var parkCounter = 0

    /// Names this manager's owning window for `MemoryTimeline` rows. A
    /// closure rather than a stored string because the workspace (and so
    /// the display name) can change under a live window; wired lazily in
    /// `WorkspaceSession.installTerminalHandlersIfNeeded()` alongside the
    /// other callbacks, and harmlessly empty until then.
    @ObservationIgnored
    var memoryTimelineSource: (@MainActor () -> String)?

    /// Invoked whenever any session's shell exits naturally (never on an
    /// explicit `close`/`shutdown`). `WorkspaceSession` wires this lazily —
    /// see `installTerminalHandlersIfNeeded()`.
    @ObservationIgnored
    var sessionDidExit: (@MainActor (UUID, Int32?) -> Void)?

    /// Invoked whenever any session receives BEL (terminal-manager.md T-E).
    /// `WorkspaceSession.terminalSessionDidBell(_:)` decides whether that
    /// actually raises attention (the session's tab may already be
    /// focused) — wired lazily alongside `sessionDidExit`, see
    /// `installTerminalHandlersIfNeeded()`.
    @ObservationIgnored
    var sessionDidBell: (@MainActor (UUID) -> Void)?

    /// Invoked whenever a session's `.bell` CLEARS (terminal-notch-hud.md)
    /// — the counterpart to `sessionDidBell`, wired alongside it so the
    /// notch HUD dismisses the moment attention clears for any reason.
    @ObservationIgnored
    var sessionDidClearAttention: (@MainActor (UUID) -> Void)?

    /// Invoked when a session's agent starts or ends, from the strong
    /// signals only (`WorkspaceTerminalController.noticeAgentProvider`).
    /// `WorkspaceSession` wires it to the agent connect notice.
    @ObservationIgnored
    var sessionAgentDidChange: (@MainActor (WorkspaceTerminalController, ConductorCLIID?) -> Void)?

    var selected: WorkspaceTerminalController? {
        sessions.first { $0.id == selectedID } ?? sessions.first
    }

    var hasSessions: Bool { !sessions.isEmpty }

    /// Immutable group projections. Reading these values never mounts a
    /// SwiftTerm view or starts a child process.
    var terminalGroups: [TerminalGroupSnapshot] {
        _ = terminalGroupRevision
        return groupRuntime.snapshots
    }

    var parkedTerminalGroupIDs: [TerminalGroupID] {
        _ = terminalGroupRevision
        return groupRuntime.parkedGroupIDs
    }

    var retainedTerminalPaneCount: Int {
        _ = terminalGroupRevision
        return groupRuntime.retainedPaneCount
    }

    func terminalGroup(_ id: TerminalGroupID) -> TerminalGroupSnapshot? {
        _ = terminalGroupRevision
        return groupRuntime.snapshot(groupID: id)
    }

    func terminalGroup(containing paneID: TerminalPaneID) -> TerminalGroupID? {
        _ = terminalGroupRevision
        return groupRuntime.groupID(containing: paneID)
    }

    func directionalPaneTarget(
        in groupID: TerminalGroupID, direction: TerminalPaneFocusDirection
    ) -> TerminalPaneID? {
        groupRuntime.directionalPaneTarget(in: groupID, direction: direction)
    }

    func terminalGroupAndPane(containing sessionID: UUID) -> (TerminalGroupID, TerminalPaneID)? {
        _ = terminalGroupRevision
        return groupRuntime.groupAndPane(containing: sessionID)
    }

    func terminalController(for paneID: TerminalPaneID) -> WorkspaceTerminalController? {
        guard let groupID = groupRuntime.groupID(containing: paneID),
            let sessionID = groupRuntime.snapshot(groupID: groupID)?.panes.first(where: {
                $0.id == paneID
            })?.sessionID
        else { return nil }
        return sessions.first { $0.id == sessionID }
    }

    func terminalController(sessionID: UUID) -> WorkspaceTerminalController? {
        sessions.first { $0.id == sessionID }
    }

    /// The sole public group-mutation entry point. The runtime is value-only:
    /// it cannot create a controller or start a process as a side effect.
    @discardableResult
    func perform(_ command: TerminalGroupCommand) throws -> TerminalGroupEffect {
        if case .prepareClose = command {
            return .requestCloseConfirmation(try freshCloseToken(for: command))
        }
        if case .finalizeClose(let token) = command {
            // Validate and reduce a copy before a shutdown can happen. A
            // stale token therefore has zero controller or membership effect.
            let freshToken = try freshCloseToken(for: .prepareClose(token.target))
            guard freshToken == token else {
                throw TerminalGroupValidationError.staleCloseToken
            }
            var finalizedRuntime = groupRuntime
            let effect = try finalizedRuntime.perform(.finalizeClose(freshToken))
            closeGroupedControllers(sessionIDs: freshToken.affectedSessionIDs)
            groupRuntime = finalizedRuntime
            noteTerminalGroupMutation()
            return effect
        }
        switch command {
        case .startPane, .restartExitedShellPane, .startAllRestartablePanes:
            // These commands require a controller-binding transaction. Do
            // not perform a capacity check here and then ask the pure reducer
            // to reject after observable work has happened.
            throw TerminalGroupValidationError.unsupportedPaneStart
        default:
            break
        }
        let effect = try groupRuntime.perform(command)
        switch command {
        case .setPaneName(let paneID, let name):
            terminalController(for: paneID)?.userName = name?.rawValue
        case .setPaneThemeColor(let paneID, let color):
            terminalController(for: paneID)?.sessionColor = color.map {
                switch $0 {
                case .accent: .accent
                case .info: .info
                case .success: .success
                case .warning: .warning
                case .error: .error
                case .muted: .muted
                }
            }
        default:
            break
        }
        noteTerminalGroupMutation()
        return effect
    }

    /// Opens an inert saved-layout instance. It remaps every saved pane and
    /// split identity and creates no controller, view, process, reservation,
    /// or Process Resources entry.
    @discardableResult
    func insertStoppedSavedGroup(_ record: SavedTerminalGroupRecord, ensemble: Bool = false) throws
        -> TerminalGroupSnapshot
    {
        let groupID = try groupRuntime.insertStoppedSavedGroup(record, ensemble: ensemble)
        noteTerminalGroupMutation()
        guard let group = groupRuntime.snapshot(groupID: groupID) else {
            throw TerminalGroupValidationError.groupNotFound(groupID)
        }
        return group
    }

    /// TG-22 supplies an already-validated decoded instance. Preserve its
    /// runtime identities and unavailable-start state without re-keying or
    /// constructing a controller.
    @discardableResult
    func insertInertSnapshot(_ snapshot: TerminalGroupSnapshot, ensemble: Bool = false) throws
        -> TerminalGroupSnapshot
    {
        let inserted = try groupRuntime.insertInertSnapshot(snapshot, ensemble: ensemble)
        noteTerminalGroupMutation()
        return inserted
    }

    /// True for a group that belongs to an Ensemble card. Such a group is
    /// exempt from the window's group, retained-pane and live-session bounds.
    func isEnsembleTerminalGroup(_ groupID: TerminalGroupID) -> Bool {
        _ = terminalGroupRevision
        return groupRuntime.isEnsembleGroup(groupID)
    }

    /// Marks an existing group as an Ensemble terminal (a tab moved onto an
    /// Ensemble).
    func markEnsembleTerminalGroup(_ groupID: TerminalGroupID) {
        groupRuntime.markEnsembleGroup(groupID)
        noteTerminalGroupMutation()
    }

    /// Wraps one existing legacy controller in a one-pane Terminal Group.
    /// This transaction changes only immutable group membership. It neither
    /// constructs nor starts a controller, and it preserves its UUID, status,
    /// callbacks, selected identity, lazy view, and process registration.
    @discardableResult
    func adoptUngroupedSession(_ sessionID: UUID) throws -> TerminalGroupSnapshot {
        guard let controller = sessions.first(where: { $0.id == sessionID }),
            groupRuntime.groupAndPane(containing: sessionID) == nil
        else { throw TerminalGroupValidationError.unsupportedPaneStart }

        // Adoption reclassifies one already-owned session. It must never turn
        // a legacy capacity overflow into a grouped live-session overflow.
        let committedLive = ungroupedLiveSessionCount + groupRuntime.liveSessionCount
        let accountedLive = committedLive + reservedLiveSessionCount
        guard accountedLive <= TerminalGroupLimits.maximumLiveSessionsPerWindow else {
            throw TerminalGroupCapacityError.liveSessionLimitExceeded(
                current: accountedLive, requested: 0)
        }

        let pane = try adoptedPane(for: controller)
        var proposedRuntime = groupRuntime
        let groupID = try proposedRuntime.adoptUngroupedSession(
            sessionID: sessionID, pane: pane)
        guard let group = proposedRuntime.snapshot(groupID: groupID) else {
            throw TerminalGroupValidationError.groupNotFound(groupID)
        }
        groupRuntime = proposedRuntime
        noteTerminalGroupMutation()
        return group
    }

    /// Applies UI rename rules before the frozen command form is available:
    /// whitespace is trimmed and an empty entry restores a bounded default.
    func renameTerminalGroup(_ groupID: TerminalGroupID, rawName: String) throws {
        try groupRuntime.renameGroup(groupID, rawName: rawName)
        noteTerminalGroupMutation()
    }

    /// Creates a one-pane live group as one all-or-nothing transaction. The
    /// controller is lazy: no SwiftTerm view or child process is created here.
    @discardableResult
    func createLiveGroup(
        name: TerminalGroupName? = nil,
        instantiation: TerminalGroupControllerInstantiation,
        reservation: TerminalGroupCapacityReservation? = nil
    ) throws -> TerminalGroupSnapshot {
        var createdCandidates: [WorkspaceTerminalController] = []
        do {
            try validatePreflight(requested: 1, consuming: reservation)
            try validate(
                instantiation: instantiation, forStoppedPane: nil, reservation: reservation)
            let created = try makeControllerCandidate(instantiation, index: sessionCounter + 1)
            try requireCandidateControllerID(created.id)
            createdCandidates.append(created)
            let pane = try livePane(for: instantiation, sessionID: created.id)
            var proposedRuntime = groupRuntime
            let groupID = try proposedRuntime.createLiveGroup(
                name: name, sessionID: created.id, pane: pane)
            guard let group = proposedRuntime.snapshot(groupID: groupID) else {
                throw TerminalGroupValidationError.groupNotFound(groupID)
            }

            // No fallible work follows this point. The reservation is already
            // validated, so consuming it is a dictionary removal only.
            acceptControllerCandidate(created, index: sessionCounter + 1)
            groupRuntime = proposedRuntime
            sessions.append(created)
            consumeReservationAfterCommit(reservation)
            selectedID = created.id
            noteTerminalOpened(created)
            noteTerminalGroupMutation()
            return group
        } catch {
            shutdownCandidatesAfterFailure(createdCandidates)
            cancelReservationAfterFailure(reservation)
            throw error
        }
    }

    /// Starts one existing ordinary-shell pane and atomically binds the lazy
    /// controller to it. A classified reservation can be consumed only here,
    /// after the pane/session membership has committed.
    @discardableResult
    func startPane(
        _ paneID: TerminalPaneID,
        instantiation: TerminalGroupControllerInstantiation,
        reservation: TerminalGroupCapacityReservation? = nil
    ) throws -> WorkspaceTerminalController {
        var createdCandidates: [WorkspaceTerminalController] = []
        do {
            try validatePreflight(
                requested: 1, consuming: reservation, exempt: isEnsemblePane(paneID))
            try validate(
                instantiation: instantiation, forStoppedPane: paneID, reservation: reservation)
            let created = try makeControllerCandidate(instantiation, index: sessionCounter + 1)
            try requireCandidateControllerID(created.id)
            createdCandidates.append(created)
            var proposedRuntime = groupRuntime
            try proposedRuntime.bindLazyController(sessionID: created.id, to: paneID)

            acceptControllerCandidate(created, index: sessionCounter + 1)
            groupRuntime = proposedRuntime
            sessions.append(created)
            consumeReservationAfterCommit(reservation)
            selectedID = created.id
            noteTerminalOpened(created)
            noteTerminalGroupMutation()
            return created
        } catch {
            shutdownCandidatesAfterFailure(createdCandidates)
            cancelReservationAfterFailure(reservation)
            throw error
        }
    }

    /// Splits a focused pane and binds its new lazy controller in one
    /// transaction. A profile or construction failure restores the exact
    /// prior tree, membership, session counter, and reservation state.
    @discardableResult
    func splitFocusedPane(
        in groupID: TerminalGroupID,
        placement: TerminalGroupSplitPlacement,
        instantiation: TerminalGroupControllerInstantiation,
        reservation: TerminalGroupCapacityReservation? = nil
    ) throws -> WorkspaceTerminalController {
        var createdCandidates: [WorkspaceTerminalController] = []
        do {
            try validatePreflight(requested: 1, consuming: reservation)
            var proposedRuntime = groupRuntime
            _ = try proposedRuntime.perform(
                .splitFocusedPane(groupID: groupID, placement: placement))
            guard let paneID = proposedRuntime.snapshot(groupID: groupID)?.focusedPaneID else {
                throw TerminalGroupValidationError.groupNotFound(groupID)
            }
            try validate(
                instantiation: instantiation, forStoppedPane: paneID, reservation: reservation,
                runtime: proposedRuntime)
            let created = try makeControllerCandidate(instantiation, index: sessionCounter + 1)
            try requireCandidateControllerID(created.id)
            createdCandidates.append(created)
            try proposedRuntime.bindLazyController(sessionID: created.id, to: paneID)

            acceptControllerCandidate(created, index: sessionCounter + 1)
            groupRuntime = proposedRuntime
            sessions.append(created)
            consumeReservationAfterCommit(reservation)
            selectedID = created.id
            noteTerminalOpened(created)
            noteTerminalGroupMutation()
            return created
        } catch {
            shutdownCandidatesAfterFailure(createdCandidates)
            cancelReservationAfterFailure(reservation)
            throw error
        }
    }

    /// Restarts an exited ordinary-shell pane with its retained controller and
    /// session UUID. It never creates an unassigned replacement controller.
    func restartExitedPane(_ paneID: TerminalPaneID) throws {
        guard let controller = terminalController(for: paneID) else {
            throw TerminalGroupValidationError.paneNotFound(paneID)
        }
        if !isEnsemblePane(paneID) { try preflightAdditionalLiveCapacity(1) }
        var proposedRuntime = groupRuntime
        try proposedRuntime.restartBoundController(sessionID: controller.id, paneID: paneID)
        controller.restart()
        groupRuntime = proposedRuntime
        selectedID = controller.id
        noteTerminalGroupMutation()
    }

    /// Starts all explicitly requested restartable panes only after one full
    /// preflight. Callers supply instantiations for stopped panes only;
    /// exited panes retain and restart their existing controller identity.
    func startAllRestartablePanes(
        in groupID: TerminalGroupID,
        instantiations: [TerminalPaneID: TerminalGroupControllerInstantiation],
        reservation: TerminalGroupCapacityReservation? = nil
    ) throws -> [WorkspaceTerminalController] {
        var createdCandidates: [WorkspaceTerminalController] = []
        do {
            guard let group = groupRuntime.snapshot(groupID: groupID) else {
                throw TerminalGroupValidationError.groupNotFound(groupID)
            }
            let restartable = group.panes.filter {
                $0.startAvailability == .available
                    && ($0.status == .stopped || $0.status == .exited)
            }
            let stopped = restartable.filter { $0.status == .stopped }
            guard Set(instantiations.keys) == Set(stopped.map(\.id)) else {
                throw TerminalGroupValidationError.unsupportedPaneStart
            }
            try validatePreflight(
                requested: restartable.count, consuming: reservation,
                exempt: groupRuntime.isEnsembleGroup(groupID))
            for pane in stopped {
                guard let instantiation = instantiations[pane.id] else {
                    throw TerminalGroupValidationError.paneNotFound(pane.id)
                }
                try validate(
                    instantiation: instantiation, forStoppedPane: pane.id, reservation: reservation)
            }
            let sessionCounterBeforeTransaction = sessionCounter
            var proposedRuntime = groupRuntime
            var controllersInStablePaneOrder: [WorkspaceTerminalController] = []
            var candidateIDs: Set<UUID> = []
            for pane in restartable {
                switch pane.status {
                case .exited:
                    guard let controller = terminalController(for: pane.id) else {
                        throw TerminalGroupValidationError.paneNotFound(pane.id)
                    }
                    try proposedRuntime.restartBoundController(
                        sessionID: controller.id, paneID: pane.id)
                    controllersInStablePaneOrder.append(controller)
                case .stopped:
                    guard let instantiation = instantiations[pane.id] else {
                        throw TerminalGroupValidationError.paneNotFound(pane.id)
                    }
                    let controller = try makeControllerCandidate(
                        instantiation,
                        index: sessionCounterBeforeTransaction + createdCandidates.count + 1
                    )
                    try requireCandidateControllerID(controller.id)
                    guard !candidateIDs.contains(controller.id) else {
                        throw TerminalGroupValidationError.unsupportedPaneStart
                    }
                    candidateIDs.insert(controller.id)
                    createdCandidates.append(controller)
                    try proposedRuntime.bindLazyController(sessionID: controller.id, to: pane.id)
                    controllersInStablePaneOrder.append(controller)
                case .idle, .live, .unavailable:
                    throw TerminalGroupValidationError.unsupportedPaneStart
                }
            }

            // Restart is non-throwing and occurs only after all possible
            // validation, construction, and binding failures have passed.
            for (pane, controller) in zip(restartable, controllersInStablePaneOrder)
            where pane.status == .exited {
                controller.restart()
            }
            for (offset, controller) in createdCandidates.enumerated() {
                acceptControllerCandidate(
                    controller, index: sessionCounterBeforeTransaction + offset + 1)
            }
            groupRuntime = proposedRuntime
            sessions.append(contentsOf: createdCandidates)
            consumeReservationAfterCommit(reservation)
            if let focusedPaneID = proposedRuntime.snapshot(groupID: groupID)?.focusedPaneID,
                let focusedController = terminalController(for: focusedPaneID)
            {
                selectedID = focusedController.id
            }
            for controller in createdCandidates { noteTerminalOpened(controller) }
            noteTerminalGroupMutation()
            return controllersInStablePaneOrder
        } catch {
            shutdownCandidatesAfterFailure(createdCandidates)
            cancelReservationAfterFailure(reservation)
            throw error
        }
    }

    @discardableResult
    /// Compatibility adapter. TG-30 migrates ordinary shell callers to the
    /// throwing aggregate launch path; it deliberately keeps its historical,
    /// nonthrowing capacity behaviour during this isolated TG-20 lane.
    func newSession(startingDirectory: String, shell: TerminalShell) -> WorkspaceTerminalController
    {
        sessionCounter += 1
        let session = WorkspaceTerminalController(
            index: sessionCounter,
            startingDirectory: startingDirectory,
            shell: shell
        )
        installCallbacks(on: session)
        sessions.append(session)
        selectedID = session.id
        MemoryTimeline.shared.note(
            .terminalOpened, detail: session.displayName,
            source: memoryTimelineSource?() ?? "")
        return session
    }

    /// Conductor seam (ADR 0018, conductor/C0-shim.md): a session that hosts
    /// an arbitrary executable + argv + cwd + env under the PTY instead of a
    /// login shell. Deliberately a SECOND entry point rather than a
    /// parameter on `newSession(startingDirectory:shell:)` — the login-shell
    /// path's behavior must stay byte-identical, and everything downstream
    /// (exit/bell/attention wiring, `ProcessResourceRegistry` registration)
    /// is shared unchanged. Exercised by tests only until C1.
    @discardableResult
    /// Compatibility adapter. TG-42 migrates classified Agent/Ensemble
    /// callers to the aggregate reservation and launch path.
    func newSession(spec: TerminalProcessSpec) -> WorkspaceTerminalController {
        sessionCounter += 1
        let session = WorkspaceTerminalController(index: sessionCounter, spec: spec)
        installCallbacks(on: session)
        sessions.append(session)
        selectedID = session.id
        MemoryTimeline.shared.note(
            .terminalOpened, detail: session.displayName,
            source: memoryTimelineSource?() ?? "")
        return session
    }

    /// Bumps this session to most-recently-parked, driving
    /// `WorkspaceSession.parkedTerminalSessions`'s MRU ordering. A no-op for
    /// an unknown id.
    /// Compatibility adapter. TG-30/TG-42 move park identity from a session
    /// to a Terminal Group. It remains a no-op for unknown legacy sessions.
    func notePark(_ id: UUID) {
        guard let session = sessions.first(where: { $0.id == id }) else { return }
        parkCounter += 1
        session.markParked(sequence: parkCounter)
    }

    /// Terminates one session's shell and removes it. Selection moves to the
    /// nearest remaining session.
    func close(_ id: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        let closedName = sessions[index].displayName
        sessions[index].shutdown()
        sessions.remove(at: index)
        MemoryTimeline.shared.note(
            .terminalClosed, detail: closedName,
            source: memoryTimelineSource?() ?? "")
        if selectedID == id {
            selectedID =
                sessions.indices.contains(index)
                ? sessions[index].id
                : sessions.last?.id
        }
    }

    func shutdownAll() {
        for session in sessions {
            session.shutdown()
        }
        sessions = []
        selectedID = nil
        sessionCounter = 0
        parkCounter = 0
        groupRuntime.shutdown()
        noteTerminalGroupMutation()
        capacityReservations = [:]
        capacityGeneration &+= 1
        if capacityGeneration == 0 { capacityGeneration = 1 }
    }

    /// Keeps all session construction paths on the same callback contract.
    /// The closures are installed once, before a controller becomes visible
    /// to manager queries or can mount its lazy SwiftTerm view.
    private func installCallbacks(on session: WorkspaceTerminalController) {
        session.onExit = { [weak self] id, exitCode in
            if self?.groupRuntime.markSessionExited(id) == true {
                self?.noteTerminalGroupMutation()
            }
            self?.sessionDidExit?(id, exitCode)
        }
        session.onBell = { [weak self] id in
            self?.sessionDidBell?(id)
        }
        session.onAttentionCleared = { [weak self] id in
            self?.sessionDidClearAttention?(id)
        }
        session.onAgentChange = { [weak self] controller, cli in
            self?.sessionAgentDidChange?(controller, cli)
        }
        // Antigravity answers from Up next react to each status report.
        // The message nudge goes first: it closes its Up next notice before
        // a permission question can need the row.
        session.onAntigravityStatus = { id in
            AntigravityMessageNudge.shared.statusChanged(id)
            AgentActivityStore.shared.noteAntigravityStatus(controllerID: id)
        }
    }

    private func noteTerminalGroupMutation() {
        terminalGroupRevision &+= 1
        if terminalGroupRevision == 0 { terminalGroupRevision = 1 }
    }

    private func noteTerminalOpened(_ controller: WorkspaceTerminalController) {
        MemoryTimeline.shared.note(
            .terminalOpened, detail: controller.displayName,
            source: memoryTimelineSource?() ?? "")
    }

    private func freshCloseToken(for command: TerminalGroupCommand) throws
        -> TerminalGroupCloseToken
    {
        let effect = try groupRuntime.perform(command)
        guard case .requestCloseConfirmation(let runtimeToken) = effect else {
            throw TerminalGroupValidationError.staleCloseToken
        }
        let actualLiveProcesses = runtimeToken.affectedSessionIDs.reduce(into: 0) { count, id in
            if terminalController(sessionID: id)?.hasLiveProcess == true { count += 1 }
        }
        guard
            let token = TerminalGroupCloseToken(
                target: runtimeToken.target,
                affectedSessionIDs: runtimeToken.affectedSessionIDs,
                liveProcessCount: actualLiveProcesses, generation: runtimeToken.generation)
        else { throw TerminalGroupValidationError.staleCloseToken }
        return token
    }

    private func requireCandidateControllerID(
        _ sessionID: UUID
    ) throws {
        guard !sessions.contains(where: { $0.id == sessionID }) else {
            throw TerminalGroupValidationError.unsupportedPaneStart
        }
    }

    /// Candidates become manager-owned for rollback only after they pass the
    /// existing-session identity check. A set protects an injected duplicate
    /// from repeated shutdown while preserving an existing legacy controller.
    private func shutdownCandidatesAfterFailure(_ candidates: [WorkspaceTerminalController]) {
        var closedIDs: Set<UUID> = []
        for candidate in candidates where closedIDs.insert(candidate.id).inserted {
            candidate.shutdown()
        }
    }

    /// Final close owns controller shutdown after the caller has completed
    /// its role/coordinator cleanup and the fresh token has passed reducer
    /// validation. The IDs arrive in stable pane-tree order.
    private func closeGroupedControllers(sessionIDs: [UUID]) {
        let groupedControllers = sessionIDs.compactMap { sessionID in
            sessions.first { $0.id == sessionID }
        }
        // The runtime has only been validated on a private copy. Keep its
        // membership visible while every controller receives shutdown, then
        // remove both memberships as one synchronous commit.
        for controller in groupedControllers {
            controller.shutdown()
        }
        for controller in groupedControllers {
            guard let index = sessions.firstIndex(where: { $0.id == controller.id }) else {
                continue
            }
            sessions.remove(at: index)
            MemoryTimeline.shared.note(
                .terminalClosed, detail: controller.displayName,
                source: memoryTimelineSource?() ?? "")
        }
        if let selectedID, !sessions.contains(where: { $0.id == selectedID }) {
            self.selectedID = sessions.last?.id
        }
    }

    private func makeControllerCandidate(
        _ instantiation: TerminalGroupControllerInstantiation,
        index: Int
    ) throws -> WorkspaceTerminalController {
        let controller: WorkspaceTerminalController
        if let terminalGroupControllerFactory {
            controller = try terminalGroupControllerFactory(index, instantiation)
        } else {
            switch instantiation {
            case .ordinaryShell(let startingDirectory, let shell, _):
                controller = WorkspaceTerminalController(
                    index: index, startingDirectory: startingDirectory, shell: shell)
            case .process(let spec, _):
                controller = WorkspaceTerminalController(index: index, spec: spec)
            }
        }
        return controller
    }

    /// Candidate construction is side-effect-free for manager state. Only an
    /// accepted unique candidate advances numbering or gains manager hooks.
    private func acceptControllerCandidate(_ controller: WorkspaceTerminalController, index: Int) {
        precondition(sessionCounter + 1 == index)
        precondition(!sessions.contains(where: { $0.id == controller.id }))
        sessionCounter = index
        installCallbacks(on: controller)
    }

    private func livePane(
        for instantiation: TerminalGroupControllerInstantiation,
        sessionID: UUID
    ) throws -> TerminalPaneSnapshot {
        switch instantiation {
        case .ordinaryShell(_, _, let profile):
            return try TerminalPaneSnapshot(
                id: TerminalPaneID(), sessionID: sessionID, explicitUserName: nil,
                reportedTitle: nil, runtimeKind: .ordinaryShell, themeColor: nil,
                status: .live, launchProfile: profile, startAvailability: .available)
        case .process(_, let kind):
            return try TerminalPaneSnapshot(
                id: TerminalPaneID(), sessionID: sessionID, explicitUserName: nil,
                reportedTitle: nil, runtimeKind: kind, themeColor: nil,
                status: .live, launchProfile: nil, startAvailability: .notRestartable)
        }
    }

    /// Produces the only group-safe projection of a legacy controller. The
    /// manager keeps classification metadata private and never returns launch
    /// argv, environment, output, credentials, or process payload to a
    /// workspace caller. Ordinary legacy shells stay nonrestartable because
    /// this aggregate has no workspace-root authority to convert an absolute
    /// starting directory into a safe relative launch profile.
    private func adoptedPane(for controller: WorkspaceTerminalController) throws
        -> TerminalPaneSnapshot
    {
        let runtimeKind: TerminalPaneRuntimeKind
        if let provider = controller.agentProvider {
            runtimeKind = .directAgentTerminal(provider: provider)
        } else if controller.isOrdinaryShellTerminal {
            runtimeKind = .ordinaryShell
        } else {
            throw TerminalGroupValidationError.unsupportedPaneStart
        }

        let explicitUserName: TerminalPaneName?
        if let userName = controller.userName {
            guard let parsed = TerminalPaneName(userName) else {
                throw TerminalGroupValidationError.unsupportedPaneStart
            }
            explicitUserName = parsed
        } else {
            explicitUserName = nil
        }
        let reportedTitle: TerminalReportedTitle?
        if let title = controller.reportedTitle {
            guard let parsed = TerminalReportedTitle(title) else {
                throw TerminalGroupValidationError.unsupportedPaneStart
            }
            reportedTitle = parsed
        } else {
            reportedTitle = nil
        }

        return try TerminalPaneSnapshot(
            id: TerminalPaneID(), sessionID: controller.id,
            explicitUserName: explicitUserName, reportedTitle: reportedTitle,
            runtimeKind: runtimeKind, themeColor: controller.terminalPaneThemeColor,
            status: controller.terminalPaneStatus, launchProfile: nil,
            startAvailability: .notRestartable)
    }

    private func isEnsemblePane(_ paneID: TerminalPaneID) -> Bool {
        groupRuntime.groupID(containing: paneID).map { groupRuntime.isEnsembleGroup($0) } ?? false
    }

    /// `exempt` is true for a pane of an Ensemble terminal group: the
    /// reservation is still validated, but the live-session bound does not apply.
    private func validatePreflight(
        requested: Int,
        consuming reservation: TerminalGroupCapacityReservation?,
        exempt: Bool = false
    ) throws {
        guard requested >= 0 else {
            throw TerminalGroupCapacityError.invalidReservationCount(requested)
        }
        let reservedToConsume: Int
        if let reservation {
            guard reservation.generation == capacityGeneration,
                capacityReservations[reservation.id] == .reserved(reservation),
                reservation.reservedLiveSessionCount == requested
            else { throw TerminalGroupCapacityError.staleReservation(reservation.id) }
            reservedToConsume = reservation.reservedLiveSessionCount
        } else {
            reservedToConsume = 0
        }
        let legacyLive = ungroupedLiveSessionCount
        let allReserved = reservedLiveSessionCount
        let current = legacyLive + groupRuntime.liveSessionCount + allReserved - reservedToConsume
        guard exempt || current + requested <= TerminalGroupLimits.maximumLiveSessionsPerWindow
        else {
            throw TerminalGroupCapacityError.liveSessionLimitExceeded(
                current: current, requested: requested)
        }
    }

    private func consumeReservationAfterCommit(_ reservation: TerminalGroupCapacityReservation?) {
        guard let reservation else { return }
        // `validatePreflight` has proved ownership, generation, and count
        // before any state changed. This must not throw after a controller is
        // visible, or it would create a partial insertion transaction.
        precondition(reservation.generation == capacityGeneration)
        precondition(capacityReservations[reservation.id] == .reserved(reservation))
        capacityReservations[reservation.id] = .committed(reservation)
    }

    private func cancelReservationAfterFailure(_ reservation: TerminalGroupCapacityReservation?) {
        guard let reservation, reservation.generation == capacityGeneration,
            capacityReservations[reservation.id] == .reserved(reservation)
        else { return }
        capacityReservations[reservation.id] = nil
    }

    private var ungroupedLiveSessionCount: Int {
        sessions.filter { session in
            guard groupRuntime.groupAndPane(containing: session.id) == nil else { return false }
            return switch session.status {
            case .idle, .running, .bell: true
            case .exited: false
            }
        }.count
    }

    private func validate(
        instantiation: TerminalGroupControllerInstantiation,
        forStoppedPane paneID: TerminalPaneID?,
        reservation: TerminalGroupCapacityReservation?,
        runtime: TerminalGroupRuntime? = nil
    ) throws {
        switch instantiation {
        case .ordinaryShell(_, _, let profile):
            guard reservation == nil else {
                throw TerminalGroupValidationError.unsupportedPaneStart
            }
            guard let paneID else { return }
            let inspectedRuntime = runtime ?? groupRuntime
            guard let groupID = inspectedRuntime.groupID(containing: paneID),
                let pane = inspectedRuntime.snapshot(groupID: groupID)?.panes.first(where: {
                    $0.id == paneID
                }),
                pane.runtimeKind == .ordinaryShell,
                pane.launchProfile == profile,
                pane.status == .stopped || pane.status == .exited
            else { throw TerminalGroupValidationError.unsupportedPaneStart }
        case .process(_, let kind):
            guard reservation != nil else {
                throw TerminalGroupValidationError.unsupportedPaneStart
            }
            switch kind {
            case .directAgentTerminal:
                break
            case .ordinaryShell, .unavailableAgentTerminal, .unavailableEnsemble:
                throw TerminalGroupValidationError.unsupportedPaneStart
            }
            guard paneID == nil else { throw TerminalGroupValidationError.unsupportedPaneStart }
        }
    }
}

extension WorkspaceTerminalManager: TerminalGroupCapacityReserving {
    func reserveLiveSessionCapacity(
        _ requestedLiveSessionCount: Int
    ) throws -> TerminalGroupCapacityReservation {
        guard requestedLiveSessionCount > 0 else {
            throw TerminalGroupCapacityError.invalidReservationCount(requestedLiveSessionCount)
        }
        let committed = ungroupedLiveSessionCount + groupRuntime.liveSessionCount
        let reserved = reservedLiveSessionCount
        guard
            committed + reserved + requestedLiveSessionCount
                <= TerminalGroupLimits.maximumLiveSessionsPerWindow
        else {
            throw TerminalGroupCapacityError.liveSessionLimitExceeded(
                current: committed + reserved, requested: requestedLiveSessionCount)
        }
        guard
            let reservation = TerminalGroupCapacityReservation(
                generation: capacityGeneration, reservedLiveSessionCount: requestedLiveSessionCount)
        else { throw TerminalGroupCapacityError.invalidReservationCount(requestedLiveSessionCount) }
        capacityReservations[reservation.id] = .reserved(reservation)
        return reservation
    }

    func consumeLiveSessionCapacity(_ reservation: TerminalGroupCapacityReservation) throws {
        // A standalone consume cannot release a reserved slot. Aggregate
        // insertion first marks it committed after controller/pane membership
        // exists. This acknowledgement then succeeds exactly once without
        // changing the already committed live-slot count.
        guard reservation.generation == capacityGeneration,
            capacityReservations[reservation.id] == .committed(reservation)
        else { throw TerminalGroupCapacityError.staleReservation(reservation.id) }
        capacityReservations[reservation.id] = nil
    }

    func cancelLiveSessionCapacity(_ reservation: TerminalGroupCapacityReservation) throws {
        try removeReservation(reservation)
    }

    private func removeReservation(_ reservation: TerminalGroupCapacityReservation) throws {
        guard reservation.generation == capacityGeneration,
            capacityReservations[reservation.id] == .reserved(reservation)
        else { throw TerminalGroupCapacityError.staleReservation(reservation.id) }
        capacityReservations[reservation.id] = nil
    }

    private func preflightAdditionalLiveCapacity(_ requested: Int) throws {
        guard requested >= 0 else {
            throw TerminalGroupCapacityError.invalidReservationCount(requested)
        }
        let legacyLive = ungroupedLiveSessionCount
        let reserved = reservedLiveSessionCount
        let current = legacyLive + groupRuntime.liveSessionCount + reserved
        guard current + requested <= TerminalGroupLimits.maximumLiveSessionsPerWindow else {
            throw TerminalGroupCapacityError.liveSessionLimitExceeded(
                current: current, requested: requested)
        }
    }

    private var reservedLiveSessionCount: Int {
        capacityReservations.values.reduce(into: 0) { count, state in
            if case .reserved(let reservation) = state {
                count += reservation.reservedLiveSessionCount
            }
        }
    }
}

private enum TerminalGroupCapacityReservationState: Equatable {
    case reserved(TerminalGroupCapacityReservation)
    case committed(TerminalGroupCapacityReservation)
}

/// One terminal session: a lazily spawned login shell plus its SwiftTerm
/// view. All SwiftTerm types stay behind this boundary.
@Observable
@MainActor
final class WorkspaceTerminalController: Identifiable {
    nonisolated let id = UUID()
    let index: Int
    /// Directory the shell starts in; also the tooltip fallback until the
    /// shell reports its live working directory over OSC 7.
    let startingDirectory: String
    /// The shell binary this session spawns (terminal-manager.md T-C).
    let shell: TerminalShell
    private(set) var status: TerminalSessionStatus = .idle
    /// User-set name (terminal-manager.md T-D) — always wins in
    /// `displayName`. `nil` returns display to the auto name
    /// (`reportedTitle`, then the shell/index fallback). Trimming and the
    /// empty-clears-to-auto rule live in
    /// `WorkspaceSession.renameTerminalSession(_:to:)`, the one caller.
    var userName: String?
    /// Auto title from the shell's own OSC 0/2 report (agent CLIs set this
    /// — "✳ claude", "codex", …). `nil` until the shell reports one, or
    /// after an empty/whitespace-only report clears it. Never wins over
    /// `userName`.
    private(set) var reportedTitle: String?
    /// True while output is arriving: set by the first output of a burst and
    /// cleared by the quiescence tick once the session has been quiet for
    /// `TerminalQuiescencePolicy.quietSeconds`. The notch reads it to tell an
    /// agent that is working from one that is waiting. A timing flag only;
    /// output content is never inspected. Observable, so a view that reads it
    /// updates when it flips (a few times per agent turn, not per byte).
    private(set) var isProducingOutput = false
    /// What last put this session in `.bell`: the program's own signal (BEL,
    /// OSC 9/777) or a detected finish (output burst, then silence). Lets the
    /// notch word "needs you" and "reply ready" differently.
    private(set) var lastAttentionCause: TerminalAttentionCause?
    /// The newest agent terminal status (OSC 7501) of Antigravity or Grok
    /// Build, accepted only while the program that the report names is the
    /// terminal's agent (`status.app`). `nil` before the first report, and
    /// after `state=clear`, the process end, `restart()`, or `shutdown()`. A
    /// small value:
    /// the message is at most `CanvasAgentRequest.Limits.noticeBytes` and is
    /// never logged. `AgentActivityStore.trackedSession(for:)` overlays it on
    /// the hook session.
    private(set) var antigravityStatus: AntigravityStatusSnapshot?
    /// An OSC 7501 report that came before Rafu knew `agy` or `grok` runs
    /// here. A typed `agy` (or `grok`) reports `idle` once at start, before
    /// the foreground sample names it, and then nothing until its first turn.
    /// Applied when the sample names the report's program within
    /// `pendingStatusLimit`; dropped when the shell is in front again or the
    /// process ends.
    @ObservationIgnored
    private var pendingAntigravityStatus: (status: AntigravityTerminalStatus, receivedAt: Date)?
    /// How long an early OSC 7501 report waits for the foreground sample.
    static let pendingStatusLimit: TimeInterval = 10
    /// Called with this terminal's id after each accepted OSC 7501 report.
    @ObservationIgnored
    var onAntigravityStatus: (@MainActor (UUID) -> Void)?
    /// Color TAG (terminal-manager.md T-D) — a theme palette token, never a
    /// raw color, so themes restyle it. `nil` shows no dot/stripe. Not
    /// persisted (sessions don't restore across relaunch).
    var sessionColor: TerminalSessionColor?
    /// Live working directory reported by the shell via OSC 7, when the
    /// prompt emits it (starship/powerlevel10k do; stock zsh may not).
    private(set) var currentDirectoryPath: String?
    /// MRU sequence stamped by `WorkspaceTerminalManager.notePark(_:)` when
    /// this session's tab is hidden; drives
    /// `WorkspaceSession.parkedTerminalSessions`'s ordering. `0` until
    /// parked at least once.
    private(set) var parkSequence: Int = 0
    /// The PID of the spawned shell (or directly spawned agent) while it
    /// runs; `nil` before start and after exit. Agent hook tracking
    /// (`AgentActivityStore`) matches a hook's parent PID chain to it.
    @ObservationIgnored
    private(set) var shellProcessID: Int32?

    /// The agent identity this terminal observed by itself: the foreground
    /// process and the sticky title match (`TerminalAgentIdentityState`).
    /// A small value, observable, so a tab icon updates when it changes.
    /// `resolvedAgentProvider` (`Support/AgentIdentity.swift`) combines it
    /// with the launch spec and the hook signal.
    private(set) var agentIdentity = TerminalAgentIdentityState()
    /// The Darwin calls behind foreground sampling. Tests install a fake.
    @ObservationIgnored
    var processInspector: any TerminalProcessInspecting = DarwinTerminalProcessInspector()
    @ObservationIgnored private var foregroundSampleTask: Task<Void, Never>?
    @ObservationIgnored private var foregroundSampleDeadline: ContinuousClock.Instant?
    /// The last classified foreground group, so one program is described
    /// once, not on every tick.
    @ObservationIgnored private var foregroundCache:
        (processID: Int32, state: TerminalForegroundState)?
    @ObservationIgnored private var lastOutputDate: Date?

    /// `userName`, then the shell's own OSC 0/2 title report, then a
    /// generated fallback — the single source of truth for every place
    /// this session's name is shown (panel row, tab label, `.help` text).
    ///
    /// A PATH-LIKE title is skipped: prompt themes (bobthefish, starship)
    /// set the terminal title to the abbreviated cwd, which duplicated the
    /// panel row's own directory line and made sessions read as
    /// "~/D/n/p/p/rafu". Agent CLIs set real names ("✳ claude"), which is
    /// the case auto-naming exists for.
    var displayName: String {
        if let userName { return userName }
        if let reportedTitle, !Self.isPathLikeTitle(reportedTitle) { return reportedTitle }
        return "\(shell.basename) \(index)"
    }

    /// True for titles that are just a filesystem path ("~/x/y", "/usr/…"),
    /// which carry no identity beyond the directory line already shown.
    nonisolated static func isPathLikeTitle(_ title: String) -> Bool {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("~") || trimmed.hasPrefix("/")
    }

    init(index: Int, startingDirectory: String, shell: TerminalShell) {
        self.index = index
        self.startingDirectory = startingDirectory
        self.shell = shell
    }

    /// Arbitrary-process seam (conductor/C0-shim.md, ADR 0021): spawn `spec`
    /// under the PTY instead of a login shell. `userName` is seeded from the
    /// role badge so `displayName` reads "advisor" or "Claude Code" rather
    /// than the CLI's basename, and `shell` is synthesized from the spec's
    /// executable purely so `shellDisplayName` and the name fallback stay
    /// meaningful — nothing on this path ever spawns a login shell.
    init(index: Int, spec: TerminalProcessSpec) {
        self.index = index
        startingDirectory = spec.currentDirectoryPath
        shell = TerminalShell(
            path: spec.executableURL.path, name: spec.roleBadge, isDefault: false)
        processSpec = spec
        userName = spec.roleBadge
    }

    /// Non-`nil` only for a spec-backed process (an Agent Terminal). `nil`
    /// keeps the login-shell path exactly as it was; a stored property with a
    /// `nil` default lets the original initializer above stay untouched.
    @ObservationIgnored
    private(set) var processSpec: TerminalProcessSpec?

    /// Bumped whenever a fresh terminal view must replace the old one.
    private(set) var generation = 0

    @ObservationIgnored
    private var terminalView: RafuTerminalView?
    /// Types a reply line and its Return (CR) in order (`sendReply`).
    @ObservationIgnored
    private lazy var replyWriter = TerminalReplyWriter(
        write: { [weak self] text in self?.writeToLiveProcess(text) ?? false },
        isBracketedPaste: { [weak self] in
            self?.isBracketedPasteOn ?? false
        })
    @ObservationIgnored
    private var pendingShellStartup: Task<Void, Never>?
    @ObservationIgnored
    private var delegateProxy: DelegateProxy?
    @ObservationIgnored
    private var appliedStyleSignature = ""
    /// Invoked once, on natural process exit, forwarded up to
    /// `WorkspaceTerminalManager.sessionDidExit`. Wired by the manager in
    /// `newSession`; `nil` otherwise.
    @ObservationIgnored
    var onExit: (@MainActor (UUID, Int32?) -> Void)?
    /// Invoked once per BEL, forwarded up to
    /// `WorkspaceTerminalManager.sessionDidBell`. Wired by
    /// `RafuTerminalView.onBell` in `makeOrReuseView`; `nil` before a view
    /// mounts.
    @ObservationIgnored
    var onBell: (@MainActor (UUID) -> Void)?

    /// Invoked when `.bell` actually CLEARS (terminal-notch-hud.md): the
    /// HUD dismisses the moment attention clears for any reason — it does
    /// not own that state. Wired by the manager in `newSession`, mirroring
    /// `onBell`.
    @ObservationIgnored
    var onAttentionCleared: (@MainActor (UUID) -> Void)?

    /// Invoked when `noticeAgentProvider` changes: an agent started (or
    /// another one took over), or (`nil`) it ended. Wired by the manager in
    /// `installCallbacks`, forwarded to the agent connect notice.
    @ObservationIgnored
    var onAgentChange: (@MainActor (WorkspaceTerminalController, ConductorCLIID?) -> Void)?
    /// The last value `onAgentChange` reported, so one session gives one
    /// edge.
    @ObservationIgnored private var reportedAgent: ConductorCLIID?

    var isRunning: Bool { status == .running }

    var hasLiveProcess: Bool {
        switch status {
        case .running, .bell: true
        case .idle, .exited: false
        }
    }

    var shellDisplayName: String { shell.basename }

    /// Non-`nil` only for a tokenless interactive Agent Terminal. Ordinary
    /// login shells intentionally return `nil`.
    var agentProvider: ConductorCLIID? { processSpec?.agentProvider }
    /// The agent profile of an Agent Terminal started with one; `nil` for
    /// the default account. Activity and Up next do not follow it yet.
    var agentProfileName: String? { processSpec?.agentProfileName }

    /// A nil process specification is the existing login-shell path. A spec
    /// without Agent metadata is not adopted as a group, because its
    /// classification would not be truthful.
    var isOrdinaryShellTerminal: Bool { processSpec == nil }

    var terminalPaneStatus: TerminalPaneStatus {
        switch status {
        case .idle, .running, .bell: .live
        case .exited: .exited
        }
    }

    var terminalPaneThemeColor: TerminalPaneThemeColor? {
        switch sessionColor {
        case .accent: .accent
        case .info: .info
        case .success: .success
        case .warning: .warning
        case .error: .error
        case .muted: .muted
        case .custom, .none: nil
        }
    }

    /// The terminal canvas asks this one presentation seam whether its
    /// ordinary exited-shell overlay applies.
    var showsShellExitedOverlay: Bool {
        TerminalSessionPresentation.isExited(status)
    }

    /// Whether this session's live view currently sits in the KEY window —
    /// part of the "not focused" test for bell attention (terminal-manager
    /// .md T-E): not the focused tab, OR the app inactive, OR the window
    /// not key. `false` when parked (no mounted view) or never spawned.
    func resignNativeFocus() {
        guard let terminalView, terminalView.window?.firstResponder === terminalView else { return }
        terminalView.window?.makeFirstResponder(nil)
    }

    var isHostWindowKey: Bool { terminalView?.window?.isKeyWindow ?? false }

    func markParked(sequence: Int) {
        parkSequence = sequence
    }

    /// Forces `.running` without spawning a real process. `makeOrReuseView`
    /// is the one PRODUCTION path to `.running`, and it genuinely spawns a
    /// shell inside a mounted AppKit view — something headless tests never
    /// do (ADR 0004's lazy spawn). Test-only, mirroring
    /// `processDidTerminate(exitCode:)`'s "internal so tests can drive it
    /// directly" precedent: exercises `noteBell()`/`clearAttention()` and
    /// the attention pipeline above them without a live pty.
    func markRunningForTesting() {
        status = .running
    }

    /// BEL received while the session is NOT the focused tab
    /// (terminal-manager.md T-E) — the guard also gives free coalescing: a
    /// second bell while already `.bell` is a no-op. Only a `.running`
    /// session can be asked to raise attention; the FOCUS decision itself
    /// lives one level up in `WorkspaceSession.terminalSessionDidBell(_:)`
    /// (`TerminalAttentionPolicy.shouldRaiseAttention`), which only calls
    /// this when it decided to raise.
    func noteBell() {
        guard status == .running else { return }
        status = .bell
    }

    /// Clears the attention state once the tab is focused again — both
    /// `WorkspaceSession.selectEditorTab` and `synchronizeSelectionFromLayout`
    /// call this on their `.terminal` branch, and `revealTerminalSession`
    /// calls it directly since it mutates `editorLayout`/`terminal
    /// .selectedID` without going through either. This is also every
    /// focus-funnel's one path to "the person looked at this terminal",
    /// including an Ensemble card (`CanvasTerminalCard.focus` reaches here
    /// through `session.focusTerminalPane`) — so it marks the matched
    /// session's reply read first, a cheap no-op without one, before the
    /// `.bell`-only guard below: a `doneUnread` card should clear even when
    /// the terminal's own bell never fired. A real `.bell` → `.running`
    /// transition then fires `onAttentionCleared` so the notch HUD
    /// dismisses (terminal-notch-hud.md).
    func clearAttention() {
        AgentActivityStore.shared.markReplyRead(for: self)
        guard status == .bell else { return }
        status = .running
        onAttentionCleared?(id)
    }

    /// True once the pty child process exists and has not ended. Input sent
    /// before then is lost, so a caller that types a line waits for this.
    var isProcessRunning: Bool {
        terminalView?.process.running == true
    }

    /// Types one already-sanitized, single-line `text` into this session's
    /// live pty and submits it with Return: the text now, then `"\r"` in a
    /// second write shortly after (`TerminalReplyWriter`). Return is CR, not
    /// LF, because agent TUIs in raw mode read LF as "insert a newline".
    /// Callers: notification replies, Ensemble queued lines, agent resume
    /// and hand-off lines. Returns `false` — never respawns, never queues —
    /// when there is no live view (parked with nothing mounted) or the shell
    /// has already exited; `true` once the text is written.
    @discardableResult
    func sendReply(_ text: String) -> Bool {
        guard replyWriter.send(text) else { return false }
        clearAttention()
        return true
    }

    /// One write to the live pty. SwiftTerm's `LocalProcess.send` drops data
    /// silently while no child runs (an ordinary shell starts in a task after
    /// the view exists), so a write to a process that has not started yet
    /// must report failure.
    private func writeToLiveProcess(_ text: String) -> Bool {
        guard let terminalView, terminalView.process.running else { return false }
        if case .exited = status { return false }
        terminalView.send(txt: text)
        lastProgramInputDate = Date()
        return true
    }

    /// When Rafu last wrote text to this terminal's pty (a reply line, its
    /// Return, an answer digit). The time only, never the text. `nil`
    /// before the first write.
    @ObservationIgnored private(set) var lastProgramInputDate: Date?

    /// True between a typed line's text and its delayed Return. The Ensemble
    /// drain waits for it before the next line.
    var isReturnPending: Bool { replyWriter.owesReturn }

    /// The program in the terminal asked for bracketed paste, as a line editor
    /// does at its prompt.
    var isBracketedPasteOn: Bool {
        terminalView?.getTerminal().bracketedPasteMode ?? false
    }

    /// Seconds since the terminal last printed output, or `nil` when it has
    /// printed nothing since the process started. The Ensemble line drain
    /// waits for a short quiet spell before it types.
    var secondsSinceLastOutput: TimeInterval? {
        lastOutputDate.map { Date().timeIntervalSince($0) }
    }

    /// When the person last pressed a key in this terminal (the time only,
    /// never the key). `nil` before the first key.
    @ObservationIgnored private(set) var lastUserKeyDate: Date?

    /// Records a key press of the person in this terminal. Internal for
    /// tests.
    func noteUserKey(at date: Date = Date()) {
        lastUserKeyDate = date
    }

    /// The `grok` process in this terminal's foreground, for the protocol
    /// delivery of the fixed Ensemble line (`GrokProtocolRoute`): an ordinary
    /// shell terminal whose observed agent is Grok Build, and a fresh
    /// `tcgetpgrp` group that is not the shell. `nil` otherwise. One
    /// non-blocking `ioctl` on the main actor, as in `sampleForeground`,
    /// while the view still owns the PTY descriptor. The group stays in
    /// memory only; it is never logged.
    func grokForegroundTarget() -> GrokForegroundTarget? {
        guard hasLiveProcess, isOrdinaryShellTerminal, observedAgentProvider == .grokBuild,
            let view = terminalView, let shellPID = shellProcessID
        else { return nil }
        let descriptor = view.process.childfd
        guard descriptor >= 0,
            let group = processInspector.foregroundProcessGroup(ptyDescriptor: descriptor),
            group > 1, group != shellPID
        else { return nil }
        return GrokForegroundTarget(processID: group, generation: generation)
    }

    /// Whether the process in front of this terminal is `agent` at this
    /// moment: one non-blocking `ioctl`, compared with the process that Rafu
    /// started or last described. A process that Rafu did not describe yet
    /// counts as no, and asks for a new sample, so a later look can say yes.
    func isAgentInFront(_ agent: ConductorCLIID) -> Bool {
        guard hasLiveProcess, let view = terminalView, view.process.running,
            let rootPID = shellProcessID, view.process.childfd >= 0,
            let group = processInspector.foregroundProcessGroup(
                ptyDescriptor: view.process.childfd)
        else { return false }
        let holds = Self.isAgentInFront(
            agent, group: group, rootPID: rootPID, launched: agentProvider,
            sampled: foregroundCache)
        if !holds {
            foregroundCache = nil
            scheduleForegroundSample(after: .zero)
        }
        return holds
    }

    /// The rule of `isAgentInFront(_:)`. The root process is the agent only
    /// when Rafu started the agent itself; else it is the shell.
    nonisolated static func isAgentInFront(
        _ agent: ConductorCLIID, group: Int32, rootPID: Int32, launched: ConductorCLIID?,
        sampled: (processID: Int32, state: TerminalForegroundState)?
    ) -> Bool {
        guard group > 1 else { return false }
        if group == rootPID { return launched == agent }
        guard let sampled, sampled.processID == group else { return false }
        return sampled.state == .agent(agent)
    }

    /// Types a fixed Ensemble message line (`AntigravityMessageNote
    /// .typedLine` or `GrokMessageNote.typedLine`) and Return. The only
    /// caller is `AntigravityMessageNudge`, after its checks in the same
    /// main-actor turn. Refuses when `agent` is not the terminal's agent or a
    /// typed line still owes its Return.
    @discardableResult
    func sendAgentMessageLine(_ line: String, expecting agent: ConductorCLIID) -> Bool {
        guard observedAgentProvider == agent, !replyWriter.owesReturn else {
            return false
        }
        return sendReply(line)
    }

    /// Sends one Return (`"\r"`) and nothing else to the live pty. The only
    /// caller is the channel-prompt confirmer (`CanvasChannelPromptConfirmer`),
    /// which answers Claude's development-channel dialog for Rafu's own
    /// channel. Returns `false` when no process runs.
    @discardableResult
    func sendReturn() -> Bool {
        replyWriter.flushReturn()
        return writeToLiveProcess(TerminalReplyWriter.returnKey)
    }

    /// Sends one digit key (`"1"`…`"9"`) and nothing else to the live pty,
    /// with no Return. The callers are `AntigravityRequestCoordinator` and
    /// `GrokRequestCoordinator`, which answer a dialog after they checked
    /// their signals (the status, the screen, the hook or the process in
    /// front) in the same main-actor turn. Refuses
    /// (returns `false`) when no process runs, when `agent` (`agy` or
    /// `grok`) is not the terminal's agent, or while a typed line still owes
    /// its Return (the digit would join that line).
    @discardableResult
    func sendAnswerDigit(_ digit: Int, expecting agent: ConductorCLIID = .antigravity) -> Bool {
        guard (1...9).contains(digit), observedAgentProvider == agent,
            !replyWriter.owesReturn
        else { return false }
        return writeToLiveProcess(String(digit))
    }

    /// Sends one Space (`" "`) and nothing else to the live pty, with no
    /// Return. The only caller is `AntigravityMessageNudge`, after it read
    /// Grok Build's "keyboard focus in the scrollback" screen
    /// (`GrokPromptScreen.Verdict.scrollbackFocus`) in the same main-actor
    /// turn: Space moves the focus back to the prompt. Refuses (returns
    /// `false`) when `agent` is not Grok Build or not the terminal's agent,
    /// when no process runs, or while a typed line still owes its Return
    /// (the Space would join that line).
    @discardableResult
    func sendPromptFocusSpace(expecting agent: ConductorCLIID) -> Bool {
        guard agent == .grokBuild, observedAgentProvider == agent, !replyWriter.owesReturn
        else { return false }
        return writeToLiveProcess(" ")
    }

    /// Bounded read of recent on-screen output for an attention
    /// notification's body (terminal-manager.md T-E) — `""` when there is
    /// no live view (e.g. a race where the shell exited between the bell
    /// and the notification actually posting). See
    /// `RafuTerminalView.recentOutputSnippet` for the bounds and privacy
    /// rules; never call this outside the one notification-posting path
    /// that needs it.
    func recentOutputSnippet() -> String {
        terminalView?.recentOutputSnippet() ?? ""
    }

    /// Viewport lines for Rafu Voice (`RafuTerminalView.recentOutputLines`);
    /// `nil` when no view is mounted. Called from `ensemble_describe` by
    /// voice in Allow mode with the Settings toggle on, and by the
    /// channel-prompt confirmer (`fullViewport: true`) in Allow mode.
    func recentOutputLines(maxLines: Int = 40, fullViewport: Bool = false) -> [String]? {
        terminalView?.recentOutputLines(maxLines: maxLines, fullViewport: fullViewport)
    }

    /// Returns the live terminal view, creating it and spawning the login
    /// shell on first use. `backgroundAlpha` is
    /// `WindowSurfacePreference.terminalBackgroundAlpha` (1 when opaque).
    func makeOrReuseView(
        theme: RafuTheme, backgroundAlpha: Double = 1
    ) -> LocalProcessTerminalView {
        if let terminalView {
            applyTheme(theme, backgroundAlpha: backgroundAlpha, to: terminalView)
            return terminalView
        }
        let view = RafuTerminalView(frame: .zero)
        let proxy = DelegateProxy(controller: self)
        delegateProxy = proxy
        view.processDelegate = proxy
        view.onBell = { [weak self] in
            guard let self else { return }
            self.lastAttentionCause = .signal
            self.onBell?(self.id)
        }
        // Agent CLIs signal "turn finished / input needed" with OSC 9/777
        // notifications, not BEL — Codex with `tui.notifications = true`,
        // Claude Code's iterm2 channel. Route them into the SAME attention
        // pipeline as BEL: WorkspaceSession still decides focus, and the
        // snippet/notification/HUD machinery downstream is unchanged.
        view.onNotification = { [weak self] _ in
            guard let self else { return }
            self.lastAttentionCause = .signal
            self.onBell?(self.id)
        }
        view.onAgentStatus = { [weak self] status in
            self?.acceptAntigravityStatus(status)
        }
        view.onAgentStatusClear = { [weak self] in
            self?.acceptAgentStatusClear()
        }
        view.onUserKey = { [weak self] in
            self?.noteUserKey()
        }
        view.installNotificationHandlers()
        // Zero-config completion detection: agent TUIs paint constantly
        // while working and go silent when waiting — a qualified burst
        // followed by silence fires the SAME attention pipeline as BEL
        // (the session still decides focus). Timing/byte-count only;
        // output content is never inspected here.
        view.onOutputActivity = { [weak self] bytes in
            self?.noteOutputActivity(bytes: bytes)
        }
        applyTheme(theme, backgroundAlpha: backgroundAlpha, to: view)

        terminalView = view
        status = .running

        // An Agent Terminal spawns its spec; everything else spawns the
        // login shell exactly as before. Only this call differs — status,
        // view retention, and `ProcessResourceRegistry` registration below
        // are shared by both paths.
        if let processSpec {
            let launch = processSpec.resolvedLaunch()
            view.startProcess(
                executable: launch.executable,
                args: launch.arguments,
                environment: launch.environment,
                execName: launch.execName,
                currentDirectory: launch.currentDirectory
            )
            registerProcessResources(for: view)
            // Rafu started `agy` from its own spec: the launch record for the
            // folder-trust watch. `CanvasLiveBridge.remove` ends it on exit.
            if processSpec.agentProvider == .antigravity {
                CanvasLiveBridge.shared.recordAntigravityLaunch(self)
            }
            reportAgentChangeIfNeeded()
        } else {
            let expectedGeneration = generation
            pendingShellStartup = Task { [weak self, weak view] in
                guard let self, let view else { return }
                let bridge = await CanvasLiveBridge.shared.prepare(self) { [weak self, weak view] in
                    guard let self, let view else { return false }
                    return self.generation == expectedGeneration && self.terminalView === view
                }
                guard !Task.isCancelled, self.generation == expectedGeneration,
                    self.terminalView === view
                else { return }
                self.pendingShellStartup = nil
                if let bridge {
                    view.startProcess(
                        executable: bridge.executable, args: bridge.arguments,
                        environment: bridge.environment, execName: bridge.execName,
                        currentDirectory: self.startingDirectory)
                } else {
                    view.startProcess(
                        executable: self.shell.path, args: self.shell.loginArguments,
                        environment: Self.plainShellEnvironment(),
                        execName: "-\(self.shell.basename)",
                        currentDirectory: self.startingDirectory)
                }
                self.registerProcessResources(for: view)
            }
        }
        return view
    }

    private func registerProcessResources(for view: LocalProcessTerminalView) {
        let shellPid = view.process.shellPid
        shellProcessID = shellPid != 0 ? shellPid : nil
        if shellPid != 0 {
            let controllerID = id
            // An attributed child is named by role and vendor; an Agent
            // Terminal carries its own distinct kind; a login shell keeps its
            // existing "Terminal N" naming. Registration stays PID-gated in
            // every case, so an idle Rafu registers nothing (C7 accounting).
            let attribution = processSpec?.resourceAttribution
            let registeredName = attribution ?? "Terminal \(index)"
            let registeredKind: ProcessResourceRegistry.ProcessKind =
                if processSpec?.agentProvider != nil {
                    .agentTerminal
                } else if attribution != nil {
                    .agent
                } else {
                    .terminalShell
                }
            Task {
                await ProcessResourceRegistry.shared.register(
                    id: controllerID,
                    name: registeredName,
                    kind: registeredKind,
                    pid: shellPid
                )
            }
        }

    }

    func restart() {
        shutdown()
        generation &+= 1
    }

    /// The environment of a plain login shell: exactly what SwiftTerm builds
    /// for `environment: nil` (`LocalProcess.startProcessWithForkpty` calls
    /// `Terminal.getEnvironmentVariables(termName: "xterm-256color")`), plus
    /// `AGY_CLI_OSC7501=on`, so an `agy` typed in this shell reports its
    /// state over OSC 7501.
    nonisolated static func plainShellEnvironment() -> [String] {
        SwiftTerm.Terminal.getEnvironmentVariables(termName: "xterm-256color")
            + [
                AntigravityTerminalStatus.environmentKey + "="
                    + AntigravityTerminalStatus.environmentValue
            ]
    }

    /// The agent whose OSC 7501 reports name `app`.
    nonisolated static func agent(reporting app: AntigravityTerminalStatus.App) -> ConductorCLIID {
        switch app {
        case .antigravity: .antigravity
        case .grok: .grokBuild
        }
    }

    /// Takes one OSC 7501 report. Accepted only while the program the report
    /// names (`agy` for `app=antigravity`, `grok` for `app=grok`) is this
    /// terminal's agent: any program can print the sequence. A change into a
    /// question (`blocked`, not the sign-in check) raises attention as OSC 9
    /// does; a change into `done` raises a finished turn. Internal for tests.
    func acceptAntigravityStatus(_ status: AntigravityTerminalStatus, at date: Date = Date()) {
        guard hasLiveProcess else { return }
        guard observedAgentProvider == Self.agent(reporting: status.app) else {
            // Keep the newest early report and ask for a sample now.
            pendingAntigravityStatus = (status, date)
            scheduleForegroundSample(after: .zero)
            return
        }
        pendingAntigravityStatus = nil
        let previous = antigravityStatus?.status
        let sequence = (antigravityStatus?.sequence ?? 0) &+ 1
        antigravityStatus = AntigravityStatusSnapshot(
            status: status, sequence: sequence, receivedAt: date)
        if let cause = AntigravityStatusOverlay.attentionCause(previous: previous, status: status) {
            lastAttentionCause = cause
            onBell?(id)
        }
        onAntigravityStatus?(id)
    }

    /// `state=clear` (OSC 7501): the program ended its status (Grok Build at
    /// exit). Drops the status and any early report. A clear can only take
    /// a status away, so it needs no agent check. Internal for tests.
    func acceptAgentStatusClear() {
        guard hasLiveProcess else { return }
        clearAntigravityStatus()
    }

    /// Drops the status on a process end, `restart()` or `shutdown()`, and
    /// tells the store, so an open Antigravity request closes at once.
    private func clearAntigravityStatus() {
        pendingAntigravityStatus = nil
        guard antigravityStatus != nil else { return }
        antigravityStatus = nil
        onAntigravityStatus?(id)
    }

    /// Terminates the shell and releases the emulator. Safe to call twice.
    /// Explicit close only — a shell that exits on its own goes through
    /// `processDidTerminate(exitCode:)` instead, which never calls
    /// `terminate()` since the process is already gone.
    @ObservationIgnored private var quiescenceState = TerminalQuiescencePolicy.State.idle
    @ObservationIgnored private var quiescenceTimer: Timer?
    private static let quiescencePolicy = TerminalQuiescencePolicy()

    private func noteOutputActivity(bytes: Int) {
        // An output burst may mean a new program owns the terminal. The
        // request coalesces, so one burst costs one sample.
        lastOutputDate = Date()
        scheduleForegroundSample(after: TerminalForegroundSampling.debounce)
        // Only while genuinely running: tracking during `.bell` would
        // re-fire attention (duplicate notifications) and `.exited` is dead.
        guard status == .running else { return }
        if !isProducingOutput { isProducingOutput = true }
        quiescenceState = Self.quiescencePolicy.advance(quiescenceState, bytes: bytes, at: Date())
        guard quiescenceTimer == nil else { return }
        quiescenceTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) {
            [weak self] _ in
            // Timers fire on the main run loop; same discipline as the
            // SwiftTerm delegate shims.
            MainActor.assumeIsolated { self?.quiescenceTick() }
        }
    }

    private func quiescenceTick() {
        let (fired, next) = Self.quiescencePolicy.checkQuiescence(quiescenceState, at: Date())
        quiescenceState = next
        if fired {
            lastAttentionCause = .completion
            onBell?(id)
        }
        if case .idle = next {
            if isProducingOutput { isProducingOutput = false }
            quiescenceTimer?.invalidate()
            quiescenceTimer = nil
        }
    }

    private func stopQuiescenceTracking() {
        quiescenceTimer?.invalidate()
        quiescenceTimer = nil
        quiescenceState = .idle
        if isProducingOutput { isProducingOutput = false }
    }

    func shutdown() {
        pendingShellStartup?.cancel()
        pendingShellStartup = nil
        clearAntigravityStatus()
        CanvasLiveBridge.shared.remove(self)
        stopQuiescenceTracking()
        resetForegroundIdentity()
        replyWriter.discard()
        terminalView?.terminate()
        terminalView = nil
        delegateProxy = nil
        appliedStyleSignature = ""
        status = .exited(code: nil)
        shellProcessID = nil

        let controllerID = id
        Task {
            await ProcessResourceRegistry.shared.unregister(id: controllerID)
        }
    }

    /// Pushes the theme into SwiftTerm, only when something changed.
    ///
    /// `backgroundAlpha` below 1 is the frosted deck (ADR 0038): SwiftTerm
    /// (CoreGraphics path) fills each row's default background with
    /// `nativeBackgroundColor`, so an alpha there shows the window's blur
    /// through the terminal while glyphs, selection and explicit cell colours
    /// stay opaque. SwiftTerm also sets `layer.backgroundColor` once, in
    /// `setupOptions`, from the colour it had then; that layer colour would
    /// sit opaque under the cells, so it is cleared whenever the alpha is
    /// below 1 and restored to the theme colour at 1.
    func applyTheme(
        _ theme: RafuTheme, backgroundAlpha: Double = 1, to view: LocalProcessTerminalView
    ) {
        let style = "\(theme.name)|\(theme.editor.background)|\(theme.terminalFontSize)"
        let signature = "\(style)|\(backgroundAlpha)"
        guard signature != appliedStyleSignature else { return }
        // A card with Real frost changes only the alpha when it gets or loses
        // the keyboard. The font and the palette stay: a write of the font can
        // clear the selection of the drag that gave the card the keyboard, and
        // a write of the palette drops the colours that a program set. Its
        // background colour stays too.
        let changesOnlyAlpha = appliedStyleSignature.hasPrefix(style + "|")
        appliedStyleSignature = signature
        let background =
            changesOnlyAlpha
            ? view.nativeBackgroundColor.withAlphaComponent(1)
            : NSColor(rafuHex: theme.editor.background)
        let nativeBackground = Self.terminalBackground(background, alpha: backgroundAlpha)
        view.nativeBackgroundColor = nativeBackground
        if !changesOnlyAlpha {
            view.nativeForegroundColor = NSColor(rafuHex: theme.editor.foreground)
            view.caretColor = NSColor(rafuHex: theme.editor.cursor)
            let font = Self.terminalFont(for: theme)
            if let view = view as? RafuTerminalView {
                view.changeFont(to: font)
            } else if view.font != font {
                view.font = font
            }
            view.installColors(Self.ansiPalette(for: theme))
        }
        // SwiftTerm paints the strip below the last row itself. A second paint
        // there makes a darker band (`CanvasCardBoardTests.frostPaint`).
        if backgroundAlpha < 1 {
            view.layer?.backgroundColor = NSColor.clear.cgColor
        } else if let layer = view.layer, layer.backgroundColor?.alpha == 0 {
            // Back from frosted: an opaque layer colour again (the theme's,
            // not the system colour SwiftTerm first set).
            layer.backgroundColor = background.cgColor
        }
        view.needsDisplay = true
    }

    /// The theme's terminal background at `alpha`, clamped to 0...1. The
    /// RGB never changes, so dim text (SGR 2) still mixes toward it.
    static func terminalBackground(_ color: NSColor, alpha: Double) -> NSColor {
        let clamped = min(1, max(0, alpha))
        return clamped >= 1 ? color : color.withAlphaComponent(CGFloat(clamped))
    }

    /// Shell prompts (powerlevel10k, starship) rely on Nerd Font glyphs the
    /// system mono font lacks. When the theme does not name an explicit
    /// editor family, prefer an installed patched font before falling back.
    static func terminalFont(for theme: RafuTheme) -> NSFont {
        let size = theme.terminalFontSize
        if let family = theme.fonts?.editor?.family,
            !["system", "SF Mono", ""].contains(family),
            let themed = NSFont(name: family, size: size)
        {
            return themed
        }
        let patchedCandidates = [
            "MesloLGS NF",
            "MesloLGS Nerd Font",
            "JetBrainsMono Nerd Font Mono",
            "Hack Nerd Font Mono",
            "FiraCode Nerd Font Mono",
        ]
        for name in patchedCandidates {
            if let font = NSFont(name: name, size: size) {
                return font
            }
        }
        return .rafuMonospaced(ofSize: size, weight: .regular)
    }

    /// Natural process exit (SwiftTerm's delegate callback, not an explicit
    /// `close`/`shutdown`). Per the terminal-manager T-A coordinator
    /// decision, the session lingers as `.exited(code:)` — its tab (or
    /// parked row) stays so the exit code and Restart Shell affordance
    /// remain visible/usable; nothing here removes it from
    /// `WorkspaceTerminalManager.sessions` or any tab. The emulator view is
    /// released since it is unusable once the process is gone. Internal
    /// (not `fileprivate`) so tests can drive it directly.
    func processDidTerminate(exitCode: Int32?) {
        pendingShellStartup?.cancel()
        pendingShellStartup = nil
        clearAntigravityStatus()
        CanvasLiveBridge.shared.remove(self)
        stopQuiescenceTracking()
        resetForegroundIdentity()
        replyWriter.discard()
        status = .exited(code: exitCode)
        shellProcessID = nil
        terminalView = nil
        delegateProxy = nil
        appliedStyleSignature = ""

        let controllerID = id
        Task {
            await ProcessResourceRegistry.shared.unregister(id: controllerID)
        }
        onExit?(id, exitCode)
    }

    /// OSC 0/2 title report from the shell (terminal-manager.md T-D — agent
    /// CLIs set this, e.g. "✳ claude"). An empty/whitespace-only report
    /// clears the auto title back to the shell/index fallback rather than
    /// storing blank text; `userName`, when set, always wins regardless
    /// (`displayName`). Internal (not `fileprivate`, mirroring
    /// `processDidTerminate(exitCode:)`) so tests can drive it directly
    /// without a live SwiftTerm delegate callback.
    func updateTitle(_ newTitle: String) {
        let trimmed = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        reportedTitle = trimmed.isEmpty ? nil : trimmed
        // A title that names an agent is remembered; any other title keeps
        // the memory (the agent may have replaced its own title). The
        // foreground sample below decides when the agent is gone.
        var identity = agentIdentity
        identity.noteTitle(reportedTitle)
        if identity != agentIdentity { agentIdentity = identity }
        scheduleForegroundSample(after: TerminalForegroundSampling.debounce)
    }

    /// Records one foreground sample. Internal so tests can drive the
    /// identity rules without a PTY.
    func noteForeground(_ state: TerminalForegroundState) {
        var identity = agentIdentity
        identity.noteForeground(state)
        if identity != agentIdentity { agentIdentity = identity }
        reportAgentChangeIfNeeded()
        applyPendingAntigravityStatus(foreground: state)
    }

    /// Applies an early OSC 7501 report once the sample names `agy`, with
    /// its own receive time (the idle wait counts from the report). The
    /// shell in front drops it: that report did not come from this `agy`.
    private func applyPendingAntigravityStatus(foreground state: TerminalForegroundState) {
        guard let pending = pendingAntigravityStatus else { return }
        if state == .shell
            || Date().timeIntervalSince(pending.receivedAt) > Self.pendingStatusLimit
        {
            pendingAntigravityStatus = nil
            return
        }
        guard observedAgentProvider == Self.agent(reporting: pending.status.app) else { return }
        acceptAntigravityStatus(pending.status, at: pending.receivedAt)
    }

    /// The agent for the connect notice: the Rafu-started provider, else
    /// the foreground process. A title alone never counts: a shell can be
    /// called "claude" for a moment, and a false notice is worse than a
    /// late one. Another program in front keeps the last agent (an agent's
    /// child can be in front for a moment); the shell in front, or the end
    /// of the process, ends it.
    var noticeAgentProvider: ConductorCLIID? {
        guard hasLiveProcess else { return nil }
        if let agentProvider { return agentProvider }
        switch agentIdentity.foreground {
        case .agent(let cli): return cli
        case .other: return reportedAgent
        case .shell, nil: return nil
        }
    }

    /// Calls `onAgentChange` on an edge of `noticeAgentProvider` only.
    /// Internal so tests can drive it.
    func reportAgentChangeIfNeeded() {
        let current = noticeAgentProvider
        guard current != reportedAgent else { return }
        reportedAgent = current
        onAgentChange?(self, current)
    }

    // MARK: - Foreground sampling

    /// Asks for one foreground sample no later than `delay` from now. A
    /// sample already due sooner absorbs the request; a later one moves up.
    /// Only an ordinary login shell samples: a spec-backed process is its
    /// own group leader, so "leader == shell" would wrongly read as a shell
    /// prompt. Does nothing without a live process.
    private func scheduleForegroundSample(after delay: Duration) {
        guard hasLiveProcess, isOrdinaryShellTerminal, terminalView != nil else { return }
        let deadline = ContinuousClock.now.advanced(by: delay)
        if foregroundSampleTask != nil, let pending = foregroundSampleDeadline,
            pending <= deadline
        {
            return
        }
        foregroundSampleTask?.cancel()
        foregroundSampleDeadline = deadline
        foregroundSampleTask = Task { [weak self] in
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled, let self else { return }
            self.foregroundSampleTask = nil
            self.foregroundSampleDeadline = nil
            await self.sampleForeground()
        }
    }

    /// One sample. `tcgetpgrp` runs here, on the main actor, while the
    /// view still owns the PTY descriptor: it is one non-blocking `ioctl`,
    /// and reading the descriptor anywhere else could race its close and
    /// reuse. Describing a new process (name, path, argv) runs off the
    /// main actor.
    private func sampleForeground() async {
        guard hasLiveProcess, let view = terminalView, let shellPID = shellProcessID else {
            return
        }
        let descriptor = view.process.childfd
        let inspector = processInspector
        guard descriptor >= 0,
            let group = inspector.foregroundProcessGroup(ptyDescriptor: descriptor)
        else { return }
        let state: TerminalForegroundState
        if group == shellPID {
            state = .shell
            foregroundCache = nil
        } else if let cached = foregroundCache, cached.processID == group {
            state = cached.state
        } else {
            let startGeneration = generation
            let classified = await TerminalForegroundProbe.classify(
                processID: group, inspector: inspector)
            // The terminal may have restarted or exited meanwhile.
            guard !Task.isCancelled, generation == startGeneration,
                shellProcessID == shellPID, hasLiveProcess
            else { return }
            foregroundCache = (group, classified)
            state = classified
        }
        noteForeground(state)
        refreshCurrentDirectoryFromProcess()
        let secondsSinceOutput = lastOutputDate.map { Date().timeIntervalSince($0) }
        if TerminalForegroundSampling.continuesPolling(
            after: state, isVisible: terminalView?.window != nil,
            secondsSinceOutput: secondsSinceOutput)
        {
            scheduleForegroundSample(after: TerminalForegroundSampling.pollInterval)
        }
    }

    /// Stops sampling and forgets the observed identity (exit, close,
    /// restart).
    private func resetForegroundIdentity() {
        foregroundSampleTask?.cancel()
        foregroundSampleTask = nil
        foregroundSampleDeadline = nil
        foregroundCache = nil
        lastOutputDate = nil
        if agentIdentity != TerminalAgentIdentityState() {
            agentIdentity = TerminalAgentIdentityState()
        }
        // The process is gone or going: the agent ended, whatever `status`
        // says at this moment.
        if reportedAgent != nil {
            reportedAgent = nil
            onAgentChange?(self, nil)
        }
    }

    /// OSC 7 delivers the shell's cwd as a `file://host/path` URI; some
    /// shells send a bare path instead. `nil` clears the report. A report
    /// that names another host (a shell inside `ssh host`) is ignored: that
    /// path is not on this Mac. Internal so tests can drive it.
    func updateCurrentDirectory(_ directory: String?) {
        guard let directory, !directory.isEmpty else {
            currentDirectoryPath = nil
            return
        }
        guard
            let path = TerminalWorkingDirectoryReport.localPath(
                directory, localHostNames: TerminalWorkingDirectoryReport.currentHostNames)
        else { return }
        if currentDirectoryPath != path { currentDirectoryPath = path }
    }

    /// Reads the login shell's current directory from the process itself
    /// (one `proc_pidinfo` call) and keeps it as `currentDirectoryPath`.
    /// Shells that send no OSC 7 (stock zsh and bash) are covered this way.
    /// A program the shell runs (an agent CLI) does not change the shell's
    /// folder, so the shell PID is the right process. Does nothing for a
    /// spec-backed process or without a live shell; the last value stays.
    func refreshCurrentDirectoryFromProcess() {
        guard hasLiveProcess, isOrdinaryShellTerminal, let shellPID = shellProcessID,
            let path = processInspector.currentDirectory(processID: shellPID)
        else { return }
        if currentDirectoryPath != path { currentDirectoryPath = path }
    }

    /// 16-entry ANSI palette derived from theme tokens. Black/white anchor on
    /// text/background tokens so both light and dark themes stay readable.
    static func ansiPalette(for theme: RafuTheme) -> [SwiftTerm.Color] {
        let ui = theme.ui
        let git = theme.git
        let dark = theme.isDark
        let black =
            dark ? (ui.terminalBlack ?? ui.borderStrong ?? ui.borderSubtle) : ui.textPrimary
        let white = dark ? ui.textPrimary : ui.appBackground
        let red = ui.error ?? "#E06C75"
        let green = ui.success ?? "#7CC08A"
        let yellow = git?.modified ?? ui.warning ?? "#D4A24E"
        let blue = ui.info ?? "#82A7F0"
        let magenta = git?.conflict ?? "#C678DD"
        let cyan = ui.remoteIndicator ?? "#74BFCB"
        let normal = [black, red, green, yellow, blue, magenta, cyan, white]
        let bright = [
            dark ? (ui.textMuted ?? ui.textSecondary) : black,
            red, green, yellow, blue, magenta, cyan,
            dark ? ui.textPrimary : white,
        ]
        return (normal + bright).map(terminalColor)
    }

    private static func terminalColor(_ hex: String) -> SwiftTerm.Color {
        let nsColor = NSColor(rafuHex: hex).usingColorSpace(.sRGB) ?? .black
        return SwiftTerm.Color(
            red: UInt16(max(0, min(1, nsColor.redComponent)) * 65535),
            green: UInt16(max(0, min(1, nsColor.greenComponent)) * 65535),
            blue: UInt16(max(0, min(1, nsColor.blueComponent)) * 65535)
        )
    }
}

/// Nonisolated shim between SwiftTerm's delegate (called on the main thread,
/// but not actor-annotated) and the MainActor controller.
private final class DelegateProxy: NSObject, LocalProcessTerminalViewDelegate {
    private weak var controller: WorkspaceTerminalController?

    init(controller: WorkspaceTerminalController) {
        self.controller = controller
    }

    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}

    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        // SwiftTerm delivers delegate callbacks on the main thread.
        MainActor.assumeIsolated {
            controller?.updateTitle(title)
        }
    }

    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {
        MainActor.assumeIsolated {
            controller?.updateCurrentDirectory(directory)
        }
    }

    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        MainActor.assumeIsolated {
            controller?.processDidTerminate(exitCode: exitCode)
        }
    }
}
