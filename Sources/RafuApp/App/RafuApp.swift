import RafuCore
import SwiftUI

@main
struct RafuApplication: App {
    static let displayName = RafuBuildInformation.appName

    @NSApplicationDelegateAdaptor(RafuAppDelegate.self) private var appDelegate

    init() {
        // First: when a script starts this app from a Rafu terminal, the
        // app inherits that terminal's `RAFU_CANVAS_*` keys and its launcher
        // folder in `PATH`. They are not this app's. Drop them before any
        // probe, terminal or child process reads the environment.
        TerminalChildEnvironment.sanitizeOwnEnvironment()
        // Before anything writes to the defaults: the sign of a new install
        // is an empty domain.
        AppearanceFirstLaunch.run(
            defaults: .standard, domain: Bundle.main.bundleIdentifier,
            supportFolder: RafuAppIdentity.current.applicationSupportRoot())
        // Before any window reads the Window background setting: a build
        // that ran the frosted-base spike keeps its frost as the real
        // setting, and the spike's debug keys go away.
        WindowSurfacePreference.migrateFrostSpike(defaults: .standard)
        // Before any agent store reads its keys: the Cursor CLI row is now
        // Grok Build. Once; it changes only Rafu's own defaults.
        GrokBuildRosterMigration.run(defaults: .standard)
    }

    var body: some Scene {
        WindowGroup(Self.displayName, id: "workspace") {
            WorkspaceSceneRoot()
        }
        .defaultSize(width: 1_100, height: 720)
        .windowResizability(.contentMinSize)
        // Set the initial title presentation before SwiftUI orders a new
        // window. The AppKit bridge handles safe areas and later transitions.
        .windowStyle(.hiddenTitleBar)
        .commands {
            RafuAppCommands()
            WorkbenchLayoutCommands()
            CanvasNoteCommands()
            WorkspacesWindowCommands()
        }

        // Saved workspaces and recent folders (Window > Show All Workspaces,
        // ⇧⌘1). The scene's automatic Window-menu item is removed so that
        // command is the one menu path.
        Window("Workspaces", id: WorkspacesWindow.id) {
            WorkspacesWindowView()
                .rafuTypeScope()
                .rafuMotionScope()
        }
        .defaultSize(width: 560, height: 480)
        .commandsRemoved()

        // Meetings (an app-level feature, not tied to a workspace). Opened
        // by Meetings > Open Meetings (⇧⌘M); the content makes the Meetings
        // feature on first appear, never at launch. The scene's automatic
        // Window-menu item is removed so the Meetings menu is the one path.
        Window("Meetings", id: MeetingsWindowRoot.windowID) {
            MeetingsWindowRoot()
                .rafuTypeScope()
                .rafuMotionScope()
        }
        .defaultSize(width: 1180, height: 760)
        // Flat chrome like a workspace window: no system title bar band;
        // `FlatWindowChrome` in the content merges the titlebar zone.
        .windowStyle(.hiddenTitleBar)
        .commandsRemoved()

        // Help > What's New, and by itself one time after an update
        // (`WhatsNewStore`). It never comes back with the restored windows.
        Window("What's New", id: WhatsNewWindow.id) {
            WhatsNewWindow()
                .rafuTypeScope()
                .rafuMotionScope()
        }
        .defaultSize(width: WhatsNewWindow.size.width, height: WhatsNewWindow.size.height)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
        .restorationBehavior(.disabled)
        .commandsRemoved()

        Settings {
            RafuSettingsView()
                .rafuTypeScope()
                .rafuMotionScope()
                .effortControlScope()
        }
        .defaultSize(
            width: SettingsPresentationLayout.windowWidth,
            height: SettingsPresentationLayout.idealPaneHeight
                + SettingsPresentationLayout.titleRowHeight
        )
    }
}
