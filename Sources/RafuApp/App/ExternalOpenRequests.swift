import AppKit
import Observation

/// Folder-open requests arriving from outside the app — the `rafu` CLI
/// launches the bundle via `/usr/bin/open -a` with the folder as a document,
/// and Finder "Open With" does the same. The app delegate enqueues them here;
/// scene roots consume them (the key window wins; a fresh window consumes at
/// startup and skips last-workspace restoration).
@MainActor
@Observable
final class ExternalOpenRequests {
    static let shared = ExternalOpenRequests()

    private(set) var pending: [URL] = []
    /// `.rafuworkspace` files waiting for a fresh window
    /// (`WorkspaceFileOpenRouter`). Only a window that has no workspace
    /// takes one, so an open workspace is never replaced.
    private(set) var pendingWorkspaceFiles: [URL] = []

    func enqueue(_ urls: [URL]) {
        let folders = urls.filter { url in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
                && isDirectory.boolValue
        }
        guard !folders.isEmpty else { return }
        pending.append(contentsOf: folders)
    }

    /// Pops the oldest pending folder, or nil. All consumers are MainActor,
    /// so the first window to take a request wins and the rest see nothing.
    func take() -> URL? {
        guard !pending.isEmpty else { return nil }
        return pending.removeFirst()
    }

    func enqueueWorkspaceFiles(_ urls: [URL]) {
        let files = urls.filter(WorkspaceSession.isWorkspaceFile)
        guard !files.isEmpty else { return }
        pendingWorkspaceFiles.append(
            contentsOf: files.prefix(8 - min(8, pendingWorkspaceFiles.count)))
    }

    func takeWorkspaceFile() -> URL? {
        guard !pendingWorkspaceFiles.isEmpty else { return nil }
        return pendingWorkspaceFiles.removeFirst()
    }

    var hasPending: Bool { !pending.isEmpty || !pendingWorkspaceFiles.isEmpty }

    /// Folders that must open in a NEW window (Agent History's "Open Project
    /// Folder"). Kept apart from `pending` because the key window consumes
    /// `pending` itself, which would replace the workspace the user is in.
    /// Only a fresh scene's startup takes these.
    @ObservationIgnored private var pendingForNewWindow: [URL] = []

    func enqueueForNewWindow(_ url: URL) {
        pendingForNewWindow.append(url)
    }

    func cancelNewWindowRequest(_ url: URL) {
        if let index = pendingForNewWindow.lastIndex(of: url) {
            pendingForNewWindow.remove(at: index)
        }
    }

    func takeForNewWindow() -> URL? {
        guard !pendingForNewWindow.isEmpty else { return nil }
        return pendingForNewWindow.removeFirst()
    }
}

