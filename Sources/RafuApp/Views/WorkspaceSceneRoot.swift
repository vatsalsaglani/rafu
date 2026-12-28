import SwiftUI

/// Last-workspace restoration must happen exactly once per app launch: every
/// additional "New Workspace Window" starts empty instead of re-opening the
/// same folder.
@MainActor
private enum WorkspaceRestorationGate {
    static var hasRestored = false
}

struct WorkspaceSceneRoot: View {
    @State private var session = WorkspaceSession()
    @AppStorage("themeChoice") private var themeChoice = RafuThemeChoice.system.rawValue
    @AppStorage("themeRevision") private var themeRevision = 0
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ZStack {
            WorkspaceWindowView(session: session)
            if FirstLaunchExperienceModel.shared.isPresented,
                FirstLaunchExperienceModel.shared.hosts(session)
            {
                FirstLaunchExperienceView(model: .shared, session: session)
                    .zIndex(100)
                    .transition(.opacity)
            }
        }
        .rafuTheme(theme)
        .rafuTypeScope()
        .rafuMotionScope()
        .canvasCardAppearanceScope()
        .canvasNoteOptionsScope()
        .effortControlScope()
        .preferredColorScheme(preferredColorScheme)
        .background(
            WindowAccessor { window in
                WorkspaceWindowRegistry.shared.register(
                    session: session, window: window, rootURL: { session.rootURL })
            }
        )
        .task {
            MemoryPressureMonitor.shared.register(session)
            // NOT `installTerminalHandlersIfNeeded()`'s lazy
            // `TerminalAttentionCenter.shared.register(self)` point: the
            // companion strip's left-wing count is "open editor
            // windows", not "windows that have opened a terminal", so
            // it registers here — every window's lifecycle path,
            // mirroring `MemoryPressureMonitor` (terminal-notch-hud.md
            // NC-B).
            NotchCompanionModel.shared.register(session)
            // An externally requested folder (rafu CLI / Finder) wins
            // over last-workspace restoration for a fresh window. Per the
            // first-launch design's simplest, most consistent behavior, the
            // intro still offers itself underneath — it does not special-
            // case an external open.
            if let file = ExternalOpenRequests.shared.takeWorkspaceFile() {
                WorkspaceRestorationGate.hasRestored = true
                session.openWorkspaceFile(at: file)
                offerLaunchScreens()
                return
            }
            if let url = ExternalOpenRequests.shared.takeForNewWindow()
                ?? ExternalOpenRequests.shared.take()
            {
                WorkspaceRestorationGate.hasRestored = true
                session.openLocalWorkspace(at: url)
                offerLaunchScreens()
                return
            }
            if !WorkspaceRestorationGate.hasRestored {
                WorkspaceRestorationGate.hasRestored = true
                await session.restoreLastWorkspaceIfAvailable()
            }
            offerLaunchScreens()
        }
        .onChange(of: ExternalOpenRequests.shared.hasPending) { _, hasPending in
            // While running, the key window consumes CLI/Finder opens.
            guard hasPending, controlActiveState == .key else { return }
            // A saved workspace only fills an empty window.
            if session.descriptor == nil, let file = ExternalOpenRequests.shared.takeWorkspaceFile()
            {
                session.openWorkspaceFile(at: file)
                return
            }
            if let url = ExternalOpenRequests.shared.take() {
                session.openLocalWorkspace(at: url)
            }
        }
        .onDisappear {
            WorkspaceWindowRegistry.shared.deregister(session: session)
            NotchCompanionModel.shared.unregister(session)
            FirstLaunchExperienceModel.shared.relinquishHost(session)
        }
    }

    /// The introduction for a new user, or What's New after an update.
    private func offerLaunchScreens() {
        FirstLaunchExperienceModel.shared.offerOnFirstLaunch(hostedBy: session)
        WhatsNewStore.shared.offerAfterLaunch(with: openWindow)
    }

    private var choice: RafuThemeChoice? { RafuThemeChoice(rawValue: themeChoice) }
    private var theme: RafuTheme {
        _ = themeRevision
        return RafuThemeCatalog.resolved(identifier: themeChoice, systemScheme: systemScheme)
    }
    private var preferredColorScheme: ColorScheme? {
        choice == .system ? nil : theme.colorScheme
    }
}
