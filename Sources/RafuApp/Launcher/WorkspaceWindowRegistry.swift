import AppKit
import Observation
import RafuCore

/// One live workspace scene: its root, its session, and the ordering metadata
/// a caller needs to choose deterministically among several open windows.
/// Deliberately free of any feature's own vocabulary — consumers map it into
/// their own shape, the way `LauncherRequestRouter.Dependencies.live` does.
struct WorkspaceSessionSnapshot {
    let windowID: UUID
    let rootURL: URL
    let session: WorkspaceSession
    let isKeyWindow: Bool
    let registrationOrder: Int
}

/// MainActor registry for the live SwiftUI workspace scenes. Session/window
/// references are weak; stable IDs and registration order make pure routing
/// deterministic while `WindowAccessor` refreshes each entry as state changes.
@MainActor
@Observable
final class WorkspaceWindowRegistry {
    static let shared = WorkspaceWindowRegistry()

    struct Entry {
        let windowID: UUID
        let registrationOrder: Int
        let rootURL: () -> URL?
        let goto: (String, SourceLocation) -> Void
        weak var window: NSWindow?
        /// Weak for the same reason the closures capture weakly: the registry
        /// must never keep a closed scene alive. Callers that need the session
        /// itself go through `sessionSnapshots()`, which drops dead entries
        /// rather than surfacing them as holes.
        weak var session: WorkspaceSession?
    }

    private struct PendingGoto {
        let rootPath: String
        let relativePath: String
        let location: SourceLocation
    }

    private struct PendingNewWindowGoto {
        let minimumRegistrationOrder: Int
        let request: PendingGoto
    }

    private(set) var entries: [ObjectIdentifier: Entry] = [:]
    private var nextRegistrationOrder = 0
    private var pendingByWindowID: [UUID: PendingGoto] = [:]
    private var pendingForNewWindow: [PendingNewWindowGoto] = []
    private var openWorkspaceWindowAction: (() -> Void)?

    init() {}

    /// The `rootURL` parameter remains part of the frozen I0 call signature;
    /// the registry deliberately rebuilds it with a weak session capture so
    /// the closure cannot keep a closed scene alive.
    func register(
        session: WorkspaceSession,
        window: NSWindow,
        rootURL _: @escaping () -> URL?
    ) {
        pruneDeadEntries()
        let key = ObjectIdentifier(session)
        let identity: (UUID, Int)
        if let current = entries[key] {
            identity = (current.windowID, current.registrationOrder)
        } else {
            identity = (UUID(), nextRegistrationOrder)
            nextRegistrationOrder += 1
        }

        entries[key] = Entry(
            windowID: identity.0,
            registrationOrder: identity.1,
            rootURL: { [weak session] in session?.rootURL },
            goto: { [weak session] relativePath, location in
                session?.openFile(atRelativePath: relativePath, selecting: location)
            },
            window: window,
            session: session
        )
        applyPendingGotoIfReady(to: key)
        if let pendingNavigatorForNewWindow, identity.1 >= pendingNavigatorForNewWindow.order {
            self.pendingNavigatorForNewWindow = nil
            session.showNavigator(pendingNavigatorForNewWindow.mode)
        }
    }

    /// A Navigator pane to show in the next window that registers (Settings
    /// ▸ Agents ▸ Show Agents with no workspace window open).
    private var pendingNavigatorForNewWindow: (mode: WorkspaceNavigatorMode, order: Int)?

    /// The session of the key workspace window, else the first one, with or
    /// without a folder.
    func frontmostSession() -> WorkspaceSession? {
        orderedEntries().lazy.compactMap(\.session).first
    }

    /// Opens a new workspace window that shows `mode` once it registers.
    @discardableResult
    func openWorkspaceWindow(showing mode: WorkspaceNavigatorMode) -> Bool {
        pendingNavigatorForNewWindow = (mode, nextRegistrationOrder)
        guard openWorkspaceWindow() else {
            pendingNavigatorForNewWindow = nil
            return false
        }
        return true
    }

    func deregister(session: WorkspaceSession) {
        let key = ObjectIdentifier(session)
        if let windowID = entries[key]?.windowID {
            pendingByWindowID.removeValue(forKey: windowID)
        }
        entries.removeValue(forKey: key)
    }

    func pruneDeadEntries() {
        let deadIDs = entries.values.compactMap { entry in
            entry.window == nil ? entry.windowID : nil
        }
        guard !deadIDs.isEmpty else { return }
        entries = entries.filter { $0.value.window != nil }
        for id in deadIDs { pendingByWindowID.removeValue(forKey: id) }
    }

    /// Read-only live count. Dead weak entries are excluded without publishing
    /// a registry mutation while a SwiftUI view reads the projection.
    func liveWorkspaceWindowCount() -> Int {
        entries.values.count { $0.window != nil }
    }

    /// Closes exactly the tracked window for `session`, never
    /// `NSApp.terminate`. SwiftUI's `dismissWindow` closes every window in a
    /// `WindowGroup`, so per-window close must go through the AppKit window
    /// this registry already tracks. A no-op if the session has no live
    /// tracked window.
    func closeWindow(for session: WorkspaceSession) {
        pruneDeadEntries()
        entries[ObjectIdentifier(session)]?.window?.performClose(nil)
    }