/// Receives `application(_:open:)` for folders passed by `open -a` (the CLI
/// path) or Finder and routes them to `ExternalOpenRequests`. Also starts the
/// app-level memory-pressure monitor exactly once, at launch, regardless of
/// how many workspace windows subsequently open.
final class RafuAppDelegate: NSObject, NSApplicationDelegate {
    private let terminationPersistence = WorkspaceTerminationPersistence()

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Before the launch Apple events arrive, so a widget tap that
        // launches Rafu is not lost.
        installGetURLHandler()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Again after launch: SwiftUI may install its own URL handler while
        // it finishes launching. Rafu has no other URL scheme, so its
        // handler owns every URL event.
        installGetURLHandler()
        // One line: how this process sees the private board drag type.
        EnsembleDropLog.logTypeDeclaration()
        // Diagnostics: a sidebar press that moved but started no board drag.
        EnsembleDropPressMonitor.shared.install()
        CanvasDiagramPanels.registerPaletteItems()  // X9 diagrams
        GeneratedViewActions.install()  // wave 3: generated view cards
        MemoryPressureMonitor.shared.start()
        // Before any window or the notch strip appears: loops read it.
        RafuMotionGate.shared.start()
        // Push-to-talk ⌃⌥Space: a Carbon hot key plus a local key monitor.
        // No engine, socket or timer exists until the key is pressed.
        VoiceHotkey.shared.install()
        LauncherIPCServer.shared.start()
        // Registering the reply-capable notification category and
        // delegate never prompts for permission — safe unconditionally, at
        // launch, before the user has ever enabled or triggered a terminal
        // bell notification (terminal-manager.md T-E). This is the only
        // call into `SystemTerminalAttentionNotifier` from outside
        // `WorkspaceSession`, and it stays free of `import
        // UserNotifications` itself — the static method is the seam.
        SystemTerminalAttentionNotifier.registerCategoryAndDelegate()
        // The Meetings status parts only (menu bar item, floating bar,
        // notch section): no speech engine, device or process. Before the
        // companion, so its first tab list has Meetings.
        MeetingsFeatureFactory.shared.prepareStatusAtLaunch()
        // The resting strip is app-global, not per-window — activate it
        // once at launch (idempotent; a no-op on a non-notch/disabled
        // machine, terminal-notch-hud.md NC-B).
        NotchCompanionModel.shared.activateIfEnabled()
        // Watches the agent hook spool only if the person connected a
        // provider in Settings ▸ Agents. Never installs or changes hooks.
        AgentActivityStore.shared.start()
        // Tells the hook helper whether an agent may correct a view in its reply.
        ChatViewCheckSwitch.shared.start()
        // Follows `/resume` in Claude Code to a conversation that runs in the
        // background. Reads the file of each live Claude Code session only.
        AgentShownSessions.shared.start()
        // Remembers which conversation each Ensemble agent has, for the next
        // Start. It reads its rows when a board opens, and starts nothing.
        CanvasAgentResumes.shared.start(
            store: ChatLiveFeedInstall.store, index: ChatLiveFeedInstall.store)
        // Tells an idle Antigravity agent that Ensemble messages wait (the
        // opt-in line and the Deliver action). Reads and types nothing now.
        AntigravityMessageNudge.shared.start()
        // An `agy` message waiter registered or ended: the same calls as a
        // new OSC 7501 status, so the nudge and the card read it again.
        CanvasLiveBridge.shared.onMessageWaiterChanged = { id in
            AntigravityMessageNudge.shared.statusChanged(id)
            AgentActivityStore.shared.noteAntigravityStatus(controllerID: id)
        }
        // Replaces a stale installed hook helper after an app update, only
        // when a provider is connected. Never installs or changes hooks.
        AgentHookSetupModel.refreshHelperAtLaunch()
        // Re-points a broken or temporary Rafu path only: the terminal link
        // (~/.local/bin/rafu or rafu-lightning) and the Antigravity tool
        // entry. It never creates one. It runs in both app copies, each for
        // its own names, off the main actor.
        AppBundlePathRepair.runAtLaunch()
        // The "agent is not connected" notice in terminals. Reads nothing
        // now; only an agent start can read that agent's files.
        AgentConnectNoticeStore.shared.activate()
        // After an app update only: one read of each agent's files, off the
        // main actor, then one alert sheet when a connection needs a review.
        // Writes no agent file; only the reviewed sheets write.
        AgentSetupUpdateCheck.shared.start()
        // The release app's Sparkle updater and the one-time "Move to
        // Applications" offer. Does nothing in Rafu Lightning, in a -dev
        // build, or without a feed and a public key in the Info.plist.
        AppUpdateLaunchHook.start()
        // After the companion activates: a usage link that arrived during
        // launch can now show the menu bar card or the panel.
        UsageDeepLink.launchDidFinish()
        // Ends a Live Activity that an earlier process left, then starts one
        // only when the user turned it on and Rafu is the front app.
        Task { await RafuLiveActivityController.shared.launch() }
    }

    // MARK: - Widget links (`rafu://usage`, `rafu://requests`, `RafuDeepLink`)

    private func installGetURLHandler() {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleGetURL(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    /// The URL is the event's direct object. Anything that is not an exact
    /// widget link is ignored (`UsageDeepLink.handle`).
    @objc private func handleGetURL(
        _ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor
    ) {
        guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
            let url = URL(string: text)
        else { return }
        UsageDeepLink.handle(url)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Existing tab-close and empty-window confirmation paths stay in
        // charge of their decisions. This hook first flushes Canvas content,
        // then completes workspace metadata saves.
        // The registry orders the key window first; the helper saves it last.
        let persist = { [terminationPersistence] in
            let sessions = WorkspaceWindowRegistry.shared.sessionSnapshots().map(\.session)
            terminationPersistence.request(
                sessions: sessions,
                onSaveFailure: {
                    sender.reply(toApplicationShouldTerminate: false)
                },
                reply: { sender.reply(toApplicationShouldTerminate: true) }
            )
        }
        // The Live Activity ends first, waiting at most 1 s: an activity
        // left on screen shows old values until the next launch.
        // An open voice session then sends `session.close`, waiting at most
        // 2 s, so OpenAI stops billing at once (ADR 0035).
        let liveActivity = RafuLiveActivityController.shared
        guard VoiceSession.shared.hasOpenSession || liveActivity.needsEndAtQuit else {
            persist()
            return .terminateLater
        }
        Task {
            await liveActivity.endForQuit()
            if VoiceSession.shared.hasOpenSession {
                await VoiceSession.shared.closeForQuit(limit: .seconds(2))
            }
            persist()
        }
        return .terminateLater
    }

    /// Right-click on the Dock icon: New Window, Open Meetings, and Start
    /// or Stop Recording (`RafuDockMenu`).
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        RafuDockMenu.shared.makeMenu()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Synchronous backstop: drops a voice socket that is still open.
        VoiceSession.shared.terminateNow()
        LauncherIPCServer.shared.stop()
        // Frees the answer watch lock, so a waiting Claude Code helper leaves
        // the terminal dialog in charge. The kernel would drop it at exit too.
        AgentActivityStore.shared.stopAnswering()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        // A widget link never reaches the folder path: an exact usage or
        // requests link shows its surface, any other URL in Rafu's scheme is
        // ignored.
        for url in urls where UsageDeepLink.owns(url) {
            UsageDeepLink.handle(url)
        }
        let urls = urls.filter { !UsageDeepLink.owns($0) }
        guard !urls.isEmpty else { return }
        // `.rafuensemble` files open as board tabs (X5); `.rafuworkspace`
        // files open as saved workspaces (X10); folders as before.
        let others = CanvasEnsembleOpenRouter.shared.route(urls)
        for url in others where WorkspaceSession.isWorkspaceFile(url) {
            WorkspaceFileOpenRouter.open(url)
        }
        ExternalOpenRequests.shared.enqueue(others.filter { !WorkspaceSession.isWorkspaceFile($0) })
        NSApp.activate(ignoringOtherApps: true)
    }
}
