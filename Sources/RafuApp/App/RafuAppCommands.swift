import AppKit
import RafuCore
import SwiftUI

extension FocusedValues {
    /// True while the commit summary or description field has focus.
    @Entry var commitComposerFocused: Bool?
}

struct RafuAppCommands: Commands {
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.workspaceSession) private var workspaceSession
    @FocusedValue(\.voiceCompanion) private var voiceCompanion
    @FocusedValue(\.canvasNoteEditing) private var editingNote
    @FocusedValue(\.commitComposerFocused) private var isCommitComposerFocused

    /// Commit, Stage All and Draft Message with AI (G7): the menu and key
    /// path for the commit composer's actions. The composer's buttons carry
    /// no key equivalent, so each key is registered once. ⌘Return is on the
    /// Commit item only while a commit is possible, a commit message field
    /// has focus, and no Ensemble note is in Edit mode (then Format > Done
    /// Editing owns ⌘Return).
    @ViewBuilder
    private var commitCommandItems: some View {
        let presentation = workspaceSession?.commitComposerPresentation()
        let canCommit = GitCommitMenuAvailability.canCommit(presentation)
        Button("Commit") {
            guard let session = workspaceSession,
                GitCommitMenuAvailability.canCommit(session.commitComposerPresentation())
            else { return }
            Task { await session.commit() }
        }
        .keyboardShortcut(
            GitCommitMenuAvailability.commitOwnsShortcut(
                presentation, isComposerFocused: isCommitComposerFocused == true,
                isNoteEditing: editingNote != nil)
                ? KeyboardShortcut(.return, modifiers: .command) : nil
        )
        .disabled(!canCommit)

        Button("Stage All") {
            guard let session = workspaceSession else { return }
            Task { await session.stageAll() }
        }
        .disabled(
            !GitCommitMenuAvailability.canStageAll(
                presentation, isHunkBusy: workspaceSession?.isGitHunkActionBusy == true))

        Button("Draft Message with AI") {
            workspaceSession?.startAICommitGeneration()
        }
        .keyboardShortcut("g", modifiers: [.command, .option])
        .disabled(
            !GitCommitMenuAvailability.canDraft(
                canGenerate: workspaceSession?.canGenerateAICommitMessage == true,
                isBusy: workspaceSession?.isGitBusy == true))
    }

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            CheckForUpdatesCommand()
            LiveActivityStartAgainCommand()
        }

        CommandGroup(replacing: .appSettings) {
            // Settings is the standard Settings scene window, never an editor
            // tab: one window serves every workspace window.
            Button("Settings…") {
                openSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
        }

        CanvasCommands()

        CommandGroup(replacing: .newItem) {
            // Issue #6: ⌘N opens a blank untitled document (⌘S saves it
            // anywhere via a save panel), matching VS Code's File > New File
            // instead of opening a second window.
            Button("New File") {
                workspaceSession?.newUntitledDocument()
            }
            .keyboardShortcut("n", modifiers: .command)
            .disabled(workspaceSession == nil)

            // Issue #7: what ⌘N used to do (open a new window) moves to
            // ⌘⇧N.
            Button("New Workspace Window") {
                openWindow(id: "workspace")
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])

            Button("Open Folder…") {
                workspaceSession?.requestOpenFolder()
            }
            .keyboardShortcut("o", modifiers: .command)
            .disabled(workspaceSession == nil)

            WorkspaceOpenCommandItems(session: workspaceSession)
        }

        CommandGroup(replacing: .saveItem) {
            Button(contextualSaveTitle) { performContextualSave() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(contextualSaveDisabled)

            Button("Save Terminal Group As…") { performSaveTerminalGroupAs() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(disabled(.saveAs))

            Divider()
            WorkspaceSaveCommandItems(session: workspaceSession)

            Divider()
            // ⇧⌘C / ⌥⌘C (VS Code's Copy Path pair). No other menu, the
            // editor, the terminal, or an Ensemble board binds these keys.
            // See files-tree-selection-and-trash.md.
            Button("Copy Relative Path") {
                workspaceSession?.copyPathOfActiveItem(.relative)
            }
            .keyboardShortcut("c", modifiers: [.command, .shift])
            .disabled(workspaceSession?.pathCopyTarget == nil)
            Button("Copy Absolute Path") {
                workspaceSession?.copyPathOfActiveItem(.absolute)
            }
            .keyboardShortcut("c", modifiers: [.command, .option])
            .disabled(workspaceSession?.pathCopyTarget == nil)
            // ⌘⌫ is shared with Ensemble > Delete Link. This item is on only
            // while the Files List has keyboard focus, so ⌘⌫ still deletes to
            // the line start in an editor or a terminal, and still deletes a
            // selected link on a board. Plain ⌫ is never bound.
            Button("Move to Trash") {
                guard let session = workspaceSession, session.canMoveTreeSelectionToTrash
                else { return }
                session.requestTrash(paths: session.orderedSelectedTreePaths)
            }
            .keyboardShortcut(.delete, modifiers: .command)
            .disabled(workspaceSession?.canMoveTreeSelectionToTrash != true)
        }

        // Replaces the default File > Print… so ⌘P owns Go to File.
        CommandGroup(replacing: .printItem) {
            Button("Go to File…") {
                workspaceSession?.showCommandPalette(seed: "")
            }
            .keyboardShortcut("p", modifiers: .command)
            .disabled(workspaceSession == nil)
        }

        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Toggle Line Comment") { workspaceSession?.toggleLineComment() }
                .keyboardShortcut("/", modifiers: .command)
                .disabled(workspaceSession?.selectedDocument == nil)
            Button("Select Next Occurrence") { workspaceSession?.selectNextOccurrence() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(workspaceSession?.selectedDocument == nil)
            Button("Select All Occurrences") { workspaceSession?.selectAllOccurrences() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(workspaceSession?.selectedDocument == nil)
            Button("Add Caret Above") { workspaceSession?.addCaretAbove() }
                .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                .disabled(workspaceSession?.selectedDocument == nil)
            Button("Add Caret Below") { workspaceSession?.addCaretBelow() }
                .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                .disabled(workspaceSession?.selectedDocument == nil)
            Divider()
            // Move/Duplicate Line deliberately carry NO `.keyboardShortcut`.
            // Plain Option+Up/Down and Shift+Option+Up/Down are handled by
            // `RafuTextView.keyDown(with:)` instead, scoped to the editor's
            // first responder only — a SwiftUI key-equivalent here would
            // hijack ordinary Option+arrow paragraph-navigation everywhere
            // else (command palette, find bar, settings fields) and the
            // embedded terminal. These items stay reachable via the menu and
            // Full Keyboard Access.
            Button("Move Line Up") { workspaceSession?.moveLineUp() }
                .disabled(workspaceSession?.selectedDocument == nil)
            Button("Move Line Down") { workspaceSession?.moveLineDown() }
                .disabled(workspaceSession?.selectedDocument == nil)
            Button("Duplicate Line Up") { workspaceSession?.duplicateLineUp() }
                .disabled(workspaceSession?.selectedDocument == nil)
            Button("Duplicate Line Down") { workspaceSession?.duplicateLineDown() }
                .disabled(workspaceSession?.selectedDocument == nil)
            Button("Delete Line") { workspaceSession?.deleteLine() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(workspaceSession?.selectedDocument == nil)
            Divider()
            Button("Find in File…") { workspaceSession?.showDocumentFind() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(workspaceSession?.selectedDocument == nil)
            Button("Find and Replace in File…") {
                workspaceSession?.showDocumentFind(includeReplace: true)
            }
            .keyboardShortcut("f", modifiers: [.command, .option])
            .disabled(workspaceSession?.selectedDocument == nil)
            Divider()
            ChatQuoteMenu()
        }

        CommandMenu(RafuApplication.displayName) {
            Button("Command Palette…") {
                workspaceSession?.showCommandPalette(seed: ">")
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])

            // Issue #14: ⌘B toggles the Files/Search/Source Control
            // sidebar, mirroring `NavigationSplitView`'s own built-in
            // toolbar toggle (ADR 0002's "one system sidebar toggle" — this
            // is a keyboard path to that same control, not a second one).
            Button("Toggle Sidebar") {
                workspaceSession?.toggleSidebar()
            }
            .keyboardShortcut("b", modifiers: .command)
            .disabled(workspaceSession == nil)

            // Issue #14: ⌃G opens the command palette seeded with ":" for
            // go-to-line ("Go to Line…" mirrors VS Code's Ctrl+G).
            Button("Go to Line…") {
                workspaceSession?.showCommandPalette(seed: ":")
            }
            .keyboardShortcut("g", modifiers: [.control])
            .disabled(workspaceSession?.selectedDocument == nil)

            Button("Search Workspace") {
                workspaceSession?.showNavigator(.search)
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])

            // Issue #14: ⌘⇧G stays Show Source Control — do NOT rebind ⌘G.
            Button("Show Source Control") {
                workspaceSession?.showNavigator(.sourceControl)
            }
            .keyboardShortcut("g", modifiers: [.command, .shift])

            // Agent History (X12): ⌘⇧H, next to ⌘⇧F Search and ⌘⇧G Source Control.
            Button("Show Agent History") {
                workspaceSession?.showNavigator(.history)
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])
            .disabled(workspaceSession?.rootURL == nil)

            Button("Show Ensembles") {
                workspaceSession?.showEnsembles()
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(workspaceSession?.rootURL == nil)

            Divider()

            // Rafu Voice (ADR 0035). The menu chord adds ⇧ so it never
            // competes with push-to-talk ⌃⌥Space, which a key monitor owns.
            Button(
                VoiceSession.shared.machine.mic == .latched ? "Stop Listening" : "Start Listening"
            ) {
                VoiceSession.shared.toggleLatched()
            }
            .keyboardShortcut(.space, modifiers: [.control, .option, .shift])

            Button("Stop Speaking") {
                VoiceSession.shared.stopSpeaking()
            }
            .keyboardShortcut(".", modifiers: [.control, .option, .shift])
            .disabled(VoiceSession.shared.blobState != .speaking)

            Button("End Voice Session") {
                Task { await VoiceSession.shared.close(reason: .user) }
            }
            .keyboardShortcut("e", modifiers: [.control, .option, .shift])
            .disabled(!VoiceSession.shared.blobState.isOpen)

            // The waiting Confirm card, from the keyboard. A removal gets no
            // shortcut (ADR 0033: Return never runs one); its menu item stays.
            Button(
                VoiceSession.shared.pendingConfirm?.isDestructive == true
                    ? "Approve Voice Removal" : "Approve Voice Request"
            ) {
                VoiceSession.shared.answerConfirm(.allowOnce)
            }
            .keyboardShortcut(
                VoiceSession.shared.pendingConfirm?.isDestructive == true
                    ? nil : KeyboardShortcut(.return, modifiers: [.control, .option, .shift])
            )
            // A request that must be read whole is answered on its card only.
            .disabled(VoiceSession.shared.pendingConfirm?.allowsQuickApproval != true)

            Button("Cancel Voice Request") {
                VoiceSession.shared.answerConfirm(.cancel)
            }
            .keyboardShortcut(.escape, modifiers: [.control, .option, .shift])
            .disabled(VoiceSession.shared.pendingConfirm == nil)

            Button("Show Voice Timeline") {
                voiceCompanion?.showsTimeline = true
            }
            .keyboardShortcut("t", modifiers: [.control, .option, .shift])
            .disabled(voiceCompanion == nil)

            Button("Move Voice Companion to Next Corner") {
                voiceCompanion?.moveToNextCorner()
            }
            .disabled(voiceCompanion == nil)

            Divider()

            commitCommandItems

            Divider()

            Button("Stage Hunk") {
                guard let session = workspaceSession,
                    let hunk = soleHunk(in: session, scope: .workingTree)
                else { return }
                Task { await session.stageHunk(hunk) }
            }
            .disabled(
                workspaceSession.map {
                    soleHunk(in: $0, scope: .workingTree) == nil || $0.isGitBusy
                        || $0.isGitHunkActionBusy
                } ?? true
            )

            Button("Unstage Hunk") {
                guard let session = workspaceSession,
                    let hunk = soleHunk(in: session, scope: .staged)
                else { return }
                Task { await session.unstageHunk(hunk) }
            }
            .disabled(
                workspaceSession.map {
                    soleHunk(in: $0, scope: .staged) == nil || $0.isGitBusy
                        || $0.isGitHunkActionBusy
                } ?? true
            )

            Button("Stash Changes") {
                guard let session = workspaceSession else { return }
                Task { await session.stashChanges(message: "", includeUntracked: false) }
            }
            .disabled(
                workspaceSession.map {
                    !hasTrackedChanges(in: $0) || $0.isGitBusy || $0.isGitHunkActionBusy
                } ?? true
            )

            Button("Blame File") {
                guard let session = workspaceSession else { return }
                Task { await session.openBlameForSelectedFile() }
            }
            .disabled(
                workspaceSession.map {
                    $0.selectedDocument == nil || $0.selectedDocument?.isDirty == true
                        || $0.gitSnapshot == nil || $0.isGitBusy
                } ?? true
            )

            Button("Toggle Inline Blame") {
                workspaceSession?.toggleInlineBlame()
            }
            .disabled(workspaceSession == nil)

            // Issue #15: every committed AND uncommitted line, not just the
            // caret's — a separate, independently toggled decoration from
            // "Toggle Inline Blame" above.
            Button("Toggle File Blame") {
                workspaceSession?.toggleFileBlameAnnotations()
            }
            .disabled(workspaceSession == nil)

            // AI tab-completion is feature-flagged off until it is ready;
            // the menu item disappears entirely rather than sitting disabled.
            if WorkspaceSession.isAICompletionFeatureAvailable {
                Button("Toggle AI Completion") {
                    workspaceSession?.toggleAICompletion()
                }
                .disabled(workspaceSession == nil)
            }

            Button("Peek Change at Line") {
                workspaceSession?.peekChangeAtCaret()
            }
            .disabled(
                workspaceSession.map {
                    $0.selectedDocument == nil || $0.gitSnapshot == nil
                } ?? true
            )

            Divider()

            Button("Publish to GitHub…") {
                workspaceSession?.isGitHubPublishPresented = true
            }
            .disabled(workspaceSession?.canPublishToGitHub != true)

            Button("Suggest .gitignore…") {
                workspaceSession?.startIgnoreSuggestion(kind: .gitignore)
            }
            .disabled(workspaceSession?.rootURL == nil)

            Button("Suggest .dockerignore…") {
                workspaceSession?.startIgnoreSuggestion(kind: .dockerignore)
            }
            .disabled(workspaceSession?.rootURL == nil)

            Divider()

            Button("Next Tab") {
                cycleEditorTab(.forward)
            }
            .keyboardShortcut(.tab, modifiers: [.control])
            .disabled(workspaceSession?.canCycleEditorTabs != true)

            Button("Previous Tab") {
                cycleEditorTab(.backward)
            }
            .keyboardShortcut(.tab, modifiers: [.control, .shift])
            .disabled(workspaceSession?.canCycleEditorTabs != true)

            Divider()

            Button("Toggle Terminal Group") {
                workspaceSession?.toggleTerminal()
            }
            .keyboardShortcut("`", modifiers: [.control])
            .disabled(disabled(.toggle))

            Button("New Terminal Group") {
                workspaceSession?.newTerminalGroup()
            }
            .keyboardShortcut("`", modifiers: [.control, .shift])
            .disabled(disabled(.newGroup))

            Button("New Agent Terminal…") {
                workspaceSession?.presentAgentTerminalSheet()
            }
            .keyboardShortcut("a", modifiers: [.command, .shift])
            .disabled(workspaceSession?.descriptor == nil)

            // Shown only when the catalog has ≥2 discovered shells
            // (terminal-manager.md T-C) — a single-shell machine has
            // nothing to choose between.
            if let shells = workspaceSession?.availableTerminalShells, shells.count >= 2 {
                Menu("New Terminal With Shell") {
                    ForEach(shells) { shell in
                        Button(
                            "\(TerminalNaming.shellMenuTitle(for: shell, among: shells)) — \(shell.path)"
                        ) {
                            workspaceSession?.newTerminalTab(shell: shell)
                        }
                    }
                }
            }

            // No keyboard shortcut (terminal-manager.md T-B): a menu key
            // equivalent is consumed app-wide before any first responder, so
            // ⌃⇧T would permanently steal readline's transpose-chars from
            // every embedded shell. ⌘⇧T is reserved here for Split Terminal
            // Down only while a Terminal Group is selected; outside that
            // context it remains disabled for a future Reopen Closed Tab.
            Button("Show Terminals") {
                workspaceSession?.showNavigator(.terminals)
            }
            .disabled(workspaceSession?.rootURL == nil)

            Button("Show Resources") {
                workspaceSession?.showResources()
            }
            .accessibilityIdentifier(NavigationCommandID.showResources)
            .disabled(workspaceSession == nil)

            Divider()

            Button("Go to Definition") {
                workspaceSession?.navigate(kind: .definition)
            }
            .keyboardShortcut("j", modifiers: [.control, .command])
            .accessibilityIdentifier(NavigationCommandID.goToDefinition)
            .disabled(workspaceSession?.selectedDocument == nil)

            Button("Go to Declaration") {
                workspaceSession?.navigate(kind: .declaration)
            }
            .accessibilityIdentifier(NavigationCommandID.goToDeclaration)
            .disabled(workspaceSession?.selectedDocument == nil)

            Button("Find References") {
                workspaceSession?.navigate(kind: .references)
            }
            .keyboardShortcut("r", modifiers: [.control, .command])
            .accessibilityIdentifier(NavigationCommandID.findReferences)
            .disabled(workspaceSession?.selectedDocument == nil)

            Divider()

            Button("Close Editor") {
                workspaceSession?.requestCloseActiveTab()
            }
            .keyboardShortcut("w", modifiers: .command)
            .disabled(isTerminalGroupModalPresented)
        }

        // One `Group`: the Xcode 26.6 SDK on CI accepts at most 10 items in a
        // `CommandsBuilder` block. A newer local SDK accepts more, so only CI
        // shows the "extra argument in call" error.
        Group {
            terminalGroupCommands

            meetingsCommands

            // `after: .help`, never `replacing: .help` — replacing deletes the
            // system Help menu item entirely.
            CommandGroup(after: .help) {
                Button("What's New in Rafu") { WhatsNewStore.shared.open(with: openWindow) }
                Button("Play the Intro Again") {
                    guard let workspaceSession else { return }
                    FirstLaunchExperienceModel.shared.replay(hostedBy: workspaceSession)
                }
                .disabled(workspaceSession == nil)
                // Rafu's own log for this run, as a text file the person
                // shares by hand. Nothing is sent.
                Button("Export Diagnostics…") {
                    RafuDiagnosticsExporter.shared.run()
                }
                meetingsExportDiagnosticsButton
            }
        }
    }

    /// The Meetings menu: Open Meetings (⇧⌘M, an app shortcut, not a
    /// system-wide key), Start/Stop Recording, Pause/Resume Recording, and
    /// Export Meeting Diagnostics…. Opening the window and Start Recording
    /// make the Meetings feature; the menu itself, Stop, Pause and Resume
    /// do not. The recording items have no key (the menu path is enough).
    private var meetingsCommands: some Commands {
        CommandMenu("Meetings") {
            Button("Open Meetings") {
                openWindow(id: MeetingsWindowRoot.windowID)
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])
            meetingsRecordingItems
            Divider()
            meetingsExportDiagnosticsButton
        }
    }

    /// Start/Stop Recording and Pause/Resume Recording. Each reads the
    /// existing feature only; Start Recording is the one user action that
    /// makes it.
    @ViewBuilder
    private var meetingsRecordingItems: some View {
        let factory = MeetingsFeatureFactory.shared
        let menu = MeetingsMenuState(
            isAvailable: factory.availability.isAvailable,
            session: factory.feature?.session)
        Button(menu.recordTitle) {
            if menu.recordStops {
                MeetingsFeatureFactory.shared.feature?.session.stop()
            } else {
                let feature = MeetingsFeatureFactory.shared.resolve()
                guard feature.availability.isAvailable, feature.session.canStartRecording
                else { return }
                openWindow(id: MeetingsWindowRoot.windowID)
                feature.session.startRecording()
            }
        }
        .disabled(!menu.isRecordEnabled)
        Button(menu.pauseTitle) {
            guard let session = MeetingsFeatureFactory.shared.feature?.session else { return }
            switch session.recorderState {
            case .recording: session.pause()
            case .paused: session.resume()
            case .idle, .starting, .stopping, .problem: break
            }
        }
        .disabled(!menu.isPauseEnabled)
    }

    /// Export Meeting Diagnostics…, in the Meetings menu and the Help menu.
    /// Not active on a Mac without Meetings or when no exporter is
    /// registered. Before the feature is made the item stays active; the
    /// first use makes the feature and runs its exporter.
    private var meetingsExportDiagnosticsButton: some View {
        let factory = MeetingsFeatureFactory.shared
        let isAvailable = factory.availability.isAvailable
        let isEnabled =
            isAvailable && (factory.feature.map { $0.canExportDiagnostics } ?? true)
        return Button("Export Meeting Diagnostics…") {
            factory.resolve().exportDiagnostics()
        }
        .disabled(!isEnabled)
    }

    private func soleHunk(in session: WorkspaceSession, scope: GitDiffScope) -> GitDiffHunk? {
        guard let openDiff = session.gitOpenDiff,
            openDiff.scope == scope,
            openDiff.diff.hunks.count == 1,
            session.gitSnapshot?.changes.first(where: { $0.path == openDiff.diff.path })?.kind
                == .modified
        else { return nil }
        return openDiff.diff.hunks[0]
    }

    /// A keyboard key equivalent keeps Control held until the switcher
    /// commits on modifier release. Choosing the same command with the mouse
    /// has no modifier-release event, so it performs the equivalent one-step
    /// selection immediately instead of leaving the overlay stranded.
    private func cycleEditorTab(_ direction: EditorTabSwitcherDirection) {
        guard let workspaceSession else { return }
        workspaceSession.cycleEditorTabSwitcher(direction)
        if !NSEvent.modifierFlags.contains(.control) {
            workspaceSession.commitEditorTabSwitcher()
        }
    }

    private func hasTrackedChanges(in session: WorkspaceSession) -> Bool {
        session.gitSnapshot?.changes.contains { $0.kind != .untracked } == true
    }

    private var isTerminalGroupModalPresented: Bool {
        workspaceSession?.isTerminalGroupModalInputBlocked == true
    }

    private var contextualSaveDisabled: Bool {
        guard let workspaceSession else { return true }
        if workspaceSession.selectedCanvasID != nil { return isTerminalGroupModalPresented }
        if workspaceSession.selectedTerminalGroupID != nil {
            return !workspaceSession.terminalGroupPresentationAvailability(.save).isEnabled
        }
        return isTerminalGroupModalPresented || (workspaceSession.selectedDocument == nil)
    }

    private var contextualSaveTitle: String {
        if workspaceSession?.selectedCanvasID != nil { return "Save Ensemble" }
        return workspaceSession?.selectedTerminalGroupID == nil ? "Save" : "Save Terminal Group"
    }

    private func performContextualSave() {
        guard let workspaceSession else { return }
        if let id = workspaceSession.selectedCanvasID {
            workspaceSession.saveCanvas(id)
        } else if let groupID = workspaceSession.selectedTerminalGroupID {
            guard workspaceSession.terminalGroupPresentationAvailability(.save).isEnabled else {
                return
            }
            workspaceSession.requestTerminalGroupSave(groupID)
        } else {
            workspaceSession.saveSelectedDocument()
        }
    }

    private func performSaveTerminalGroupAs() {
        guard let groupID = workspaceSession?.selectedTerminalGroupID,
            workspaceSession?.terminalGroupPresentationAvailability(.saveAs).isEnabled == true
        else { return }
        workspaceSession?.requestTerminalGroupSaveAs(groupID)
    }

    private var terminalGroupCommands: some Commands {
        CommandMenu("Terminal Group") {
            Button(
                workspaceSession?.selectedTerminalGroupID == nil
                    ? "New Terminal Group" : "Split Terminal Right"
            ) {
                guard let workspaceSession else { return }
                if workspaceSession.selectedTerminalGroupID == nil {
                    guard
                        workspaceSession.terminalGroupPresentationAvailability(.newGroup).isEnabled
                    else { return }
                    workspaceSession.newTerminalGroup()
                } else {
                    guard
                        workspaceSession.terminalGroupPresentationAvailability(.splitRight)
                            .isEnabled
                    else { return }
                    workspaceSession.splitFocusedTerminalPane(.right)
                }
            }
            .keyboardShortcut("t", modifiers: .command)
            .disabled(
                disabled(workspaceSession?.selectedTerminalGroupID == nil ? .newGroup : .splitRight)
            )

            Button("Split Terminal Down") {
                guard let workspaceSession,
                    workspaceSession.terminalGroupPresentationAvailability(.splitDown).isEnabled
                else { return }
                workspaceSession.splitFocusedTerminalPane(.down)
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            .disabled(disabled(.splitDown))

            Divider()

            Button("Focus Terminal Pane Left") {
                guardAvailable(.focus(.left)) { $0.focusTerminalPane(.left) }
            }
            .keyboardShortcut(.leftArrow, modifiers: [.control, .command])
            .disabled(disabled(.focus(.left)))
            Button("Focus Terminal Pane Right") {
                guardAvailable(.focus(.right)) { $0.focusTerminalPane(.right) }
            }
            .keyboardShortcut(.rightArrow, modifiers: [.control, .command])
            .disabled(disabled(.focus(.right)))
            Button("Focus Terminal Pane Up") {
                guardAvailable(.focus(.up)) { $0.focusTerminalPane(.up) }
            }
            .keyboardShortcut(.upArrow, modifiers: [.control, .command])
            .disabled(disabled(.focus(.up)))
            Button("Focus Terminal Pane Down") {
                guardAvailable(.focus(.down)) { $0.focusTerminalPane(.down) }
            }
            .keyboardShortcut(.downArrow, modifiers: [.control, .command])
            .disabled(disabled(.focus(.down)))

            Divider()

            Button("Rename Terminal Group…") {
                guardAvailable(.rename) { session in
                    if let id = session.selectedTerminalGroupID {
                        session.requestTerminalGroupRename(id)
                    }
                }
            }
            .disabled(disabled(.rename))
            Button("Save Terminal Group") { guardAvailable(.save) { _ in performContextualSave() } }
                .disabled(disabled(.save))
            Button("Save Terminal Group As…") {
                guardAvailable(.saveAs) { _ in performSaveTerminalGroupAs() }
            }
            .disabled(disabled(.saveAs))
            Button("Start Terminal Pane") {
                guardAvailable(.startPane) { session in
                    if let id = session.focusedTerminalPaneID { session.startTerminalPane(id) }
                }
            }
            .disabled(disabled(.startPane))
            Button("Set Pane Starting Folder…") {
                guardAvailable(.setFolder) { session in
                    if let id = session.focusedTerminalPaneID {
                        session.requestTerminalPaneStartingFolder(id)
                    }
                }
            }
            .disabled(disabled(.setFolder))
            Button("Start All Restartable Panes") {
                guardAvailable(.startAll) { session in
                    if let id = session.selectedTerminalGroupID {
                        session.startAllRestartableTerminalPanes(in: id)
                    }
                }
            }
            .disabled(disabled(.startAll))
            Button("Close Terminal Pane") {
                guardAvailable(.closePane) { session in
                    if let id = session.focusedTerminalPaneID { session.closeTerminalPane(id) }
                }
            }
            .disabled(disabled(.closePane))
            Button("Hide Terminal Group") {
                guardAvailable(.hide) { session in
                    if let id = session.selectedTerminalGroupID { session.hideTerminalGroup(id) }
                }
            }
            .disabled(disabled(.hide))
            Button("Close Terminal Group") {
                guardAvailable(.closeGroup) { session in
                    if let id = session.selectedTerminalGroupID {
                        session.requestTerminalGroupClose(id)
                    }
                }
            }
            .disabled(disabled(.closeGroup))
        }
    }

    private func disabled(_ action: WorkspaceSession.TerminalGroupPresentationAction) -> Bool {
        workspaceSession?.terminalGroupPresentationAvailability(action).isEnabled != true
    }

    private func guardAvailable(
        _ action: WorkspaceSession.TerminalGroupPresentationAction,
        perform: (WorkspaceSession) -> Void
    ) {
        guard let workspaceSession,
            workspaceSession.terminalGroupPresentationAvailability(action).isEnabled
        else { return }
        perform(workspaceSession)
    }
}

/// The titles and the active state of the recording items of the Meetings
/// menu. Pure, so a test checks each rule without a menu.
nonisolated struct MeetingsMenuState: Equatable {
    var isAvailable: Bool
    /// False before the Meetings feature is made.
    var featureExists: Bool
    var canStartRecording: Bool
    var recorderState: MeetingRecorderState

    init(
        isAvailable: Bool, featureExists: Bool, canStartRecording: Bool,
        recorderState: MeetingRecorderState
    ) {
        self.isAvailable = isAvailable
        self.featureExists = featureExists
        self.canStartRecording = canStartRecording
        self.recorderState = recorderState
    }

    @MainActor
    init(isAvailable: Bool, session: MeetingsSessionModel?) {
        self.init(
            isAvailable: isAvailable, featureExists: session != nil,
            canStartRecording: session?.canStartRecording ?? false,
            recorderState: session?.recorderState ?? .idle)
    }

    /// True while a recording runs or is paused: the record item stops it.
    var recordStops: Bool {
        switch recorderState {
        case .recording, .paused: true
        case .idle, .starting, .stopping, .problem: false
        }
    }

    var recordTitle: String { recordStops ? "Stop Recording" : "Start Recording" }

    /// Stop: a recording runs. Start: Meetings can run here, and the
    /// feature is not made yet (the first use makes it) or it can start.
    var isRecordEnabled: Bool {
        guard isAvailable else { return false }
        if recordStops { return true }
        return !featureExists || canStartRecording
    }

    var pauseTitle: String {
        if case .paused = recorderState { return "Resume Recording" }
        return "Pause Recording"
    }

    var isPauseEnabled: Bool { isAvailable && featureExists && recordStops }
}