    /// The one reuse order: key window first, then registration order. Both
    /// projections below share it so CLI routing and workspace
    /// resolution can never disagree about which window a request means.
    private func orderedEntries() -> [Entry] {
        // View bodies use these projections. Pruning here would invalidate the
        // same observation that requested the snapshot and repeat the update.
        // Registration and explicit lifecycle actions own registry cleanup.
        entries.values.filter { $0.window != nil }.sorted { lhs, rhs in
            let lhsIsKey = lhs.window?.isKeyWindow == true
            let rhsIsKey = rhs.window?.isKeyWindow == true
            if lhsIsKey != rhsIsKey { return lhsIsKey }
            return lhs.registrationOrder < rhs.registrationOrder
        }
    }

    func snapshots() -> [OpenWorkspaceRoot] {
        orderedEntries().map { entry in
            OpenWorkspaceRoot(windowID: entry.windowID, rootURL: entry.rootURL())
        }
    }

    /// What has the keyboard in the window of this session, also when another
    /// window is in front.
    func firstResponder(of session: WorkspaceSession) -> NSResponder? {
        orderedEntries().first { $0.session === session }?.window?.firstResponder
    }

    /// Live sessions in `snapshots()` order, for callers that must reach the
    /// `WorkspaceSession` itself rather than just its root — for example the
    /// live canvas bridge resolving which open workspace a request belongs to.
    ///
    /// An entry whose session or root has gone is dropped: a caller resolving
    /// a workspace wants the windows it can actually act on, and a nil hole
    /// would only be re-filtered downstream.
    func sessionSnapshots() -> [WorkspaceSessionSnapshot] {
        orderedEntries().compactMap { entry in
            guard let session = entry.session, let rootURL = entry.rootURL() else {
                return nil
            }
            return WorkspaceSessionSnapshot(
                windowID: entry.windowID,
                rootURL: rootURL,
                session: session,
                isKeyWindow: entry.window?.isKeyWindow == true,
                registrationOrder: entry.registrationOrder
            )
        }
    }

    @discardableResult
    func focus(windowID: UUID) -> Bool {
        pruneDeadEntries()
        guard let window = entries.values.first(where: { $0.windowID == windowID })?.window else {
            return false
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        return true
    }

    /// Session-keyed counterpart to `focus(windowID:)` — used by the notch
    /// HUD's reveal routes, which resolve a terminal session to its owning
    /// `WorkspaceSession` and need that workspace's window forward.
    @discardableResult
    func focus(session: WorkspaceSession) -> Bool {
        pruneDeadEntries()
        guard let window = entries[ObjectIdentifier(session)]?.window else { return false }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        return true
    }

    @discardableResult
    func goto(windowID: UUID, relativePath: String, location: SourceLocation) -> Bool {
        pruneDeadEntries()
        guard let entry = entries.values.first(where: { $0.windowID == windowID }) else {
            return false
        }
        entry.goto(relativePath, location)
        return focus(windowID: windowID)
    }

    func queueGoto(
        windowID: UUID,
        workspaceRoot: URL,
        relativePath: String,
        location: SourceLocation
    ) {
        pendingByWindowID[windowID] = PendingGoto(
            rootPath: Self.normalizedPath(workspaceRoot),
            relativePath: relativePath,
            location: location
        )
    }

    func queueGotoForNextWindow(
        workspaceRoot: URL,
        relativePath: String,
        location: SourceLocation
    ) {
        pendingForNewWindow.append(
            PendingNewWindowGoto(
                minimumRegistrationOrder: nextRegistrationOrder,
                request: PendingGoto(
                    rootPath: Self.normalizedPath(workspaceRoot),
                    relativePath: relativePath,
                    location: location
                )
            )
        )
    }

    func installOpenWorkspaceWindowAction(_ action: @escaping () -> Void) {
        openWorkspaceWindowAction = action
    }

    @discardableResult
    func openWorkspaceWindow() -> Bool {
        guard let openWorkspaceWindowAction else { return false }
        openWorkspaceWindowAction()
        return true
    }

    private func applyPendingGotoIfReady(to key: ObjectIdentifier) {
        guard let entry = entries[key], let rootURL = entry.rootURL() else { return }
        let rootPath = Self.normalizedPath(rootURL)

        if let pending = pendingByWindowID[entry.windowID], pending.rootPath == rootPath {
            pendingByWindowID.removeValue(forKey: entry.windowID)
            entry.goto(pending.relativePath, pending.location)
            return
        }

        guard
            let index = pendingForNewWindow.firstIndex(where: {
                entry.registrationOrder >= $0.minimumRegistrationOrder
                    && $0.request.rootPath == rootPath
            })
        else { return }
        let pending = pendingForNewWindow.remove(at: index).request
        entry.goto(pending.relativePath, pending.location)
    }

    private static func normalizedPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
