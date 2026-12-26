import AppKit
import OSLog
import SwiftUI

/// Bundled GX2 hunk-peek and blame-hover wiring for `CodeEditorView`,
/// threaded from `EditorCanvasView` down to `CodeEditorView.Coordinator`.
/// Bundled into one value (rather than several separate init parameters) so
/// `CodeEditorView`'s initializer stays readable. Copy SHA needs no session
/// access (plain `NSPasteboard`) and is built directly by the Coordinator.
struct GitPeekActions {
    let workingTreeDiffProvider: @MainActor () async -> GitFileDiff?
    let stageHunk: @MainActor (GitDiffHunk, GitFileDiff) async -> Void
    let openFullDiff: @MainActor () -> Void
    let showCommitInHistory: @MainActor (GitBlameLine) -> Void
    let openBlameCanvas: @MainActor () -> Void
    let isBusy: @MainActor () -> Bool

    init(
        workingTreeDiffProvider: @escaping @MainActor () async -> GitFileDiff?,
        stageHunk: @escaping @MainActor (GitDiffHunk, GitFileDiff) async -> Void,
        openFullDiff: @escaping @MainActor () -> Void,
        showCommitInHistory: @escaping @MainActor (GitBlameLine) -> Void,
        openBlameCanvas: @escaping @MainActor () -> Void,
        isBusy: @escaping @MainActor () -> Bool
    ) {
        self.workingTreeDiffProvider = workingTreeDiffProvider
        self.stageHunk = stageHunk
        self.openFullDiff = openFullDiff
        self.showCommitInHistory = showCommitInHistory
        self.openBlameCanvas = openBlameCanvas
        self.isBusy = isBusy
    }
}

struct CodeEditorView: NSViewRepresentable {
    let document: EditorDocument
    let isVisible: Bool
    let theme: RafuTheme
    let findState: DocumentFindState?
    let requestFind: (@MainActor () -> Void)?
    let gitLineChangesProvider: (@MainActor () async -> GitGutterLineChanges?)?
    /// Invoked after a successful save so the workspace can refresh Git state
    /// (sidebar badges, Source Control panel). Rafu's FSEvents watcher ignores
    /// its own writes, so a self-save is otherwise invisible to Git refresh.
    let requestGitRefresh: (@MainActor () -> Void)?
    let dropForwarding: EditorDropForwarding?
    let navigate: (@MainActor (NavigationTargetKind) -> Void)?
    let hover: (@MainActor (Int) async -> EditorHoverInfo?)?
    /// GX1: whether the inline-blame ghost annotation is on for this window.
    let inlineBlameEnabled: Bool
    /// GX1: resolves (or returns cached) blame for the active document.
    let inlineBlameProvider: (@MainActor () async -> GitBlame?)?
    /// Issue #15: whether the full-file blame decoration is on for this
    /// window — every line, not just the caret's.
    let fileBlameAnnotationsEnabled: Bool
    /// Issue #15: resolves (or returns cached) blame for the active
    /// document. Same signature as `inlineBlameProvider` — both providers
    /// typically forward to `WorkspaceSession`'s shared blame plumbing.
    let fileBlameAnnotationsProvider: (@MainActor () async -> GitBlame?)?
    /// AI tab-completion mode for this window (explicit opt-in toggle).
    let aiCompletionEnabled: Bool
    /// Resolves a completion for (prefix, suffix) around the caret.
    let aiCompletionProvider: (@MainActor (String, String) async -> String?)?
    /// GX2: hunk-peek and blame-hover wiring. `nil` disables both.
    let gitPeekActions: GitPeekActions?

    init(
        document: EditorDocument,
        isVisible: Bool = true,
        theme: RafuTheme,
        findState: DocumentFindState? = nil,
        requestFind: (@MainActor () -> Void)? = nil,
        gitLineChangesProvider: (@MainActor () async -> GitGutterLineChanges?)? = nil,
        requestGitRefresh: (@MainActor () -> Void)? = nil,
        dropForwarding: EditorDropForwarding? = nil,
        navigate: (@MainActor (NavigationTargetKind) -> Void)? = nil,
        hover: (@MainActor (Int) async -> EditorHoverInfo?)? = nil,
        inlineBlameEnabled: Bool = false,
        inlineBlameProvider: (@MainActor () async -> GitBlame?)? = nil,
        fileBlameAnnotationsEnabled: Bool = false,
        fileBlameAnnotationsProvider: (@MainActor () async -> GitBlame?)? = nil,
        aiCompletionEnabled: Bool = false,
        aiCompletionProvider: (@MainActor (String, String) async -> String?)? = nil,
        gitPeekActions: GitPeekActions? = nil
    ) {
        self.document = document
        self.isVisible = isVisible
        self.theme = theme
        self.findState = findState
        self.requestFind = requestFind
        self.gitLineChangesProvider = gitLineChangesProvider
        self.requestGitRefresh = requestGitRefresh
        self.dropForwarding = dropForwarding
        self.navigate = navigate
        self.hover = hover
        self.inlineBlameEnabled = inlineBlameEnabled
        self.inlineBlameProvider = inlineBlameProvider
        self.fileBlameAnnotationsEnabled = fileBlameAnnotationsEnabled
        self.fileBlameAnnotationsProvider = fileBlameAnnotationsProvider
        self.aiCompletionEnabled = aiCompletionEnabled
        self.aiCompletionProvider = aiCompletionProvider
        self.gitPeekActions = gitPeekActions
    }

    func makeCoordinator() -> Coordinator {
        if let resources = document.editorResources { return resources.coordinator }
        let coordinator = Coordinator(document: document, theme: theme, findState: findState)
        let scrollView = makeEditorScrollView(coordinator: coordinator)
        document.editorResources = EditorResources(scrollView: scrollView, coordinator: coordinator)
        return coordinator
    }

    func makeNSView(context: Context) -> EditorMountHostView {
        makeHost(coordinator: context.coordinator)
    }

    /// Each SwiftUI mount gets a fresh host; only the document's AppKit editor moves.
    func makeHost(coordinator: Coordinator) -> EditorMountHostView {
        let host = EditorMountHostView()
        guard let resources = document.editorResources, resources.coordinator === coordinator else {
            return host
        }
        resources.attach(to: host, isVisible: isVisible)
        return host
    }

    private func makeEditorScrollView(coordinator: Coordinator) -> NSScrollView {
        let interval = EditorResources.signposter.beginInterval("EditorCreate")
        defer { EditorResources.signposter.endInterval("EditorCreate", interval) }
        let scrollView = EditorDropForwardingScrollView()
        scrollView.dropForwarding = dropForwarding
        // Themed before the `has…Scroller` flags, so the scroll view adopts
        // them instead of creating stock scrollers whose legacy track would
        // paint a grey band down the card's edge.
        EditorThemedScroller.install(in: scrollView)
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor(rafuHex: theme.editor.background)

        let textView = RafuTextView.makeTextKit1()
        textView.autoresizingMask = [.width]
        textView.isRichText = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.allowsUndo = true
        textView.usesFindPanel = true
        textView.isIncrementalSearchingEnabled = true
        textView.textContainerInset = NSSize(width: 16, height: 14)
        textView.font = theme.resolvedEditorFont()
        textView.selectedTextAttributes = [
            .backgroundColor: NSColor(rafuHex: theme.editor.selectionBackground)
        ]
        textView.delegate = coordinator
        textView.navigateAction = navigate
        textView.hoverAction = hover
        textView.hoverTheme = theme
        textView.findAction = requestFind
        scrollView.documentView = textView
        coordinator.applyEditorColors(theme, to: textView, scrollView: scrollView)

        let gutter = EditorGutterRulerView(
            scrollView: scrollView,
            textView: textView,
            style: EditorGutterStyle(theme: theme)
        )
        scrollView.verticalRulerView = gutter
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        coordinator.textView = textView
        coordinator.gutterRuler = gutter
        coordinator.gitLineChangesProvider = gitLineChangesProvider
        coordinator.requestGitRefresh = requestGitRefresh
        coordinator.inlineBlameEnabled = inlineBlameEnabled
        coordinator.inlineBlameProvider = inlineBlameProvider
        coordinator.fileBlameAnnotationsEnabled = fileBlameAnnotationsEnabled
        coordinator.fileBlameProvider = fileBlameAnnotationsProvider
        coordinator.aiCompletionEnabled = aiCompletionEnabled
        coordinator.aiCompletionProvider = aiCompletionProvider
        coordinator.gitPeekActions = gitPeekActions
        gutter.peekAction = { [weak coordinator = coordinator] line in
            coordinator?.presentHunkPeek(atLine: line)
        }
        textView.blameHoverAction = { [weak coordinator = coordinator] in
            coordinator?.presentBlameHover()
        }
        textView.markdownImageEligibility = { [weak coordinator = coordinator] in
            coordinator?.acceptsMarkdownImages ?? false
        }
        textView.markdownImageAction = { [weak coordinator = coordinator] sources, range in
            coordinator?.insertMarkdownImages(sources, replacing: range)
        }
        coordinator.installSyntaxPipeline(for: textView)
        textView.textStorage?.delegate = coordinator
        coordinator.installFindController(for: textView)
        coordinator.applyThemeDecorations()
        coordinator.load()
        document.saveAction = { [weak coordinator = coordinator] in coordinator?.save() }
        document.textSnapshotProvider = { [weak textView] in textView?.string ?? "" }
        document.selectionProvider = { [weak textView] in
            textView?.selectedRange() ?? NSRange(location: 0, length: 0)
        }
        document.peekChangeAtCaretAction = { [weak coordinator = coordinator] in
            coordinator?.presentHunkPeekAtCaretLine()
        }
        document.toggleCommentAction = { [weak coordinator = coordinator] in
            coordinator?.toggleLineComment()
        }
        document.selectNextOccurrenceAction = { [weak textView] in
            textView?.selectNextOccurrence()
        }
        document.selectAllOccurrencesAction = { [weak textView] in
            textView?.selectAllOccurrences()
        }
        document.addCaretAboveAction = { [weak textView] in
            textView?.addCaret(direction: .above)
        }
        document.addCaretBelowAction = { [weak textView] in
            textView?.addCaret(direction: .below)
        }
        document.moveLineUpAction = { [weak textView] in
            textView?.moveSelectedLines(.above)
        }
        document.moveLineDownAction = { [weak textView] in
            textView?.moveSelectedLines(.below)
        }
        document.duplicateLineUpAction = { [weak textView] in
            textView?.duplicateSelectedLines(.above)
        }
        document.duplicateLineDownAction = { [weak textView] in
            textView?.duplicateSelectedLines(.below)
        }
        document.deleteLineAction = { [weak textView] in
            textView?.deleteSelectedLines()
        }
        return scrollView
    }

    func updateNSView(_ host: EditorMountHostView, context: Context) {
        let coordinator = context.coordinator
        guard let resources = document.editorResources,
            resources.coordinator === coordinator, resources.activeHost === host
        else { return }
        let scrollView = resources.scrollView
        host.setEditorVisible(isVisible)
        (scrollView as? EditorDropForwardingScrollView)?.dropForwarding = dropForwarding
        coordinator.theme = theme
        coordinator.backgroundAlpha = context.environment.rafuWindowSurface.contentOpacity
        coordinator.gitLineChangesProvider = gitLineChangesProvider
        coordinator.requestGitRefresh = requestGitRefresh
        coordinator.gitPeekActions = gitPeekActions
        coordinator.applyFont(in: scrollView)
        coordinator.updateSyntaxPipeline()
        coordinator.updateFindState(findState)
        coordinator.applyThemeDecorations()
        coordinator.reloadIfNeeded()
        coordinator.syncGuardSuppression()
        coordinator.updateInlineBlame(
            enabled: inlineBlameEnabled, provider: inlineBlameProvider)
        coordinator.updateFileBlameAnnotations(
            enabled: fileBlameAnnotationsEnabled, provider: fileBlameAnnotationsProvider)
        coordinator.updateAICompletion(
            enabled: aiCompletionEnabled, provider: aiCompletionProvider)
        guard let textView = scrollView.documentView as? RafuTextView else { return }
        coordinator.applyEditorColors(theme, to: textView, scrollView: scrollView)
        textView.refreshMultiCaretOverlay()
        textView.navigateAction = navigate
        textView.hoverAction = hover
        textView.hoverTheme = theme
        textView.findAction = requestFind
    }

    static func dismantleNSView(_ host: EditorMountHostView, coordinator: Coordinator) {
        // A late callback for an old host must never detach the new host.
        guard let resources = host.resources, resources.coordinator === coordinator,
            resources.activeHost === host
        else { return }
        resources.detach(from: host)
    }

    /// Document-scoped TextKit resources. This is not SwiftUI-observed state.
    @MainActor
    final class EditorResources {
        let scrollView: NSScrollView
        let coordinator: Coordinator
        private(set) weak var activeHost: EditorMountHostView?
        private var isReleased = false
        private weak var pendingFocusWindow: NSWindow?
        fileprivate static let signposter = OSSignposter(
            subsystem: "dev.vatsalsaglani.rafu", category: "EditorLifetime")

        init(scrollView: NSScrollView, coordinator: Coordinator) {
            self.scrollView = scrollView
            self.coordinator = coordinator
            Self.signposter.emitEvent("EditorCreated")
        }

        isolated deinit {
            coordinator.releaseResources()
            Self.signposter.emitEvent("EditorReleased")
        }

        func attach(to host: EditorMountHostView, isVisible: Bool) {
            guard !isReleased else { return }
            let interval = Self.signposter.beginInterval("EditorMount")
            defer { Self.signposter.endInterval("EditorMount", interval) }
            let textView = coordinator.textView
            let focusWindow = scrollView.window ?? pendingFocusWindow
            let hadFocus = pendingFocusWindow != nil || focusWindow?.firstResponder === textView
            pendingFocusWindow = nil
            activeHost?.resources = nil
            scrollView.removeFromSuperview()
            activeHost = host
            host.resources = self
            host.addSubview(scrollView)
            scrollView.autoresizingMask = [.width, .height]
            scrollView.frame = host.bounds
            host.setEditorVisible(isVisible)
            if hadFocus, let focusWindow {
                host.restoreFocus(in: focusWindow)
            }
        }

        func detach(from host: EditorMountHostView) {
            guard activeHost === host else { return }
            Self.signposter.emitEvent("EditorUnmounted")
            if let window = scrollView.window, window.firstResponder === coordinator.textView {
                pendingFocusWindow = window
            }
            host.setEditorVisible(false)
            scrollView.removeFromSuperview()
            host.resources = nil
            activeHost = nil
            // Drop callbacks contain group-local state. They must not outlive a host.
            (scrollView as? EditorDropForwardingScrollView)?.dropForwarding = nil
        }

        func release() {
            guard !isReleased else { return }
            isReleased = true
            coordinator.captureViewState(from: scrollView)
            if let activeHost { detach(from: activeHost) }
            coordinator.releaseResources()
        }
    }

    /// Decides whether a tab click may move keyboard focus into the newly
    /// visible editor. Focus moves only when nothing owns it (no responder,
    /// the window itself, or a hidden view) or when another editor text view
    /// owns it. A terminal, a text field, the palette's field editor, or a
    /// sheet keeps focus.
    @MainActor
    enum EditorClickFocusPolicy {
        static func allowsTakingFocus(in window: NSWindow, for textView: NSTextView) -> Bool {
            guard window.attachedSheet == nil else { return false }
            guard let responder = window.firstResponder, responder !== window else { return true }
            if responder === textView { return false }
            if responder is RafuTextView { return true }
            if let view = responder as? NSView, view.isHiddenOrHasHiddenAncestor { return true }
            return false
        }
    }

    @MainActor
    final class EditorMountHostView: NSView {
        fileprivate var resources: EditorResources?
        private(set) var isEditorVisible = false
        private weak var focusWindow: NSWindow?

        func setEditorVisible(_ visible: Bool) {
            let changed = isEditorVisible != visible
            isEditorVisible = visible
            if !visible {
                resources?.coordinator.textView?.dismissHover()
                resources?.coordinator.textView?.closePeekPopover()
            }
            if !visible, let window,
                let responder = window.firstResponder as? NSView,
                responder === self || responder.isDescendant(of: self)
            {
                window.makeFirstResponder(nil)
            }
            if !visible {
                wantsClickFocus = false
            } else if resources?.coordinator.document?.consumeFocusEditorOnShow() == true {
                wantsClickFocus = true
            }
            resources?.scrollView.isHidden = !visible
            if changed { updateCaretVisibility(in: resources?.scrollView) }
            takeClickFocusIfPossible()
        }

        /// A click on this document's tab asked for focus. The host may not
        /// be in a window yet (first mount), so the request waits for
        /// `viewDidMoveToWindow`.
        private var wantsClickFocus = false

        private func takeClickFocusIfPossible() {
            guard wantsClickFocus, isEditorVisible, let window,
                let textView = resources?.coordinator.textView
            else { return }
            wantsClickFocus = false
            guard EditorClickFocusPolicy.allowsTakingFocus(in: window, for: textView) else {
                return
            }
            window.makeFirstResponder(textView)
        }

        private func updateCaretVisibility(in view: NSView?) {
            guard let view else { return }
            (view as? MultiCaretOverlayView)?.updateVisibility()
            for child in view.subviews { updateCaretVisibility(in: child) }
        }

        fileprivate func restoreFocus(in window: NSWindow) {
            focusWindow = window
            restoreFocusIfAttached()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            restoreFocusIfAttached()
            takeClickFocusIfPossible()
        }

        private func restoreFocusIfAttached() {
            guard let window, window === focusWindow,
                let textView = resources?.coordinator.textView, isEditorVisible
            else { return }
            focusWindow = nil
            window.makeFirstResponder(textView)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextStorageDelegate, NSTextViewDelegate {
        /// Cap on retained undo groups per editor. Bounds the memory a single
        /// long-lived buffer's undo stack can consume without meaningfully
        /// limiting interactive undo.
        static let undoLevelCap = 200

        private(set) weak var document: EditorDocument?
        var theme: RafuTheme
        /// The font in the text view. A SwiftUI update compares it.
        private var appliedFont: NSFont
        /// The frosted deck's content opacity (1 when opaque), read from the
        /// environment in `updateNSView`. Only the editor's base takes it.
        var backgroundAlpha: Double = 1
        weak var textView: RafuTextView?
        weak var gutterRuler: EditorGutterRulerView?
        var loadTask: Task<Void, Never>?
        var gitMarkersTask: Task<Void, Never>?
        private(set) var saveTask: Task<Void, Never>?
        var gitLineChangesProvider: (@MainActor () async -> GitGutterLineChanges?)?
        var requestGitRefresh: (@MainActor () -> Void)?
        var inlineBlameEnabled = false
        var inlineBlameProvider: (@MainActor () async -> GitBlame?)?
        var aiCompletionEnabled = false
        var aiCompletionProvider: (@MainActor (String, String) async -> String?)?
        private var aiCompletionTask: Task<Void, Never>?
        /// Caret captured when the pending/shown completion was scheduled;
        /// any selection change away from it clears the ghost.
        private var aiCompletionCaret: Int?
        /// Bumped on every text change so a stale completion reply can never
        /// install a ghost over newer text (document.revision only changes
        /// on save/reload, so it cannot serve this purpose).
        private var editGeneration = 0
        private static let aiCompletionDebounce = Duration.milliseconds(500)
        var gitPeekActions: GitPeekActions?
        /// The in-flight (or debouncing) GX1 blame lookup for the caret's
        /// current line. Cancelled and replaced whenever the caret line
        /// changes; NEVER started while `document.isDirty` — see
        /// `scheduleInlineBlame()`'s doc comment for the typing-path proof.
        private var inlineBlameTask: Task<Void, Never>?
        /// The 1-based line number the currently shown/pending inline-blame
        /// annotation targets, or `nil` when none is scheduled/shown.
        /// Compared on every selection change so an unchanged caret line
        /// never restarts the debounce, and a changed line clears the stale
        /// annotation immediately (synchronously, before any async work).
        private var inlineBlameLine: Int?
        /// The most recently fetched `GitBlameLine` for `inlineBlameLine`,
        /// read synchronously by `presentBlameHover()` — hovering the ghost
        /// annotation never re-fetches blame.
        private var cachedInlineBlameLine: GitBlameLine?
        private static let inlineBlameDebounce = Duration.milliseconds(300)
        /// Issue #15: whether the full-file blame decoration is on for this
        /// window, and its provider — set from `makeNSView`/`updateNSView`
        /// exactly like `inlineBlameEnabled`/`inlineBlameProvider`.
        var fileBlameAnnotationsEnabled = false
        var fileBlameProvider: (@MainActor () async -> GitBlame?)?
        /// The in-flight (or debouncing) full-file blame lookup. Cancelled
        /// and replaced by every `scheduleFileBlameAnnotations()` call;
        /// NEVER started while `document.isDirty`.
        private var fileBlameTask: Task<Void, Never>?
        private static let fileBlameDebounce = Duration.milliseconds(300)
        private(set) var findState: DocumentFindState?
        private var findController: NSTextViewFindController?
        private var syntaxPipeline: NeonSyntaxHighlightingPipeline?
        private var isLoading = true
        private var canSave = true
        /// Cached mirror of `document.suppressesSyntax`, compared by
        /// `syncGuardSuppression()` to detect a banner override.
        private var appliedSuppression = false
        private var loadedRevision: Int?
        private let fileService = WorkspaceFileService()
        private var markdownImageTask: Task<Void, Never>?

        /// Capped undo manager vended to the text view via
        /// `undoManager(for:)`. Lazily built so its `levelsOfUndo` cap is set
        /// once and shared for this editor's lifetime.
        private lazy var cappedUndoManager: UndoManager = {
            let manager = UndoManager()
            manager.levelsOfUndo = Self.undoLevelCap
            return manager
        }()

        init(document: EditorDocument, theme: RafuTheme, findState: DocumentFindState?) {
            self.document = document
            self.theme = theme
            appliedFont = theme.resolvedEditorFont()
            self.findState = findState
        }

        /// Supplies the capped undo manager so the buffer's undo stack cannot
        /// grow without bound. Named action support (`⌘Z` labels, the ⌘/
        /// comment action name) works unchanged through this manager.
        func undoManager(for view: NSTextView) -> UndoManager? {
            cappedUndoManager
        }

        private var resourcesReleased = false

        func releaseResources() {
            guard !resourcesReleased else { return }
            resourcesReleased = true
            loadTask?.cancel()
            gitMarkersTask?.cancel()
            clearInlineBlame()
            clearFileBlameAnnotations()
            clearAICompletion()
            tearDownSyntaxPipeline()
            textView?.textStorage?.delegate = nil
            textView?.delegate = nil
            uninstallFindController()
            textView?.dismissHover()
            textView?.closePeekPopover()
            textView?.navigateAction = nil
            textView?.hoverAction = nil
            textView?.hoverTheme = nil
            textView?.findAction = nil
            textView?.blameHoverAction = nil
            textView?.markdownImageAction = nil
            textView?.markdownImageEligibility = nil
            markdownImageTask?.cancel()
            gutterRuler?.peekAction = nil
            guard let document, document.editorResources?.coordinator === self else { return }
            document.saveAction = nil
            document.textSnapshotProvider = nil
            document.selectionProvider = nil
            document.peekChangeAtCaretAction = nil
            document.toggleCommentAction = nil
            document.selectNextOccurrenceAction = nil
            document.selectAllOccurrencesAction = nil
            document.addCaretAboveAction = nil
            document.addCaretBelowAction = nil
            document.moveLineUpAction = nil
            document.moveLineDownAction = nil
            document.duplicateLineUpAction = nil
            document.duplicateLineDownAction = nil
            document.deleteLineAction = nil
        }

        func load() {
            guard let document else { return }
            loadTask?.cancel()
            let requestedRevision = document.revision
            loadedRevision = requestedRevision
            isLoading = true
            loadTask = Task(name: "Load \(document.displayName)") { [weak self] in
                guard let self else { return }
                do {
                    // Compatibility for a one-shot seed supplied before the
                    // first editor is made. Structural moves reuse this editor
                    // and never enter load().
                    let seededDirtyText = document.pendingDirtyText
                    let text: String
                    if let seededDirtyText {
                        text = seededDirtyText
                    } else if document.isUntitled {
                        // No backing file to read yet (issue #6) — starts
                        // blank until `WorkspaceSession.saveUntitledDocument`
                        // gives it a real location.
                        text = ""
                    } else {
                        text = try await fileService.readText(at: document.url)
                    }
                    try Task.checkCancellation()
                    // Computed once per load, off-main; never re-evaluated
                    // per keystroke. Only an explicit banner override or the
                    // next load changes guard state afterward. Runs on the
                    // seeded dirty text too, so guard mode still reflects
                    // what's actually in the buffer.
                    let decision = await DocumentGuardPolicy.decide(for: text)
                    try Task.checkCancellation()
                    guard !resourcesReleased, document.revision == requestedRevision else { return }
                    textView?.string = text
                    gutterRuler?.invalidateLineIndex()
                    document.applyGuardDecision(decision)
                    highlight()
                    textView?.undoManager?.removeAllActions()
                    restoreViewState()
                    recordDiskModificationDate()
                    if seededDirtyText != nil {
                        // Keep the document dirty (its content still differs
                        // from disk) and clear the hand-off immediately so it
                        // can never leak into a later, unrelated load.
                        document.isDirty = true
                        document.pendingDirtyText = nil
                    }
                    isLoading = false
                    findState?.refresh()
                    refreshSelectionDecorations()
                    refreshGitMarkers()
                    scheduleInlineBlame()
                    scheduleFileBlameAnnotations()
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, !resourcesReleased,
                        document.revision == requestedRevision
                    else { return }
                    textView?.string = "Unable to open this file.\n\n\(error.localizedDescription)"
                    textView?.isEditable = false
                    canSave = false
                    isLoading = false
                }
            }
        }

        /// Records the current selection and vertical scroll fraction on the
        /// document so a later reload can restore them. Called before
        /// hibernation releases the document's editor resources.
        func captureViewState(from scrollView: NSScrollView) {
            guard let document else { return }
            guard let textView else { return }
            if textView.hasMultipleCarets {
                document.captureViewState(
                    selection: textView.primaryCaretRange,
                    scrollFraction: Self.scrollFraction(of: scrollView)
                )
                return
            }
            document.captureViewState(
                selection: textView.selectedRange(),
                scrollFraction: Self.scrollFraction(of: scrollView)
            )
        }

        /// Vertical scroll position as a [0, 1] fraction of the scrollable
        /// range: `visibleOrigin.y / max(1, contentHeight - visibleHeight)`.
        private static func scrollFraction(of scrollView: NSScrollView) -> CGFloat {
            let visible = scrollView.documentVisibleRect
            let contentHeight = scrollView.documentView?.bounds.height ?? 0
            let denominator = max(1, contentHeight - visible.height)
            return min(max(visible.origin.y / denominator, 0), 1)
        }

        /// Reapplies the document's saved selection (clamped to the reloaded
        /// text) and scroll fraction after `load()` replaces the buffer, then
        /// clears them so a later external reload does not resurrect a stale
        /// position. Fixes the cursor/scroll reset on a hibernation remount.
        private func restoreViewState() {
            guard let document else { return }
            guard let textView else { return }
            let selection = document.restoredSelection
            let scrollFraction = document.restoredScrollFraction
            document.captureViewState(selection: nil, scrollFraction: nil)

            let textLength = (textView.string as NSString).length
            if let clamped = EditorDocument.clampSelection(selection, textLength: textLength) {
                textView.setSelectedRange(clamped)
                textView.scrollRangeToVisible(clamped)
            }
            if let scrollFraction, let scrollView = textView.enclosingScrollView {
                applyScrollFraction(scrollFraction, in: scrollView)
            }
        }

        private func applyScrollFraction(_ fraction: CGFloat, in scrollView: NSScrollView) {
            guard let documentView = scrollView.documentView else { return }
            let contentHeight = documentView.bounds.height
            let visibleHeight = scrollView.contentView.bounds.height
            let maxOffset = max(0, contentHeight - visibleHeight)
            let y = min(max(fraction, 0), 1) * maxOffset
            documentView.scroll(NSPoint(x: 0, y: y))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        func textDidChange(_ notification: Notification) {
            guard let document else { return }
            guard !isLoading else { return }
            document.isDirty = true
            // The full-file blame decoration goes stale the instant the
            // buffer diverges from what was blamed — unlike GX1's
            // caret-line ghost, nothing else re-checks `document.isDirty`
            // for this decoration until the caret moves, so it clears
            // synchronously here rather than through a selection-change path.
            clearFileBlameAnnotations()
            findState?.refresh()
            editGeneration += 1
            scheduleAICompletion()
        }

        func highlight() {
            // `syncGuardSuppression` only repaints attributes, which cannot
            // move the selection, so the capture/restore this used to do was
            // redundant — and reassigning `selectedRanges` fired a spurious
            // `textViewDidChangeSelection` on the typing path.
            syncGuardSuppression(forceRepaint: true)
        }

        /// The theme colors last pushed into AppKit, keyed by their resolved
        /// hex so an unchanged theme is a no-op.
        private var appliedEditorColors: EditorColorSet?

        /// Assigns the editor's theme colors ONLY when they actually change,
        /// and reports whether it did.
        ///
        /// `-[NSTextView setTextColor:]` routes through
        /// `_addToTypingAttributes:` → `setTypingAttributes:` →
        /// `updateFontPanel`, which enumerates attributes over
        /// `rangeForUserCharacterAttributeChange`. Assigning it on every
        /// SwiftUI update — i.e. on every keystroke, since `textDidChange`
        /// marks the document dirty and refreshes find state — put that whole
        /// round trip on the typing path, which AGENTS budgets to one display
        /// frame at p95. It was also the trigger in a user crash report
        /// (`select-multi-words-and-update-error.txt`), where that enumeration
        /// raised an `NSRangeException` from
        /// `-[NSTextStorage ensureAttributesAreFixedInRange:]`. Guarding the
        /// assignment keeps AppKit's text state untouched unless the theme
        /// really changed.
        @discardableResult
        func applyEditorColors(
            _ theme: RafuTheme,
            to textView: RafuTextView,
            scrollView: NSScrollView
        ) -> Bool {
            let colors = EditorColorSet(theme: theme, backgroundAlpha: backgroundAlpha)
            guard appliedEditorColors != colors else { return false }
            appliedEditorColors = colors
            let background = colors.scrollBackground
            scrollView.backgroundColor = background
            EditorThemedScroller.apply(
                to: scrollView, background: background, isDark: colors.isDark)
            textView.backgroundColor = colors.textBackground
            textView.textColor = NSColor(rafuHex: colors.foreground)
            textView.insertionPointColor = NSColor(rafuHex: colors.cursor)
            return true
        }

        /// Single chokepoint for guard-mode suppression. Reads
        /// `document.suppressesSyntax`; when it differs from the cached
        /// value (or `forceRepaint` is set, as at load), flips
        /// `syntaxPipeline.isSuppressed` and repaints: base style only when
        /// suppression turns on, base style plus a full re-tokenize when it
        /// turns off (the banner's "Enable Highlighting" override) or when
        /// forced (a fresh load's new content). Called from the end of
        /// `load()` via `highlight()` and from `updateNSView`, so an
        /// override made through `EditorDocumentView`'s banner button is
        /// picked up on the next SwiftUI update pass.
        func syncGuardSuppression(forceRepaint: Bool = false) {
            guard let document else { return }
            let suppressed = document.suppressesSyntax
            guard forceRepaint || suppressed != appliedSuppression else { return }
            appliedSuppression = suppressed
            syntaxPipeline?.isSuppressed = suppressed
            syntaxPipeline?.applyBaseStyleAndInvalidate()
        }

        func save() {
            guard let document else { return }
            guard !isLoading, !resourcesReleased, canSave, let text = textView?.string else {
                return
            }
            let savedGeneration = editGeneration
            let url = document.url
            let fileService = fileService
            saveTask = Task(name: "Save \(document.displayName)") {
                do {
                    try await fileService.writeText(text, to: url)
                    document.isDirty = editGeneration != savedGeneration
                    document.revision += 1
                    loadedRevision = document.revision
                    recordDiskModificationDate()
                    refreshGitMarkers()
                    scheduleInlineBlame()
                    scheduleFileBlameAnnotations()
                    requestGitRefresh?()
                } catch {
                    document.errorMessage = error.localizedDescription
                }
            }
        }

        func reloadIfNeeded() {
            guard let document else { return }
            guard !document.isDirty, loadedRevision != document.revision else { return }
            load()
        }

        /// Records the file's on-disk modification date after a successful
        /// load or save so the workspace watcher can tell external edits
        /// apart from Rafu's own writes.
        private func recordDiskModificationDate() {
            guard let document else { return }
            document.knownDiskModificationDate =
                (try? FileManager.default.attributesOfItem(atPath: document.url.path))?[
                    .modificationDate] as? Date
        }

        func installSyntaxPipeline(for textView: NSTextView) {
            guard let document else { return }
            syntaxPipeline = NeonSyntaxHighlightingPipeline(
                textView: textView,
                theme: theme,
                fileExtension: document.url.pathExtension.lowercased(),
                fileName: document.url.lastPathComponent,
                grammarRegistry: .shared
            )
        }

        /// Cancels the grammar actor bring-up, any in-flight reparse, and
        /// releases the parser/tree. Called only when document resources
        /// are released; moving a SwiftUI host keeps the same parser.
        func tearDownSyntaxPipeline() {
            syntaxPipeline?.tearDown()
            syntaxPipeline = nil
        }

        /// Applies a new text size at once. The line at the top, the selection
        /// and the undo steps stay: only attributes change.
        func applyFont(in scrollView: NSScrollView) {
            let font = theme.resolvedEditorFont()
            guard let textView, font != appliedFont else { return }
            appliedFont = font
            let anchor = EditorTopLine(of: textView, in: scrollView)
            textView.font = font
            // The new base style and the bold and italic fonts of the tokens.
            updateSyntaxPipeline()
            anchor?.restore(in: textView, scrollView)
        }

        func updateSyntaxPipeline() {
            guard let document else { return }
            syntaxPipeline?.update(
                theme: theme,
                fileExtension: document.url.pathExtension.lowercased(),
                fileName: document.url.lastPathComponent
            )
        }

        func installFindController(for textView: NSTextView) {
            let controller = NSTextViewFindController(textView: textView)
            controller.matchHighlightColor = theme.editorFindMatchBackgroundColor
            controller.activeMatchHighlightColor = theme.editorFindMatchActiveBackgroundColor
            findController = controller
            findState?.attach(controller)
        }

        func updateFindState(_ newState: DocumentFindState?) {
            guard findState !== newState else { return }
            if let findState, let findController {
                findState.detach(findController)
                findController.clearHighlights()
            }
            findState = newState
            if let newState, let findController {
                newState.attach(findController)
            }
        }

        func uninstallFindController() {
            if let findState, let findController {
                findState.detach(findController)
                findController.clearHighlights()
            }
            findController = nil
        }

        /// Pushes theme-derived decoration colors to the text view, gutter,
        /// and find controller. All targets no-op when values are unchanged.
        func applyThemeDecorations() {
            if let textView {
                textView.currentLineHighlightColor = theme.editorLineHighlightColor
                textView.indentGuideColor = theme.editorIndentGuideColor
                textView.bracketBorderColor = theme.editorMatchingBracketBorderColor
                textView.inlineBlameColor = theme.editorInlineBlameColor
                textView.fileBlameColor = theme.editorInlineBlameColor
                textView.inlineCompletionGhostColor = theme.editorInlineBlameColor
            }
            gutterRuler?.style = EditorGutterStyle(theme: theme, backgroundAlpha: backgroundAlpha)
            if let findController {
                let matchColor = theme.editorFindMatchBackgroundColor
                let activeColor = theme.editorFindMatchActiveBackgroundColor
                let changed =
                    findController.matchHighlightColor != matchColor
                    || findController.activeMatchHighlightColor != activeColor
                findController.matchHighlightColor = matchColor
                findController.activeMatchHighlightColor = activeColor
                if changed, findState?.isActive == true {
                    findState?.refresh()
                }
            }
        }

        // MARK: Markdown image paste and drop

        /// A saved Markdown document takes pasted and dropped images. An
        /// untitled document has no folder to store them in yet.
        var acceptsMarkdownImages: Bool {
            guard let document, !resourcesReleased, !isLoading else { return false }
            return document.isMarkdown && !document.isUntitled
        }

        /// Stores `sources` beside the document off the main actor, then
        /// inserts one image reference per stored file as one undoable edit.
        /// The insertion replaces `range` when the text has not changed since
        /// the paste or drop; otherwise it goes at the current selection.
        func insertMarkdownImages(_ sources: [MarkdownImageSource], replacing range: NSRange) {
            guard let document, !sources.isEmpty else { return }
            guard !document.isUntitled else {
                NSSound.beep()
                document.errorMessage = "Save the document before you add images to it."
                return
            }
            let documentURL = document.url
            let template = MarkdownImageFolder.storedTemplate()
            let writer = MarkdownImageAssetWriter()
            let generation = editGeneration
            // A second paste never cancels the first: its image may already
            // be on disk and still needs its link. Only teardown cancels.
            markdownImageTask = Task(name: "Store Markdown images") { [weak self] in
                var paths: [String] = []
                var failure: (any Error)?
                for source in sources {
                    do {
                        paths.append(
                            try await writer.store(
                                source, for: documentURL, folderTemplate: template))
                    } catch is CancellationError {
                        return
                    } catch {
                        failure = error
                    }
                }
                guard let self, !Task.isCancelled else { return }
                self.finishMarkdownImageInsertion(
                    paths: paths, failure: failure, documentURL: documentURL,
                    range: range, generation: generation)
            }
        }

        private func finishMarkdownImageInsertion(
            paths: [String], failure: (any Error)?, documentURL: URL,
            range: NSRange, generation: Int
        ) {
            guard let document, let textView, !resourcesReleased else { return }
            if !paths.isEmpty {
                if document.url == documentURL {
                    let target = generation == editGeneration ? range : textView.selectedRange()
                    textView.insertMarkdownImageReferences(paths, replacing: target)
                } else {
                    NSSound.beep()
                    document.errorMessage =
                        "The document moved while Rafu saved the image. The image is in the old folder; add its link by hand."
                    return
                }
            }
            if let failure {
                NSSound.beep()
                document.errorMessage = failure.localizedDescription
            }
        }

        /// Issue #5b: line-comment toggling (⌘/) for languages with a line
        /// token, falling back to block-comment toggling for a block-only
        /// language (e.g. CSS, HTML) instead of the prior no-op. Language is
        /// resolved from the same file-extension/file-name pair the syntax
        /// pipeline and `LineCommenter` already key off.
        func toggleLineComment() {
            guard let document else { return }
            guard let textView, textView.isEditable else { return }
            let syntax = CommentSyntaxTable.syntax(
                forExtension: document.url.pathExtension.lowercased(),
                fileName: document.url.lastPathComponent
            )
            if let prefix = syntax.line {
                toggleLineComment(prefix: prefix, in: textView)
            } else if let block = syntax.block {
                toggleBlockComment(delimiters: block, in: textView)
            }
        }

        private func toggleLineComment(prefix: String, in textView: RafuTextView) {
            let content = textView.string as NSString
            let selection = textView.selectedRange()
            let lineRange = content.lineRange(for: selection)
            let lines = content.substring(with: lineRange)
            let result = LineCommenter.toggle(lines: lines, prefix: prefix)
            guard result.replacement != lines,
                textView.shouldChangeText(in: lineRange, replacementString: result.replacement)
            else { return }
            textView.textStorage?.replaceCharacters(in: lineRange, with: result.replacement)
            textView.didChangeText()
            textView.undoManager?.setActionName(
                result.didComment ? "Comment Lines" : "Uncomment Lines")
            let newLength = (result.replacement as NSString).length
            if selection.length == 0 {
                let shifted = selection.location + newLength - lineRange.length
                let caret = min(max(shifted, lineRange.location), lineRange.location + newLength)
                textView.setSelectedRange(NSRange(location: caret, length: 0))
            } else {
                textView.setSelectedRange(NSRange(location: lineRange.location, length: newLength))
            }
        }

        /// Toggles block-comment delimiters around the selection, or (for an
        /// empty selection) around the current line's content, excluding its
        /// trailing newline so the delimiters never swallow the line break.
        private func toggleBlockComment(
            delimiters: BlockCommentDelimiters, in textView: RafuTextView
        ) {
            let content = textView.string as NSString
            let selection = textView.selectedRange()
            let targetRange: NSRange
            if selection.length == 0 {
                var lineRange = content.lineRange(for: selection)
                while lineRange.length > 0 {
                    let last = content.character(at: NSMaxRange(lineRange) - 1)
                    guard last == unichar(UInt8(ascii: "\n")) || last == unichar(UInt8(ascii: "\r"))
                    else { break }
                    lineRange.length -= 1
                }
                targetRange = lineRange
            } else {
                targetRange = selection
            }
            let original = content.substring(with: targetRange)
            let result = BlockCommenter.toggle(
                selection: original, open: delimiters.open, close: delimiters.close)
            guard result.replacement != original,
                textView.shouldChangeText(in: targetRange, replacementString: result.replacement)
            else { return }
            textView.textStorage?.replaceCharacters(in: targetRange, with: result.replacement)
            textView.didChangeText()
            textView.undoManager?.setActionName(
                result.didComment ? "Comment Selection" : "Uncomment Selection")
            let newLength = (result.replacement as NSString).length
            textView.setSelectedRange(NSRange(location: targetRange.location, length: newLength))
        }

        func refreshGitMarkers() {
            guard let document else { return }
            gitMarkersTask?.cancel()
            guard let gitLineChangesProvider else {
                gutterRuler?.gitMarkers = nil
                return
            }
            let requestedRevision = document.revision
            gitMarkersTask = Task(name: "Git gutter \(document.displayName)") { [weak self] in
                guard let self else { return }
                let changes = await gitLineChangesProvider()
                guard !Task.isCancelled, document.revision == requestedRevision else { return }
                gutterRuler?.gitMarkers = changes
            }
        }

        // MARK: - GX1 inline blame

        /// Flips inline blame on/off and re-wires the provider from
        /// `updateNSView`. A no-op when neither changed; toggling ON
        /// schedules a fresh lookup for the caret's current line, toggling
        /// OFF clears immediately.
        func updateInlineBlame(
            enabled: Bool, provider: (@MainActor () async -> GitBlame?)?
        ) {
            let wasEnabled = inlineBlameEnabled
            inlineBlameEnabled = enabled
            inlineBlameProvider = provider
            guard enabled != wasEnabled else { return }
            if enabled {
                scheduleInlineBlame()
            } else {
                clearInlineBlame()
            }
        }

        /// Schedules (or cancels) the GX1 ghost-text annotation for the
        /// caret's current line. Called from `textViewDidChangeSelection`
        /// and after load/save.
        ///
        /// TYPING-PATH PROOF: while the user is typing, `document.isDirty`
        /// is `true` (set by `textDidChange`, which fires before AppKit's
        /// following selection-change notification for the same keystroke),
        /// so the very first guard below always short-circuits BEFORE the
        /// 300ms debounce is even scheduled — no `git blame` process is ever
        /// spawned between keystrokes. Only a caret move on a SAVED
        /// (non-dirty) buffer reaches the debounce.
        func scheduleInlineBlame() {
            guard let document else { return }
            guard inlineBlameEnabled, !document.isDirty, let textView, let inlineBlameProvider
            else {
                clearInlineBlame()
                return
            }
            let caret = textView.selectedRange().location
            let caretLine = gutterRuler?.lineNumber(forOffset: caret) ?? 1
            guard caretLine != inlineBlameLine else { return }
            inlineBlameLine = caretLine
            cachedInlineBlameLine = nil
            textView.inlineBlameAnnotation = nil
            inlineBlameTask?.cancel()
            let requestedRevision = document.revision
            inlineBlameTask = Task(name: "Inline blame \(document.displayName)") { [weak self] in
                try? await Task.sleep(for: Self.inlineBlameDebounce)
                if Task.isCancelled { return }
                // Re-check BEFORE calling the provider (not only after): a
                // keystroke resuming mid-debounce already flipped
                // `document.isDirty` synchronously (see `textDidChange`), so
                // this is the guard that keeps a typing burst from ever
                // reaching `WorkspaceSession.inlineBlame(for:)` — and the
                // process it would spawn — at all.
                guard let self, document.revision == requestedRevision,
                    self.inlineBlameLine == caretLine,
                    !document.isDirty
                else { return }
                guard let blame = await inlineBlameProvider() else { return }
                if Task.isCancelled { return }
                guard document.revision == requestedRevision,
                    self.inlineBlameLine == caretLine,
                    !document.isDirty
                else { return }
                guard let line = blame.lines.first(where: { $0.lineNumber == caretLine }) else {
                    self.textView?.inlineBlameAnnotation = nil
                    return
                }
                self.cachedInlineBlameLine = line
                let formatted = InlineBlameFormatter.format(line, referenceDate: Date())
                self.textView?.inlineBlameAnnotation = InlineBlameAnnotation(
                    lineNumber: caretLine, text: formatted)
            }
        }

        /// Cancels any pending/in-flight inline-blame lookup and clears the
        /// shown annotation. Called when inline blame is toggled off and
        /// from `dismantleNSView`.
        func clearInlineBlame() {
            inlineBlameTask?.cancel()
            inlineBlameTask = nil
            inlineBlameLine = nil
            cachedInlineBlameLine = nil
            textView?.inlineBlameAnnotation = nil
        }

        // MARK: - Issue #15: full-file blame

        /// Flips the full-file blame decoration on/off and re-wires the
        /// provider from `updateNSView`. A no-op when neither changed;
        /// toggling ON schedules a fresh whole-file lookup, toggling OFF
        /// clears immediately — mirrors `updateInlineBlame(enabled:provider:)`.
        func updateFileBlameAnnotations(
            enabled: Bool, provider: (@MainActor () async -> GitBlame?)?
        ) {
            let wasEnabled = fileBlameAnnotationsEnabled
            fileBlameAnnotationsEnabled = enabled
            fileBlameProvider = provider
            guard enabled != wasEnabled else { return }
            if enabled {
                scheduleFileBlameAnnotations()
            } else {
                clearFileBlameAnnotations()
            }
        }

        /// Schedules (or cancels) the full-file blame decoration covering
        /// EVERY line — committed and uncommitted alike (issue #15), unlike
        /// GX1's single caret-line ghost. Called after load/save and
        /// whenever the mode toggles on. Not re-triggered by caret movement
        /// (the annotation set does not depend on the caret), only by a
        /// buffer state change, so this never redoes work on a plain cursor
        /// move.
        ///
        /// TYPING-PATH PROOF: identical to `scheduleInlineBlame()`'s —
        /// `document.isDirty` guards both the immediate call here (edits
        /// clear the decoration synchronously via `textDidChange`, so this
        /// function's own dirty-buffer path is only reachable right after a
        /// load/save, never mid-typing) and the debounced continuation, so
        /// no `git blame` process is ever spawned between keystrokes.
        func scheduleFileBlameAnnotations() {
            guard let document else { return }
            guard fileBlameAnnotationsEnabled, !document.isDirty, textView != nil,
                let fileBlameProvider
            else {
                clearFileBlameAnnotations()
                return
            }
            fileBlameTask?.cancel()
            let requestedRevision = document.revision
            fileBlameTask = Task(name: "File blame \(document.displayName)") { [weak self] in
                try? await Task.sleep(for: Self.fileBlameDebounce)
                if Task.isCancelled { return }
                guard let self, document.revision == requestedRevision, !document.isDirty
                else { return }
                guard let blame = await fileBlameProvider() else {
                    self.textView?.fileBlameAnnotations = nil
                    return
                }
                if Task.isCancelled { return }
                guard document.revision == requestedRevision, !document.isDirty,
                    let currentText = self.textView?.string
                else { return }
                let annotations = InlineBlameFormatter.fileAnnotations(
                    for: blame.lines, in: currentText, referenceDate: Date())
                self.textView?.fileBlameAnnotations = annotations
            }
        }

        /// Cancels any pending/in-flight full-file blame lookup and clears
        /// the shown decoration. Called when the mode is toggled off, on
        /// every keystroke (via `textDidChange`), and from `dismantleNSView`.
        func clearFileBlameAnnotations() {
            fileBlameTask?.cancel()
            fileBlameTask = nil
            textView?.fileBlameAnnotations = nil
        }

        // MARK: - AI inline completion

        func updateAICompletion(
            enabled: Bool, provider: (@MainActor (String, String) async -> String?)?
        ) {
            let wasEnabled = aiCompletionEnabled
            aiCompletionEnabled = enabled
            aiCompletionProvider = provider
            if wasEnabled, !enabled { clearAICompletion() }
        }

        /// Schedules an AI tab-completion for the caret position after a
        /// typing pause. Unlike inline blame this deliberately RUNS on dirty
        /// buffers — completing unsaved text is the feature — but everything
        /// stays off the typing path: each keystroke only cancels the prior
        /// debounce task and clears the ghost; the provider is reached only
        /// after 500ms of quiet, and its reply is dropped unless the buffer
        /// revision and caret are still exactly where they were.
        func scheduleAICompletion() {
            guard let document else { return }
            guard aiCompletionEnabled, let textView, let aiCompletionProvider,
                !isLoading, !document.suppressesSyntax,
                !textView.hasMarkedText(), !textView.hasMultipleCarets,
                textView.selectedRange().length == 0
            else {
                clearAICompletion()
                return
            }
            aiCompletionTask?.cancel()
            textView.inlineCompletionGhost = nil
            let caret = textView.selectedRange().location
            aiCompletionCaret = caret
            let generation = editGeneration
            aiCompletionTask = Task(name: "AI completion \(document.displayName)") { [weak self] in
                try? await Task.sleep(for: Self.aiCompletionDebounce)
                if Task.isCancelled { return }
                guard let self, let textView = self.textView,
                    self.editGeneration == generation,
                    self.aiCompletionCaret == caret,
                    !textView.hasMarkedText(), !textView.hasMultipleCarets
                else { return }
                let content = textView.string as NSString
                let boundedCaret = min(caret, content.length)
                let prefix = content.substring(to: boundedCaret)
                let suffix = content.substring(from: boundedCaret)
                guard let suggestion = await aiCompletionProvider(prefix, suffix) else { return }
                if Task.isCancelled { return }
                guard self.editGeneration == generation, self.aiCompletionCaret == caret,
                    textView.selectedRange().location == caret
                else { return }
                textView.inlineCompletionGhost = suggestion
            }
        }

        func clearAICompletion() {
            aiCompletionTask?.cancel()
            aiCompletionTask = nil
            aiCompletionCaret = nil
            textView?.inlineCompletionGhost = nil
        }

        // MARK: - GX2 hunk peek / blame hover

        /// Builds and presents the hunk-peek card for `line`, sliced from
        /// the working-tree diff via `HunkPeekSlice`. A no-op when there is
        /// no wiring, no matching hunk at `line`, or the underlying diff
        /// fetch declines (no repository / not a tracked change).
        func presentHunkPeek(atLine line: Int) {
            guard let gitPeekActions else { return }
            let capturedTheme = theme
            Task { [weak self] in
                guard let self else { return }
                guard let diff = await gitPeekActions.workingTreeDiffProvider() else { return }
                guard let slice = HunkPeekSlice.slice(diff, atLine: line) else { return }
                let card = GitHunkPeekCard(
                    hunk: slice.hunk,
                    rows: slice.rows,
                    isTruncated: slice.isTruncated,
                    theme: capturedTheme,
                    isBusy: gitPeekActions.isBusy(),
                    stageHunk: { [weak self] in
                        Task {
                            await gitPeekActions.stageHunk(slice.hunk, diff)
                            self?.textView?.closePeekPopover()
                        }
                    },
                    openFullDiff: { [weak self] in
                        gitPeekActions.openFullDiff()
                        self?.textView?.closePeekPopover()
                    }
                )
                let hostingController = NSHostingController(rootView: card.rafuTypeScope())
                hostingController.sizingOptions = [.preferredContentSize]
                self.textView?.presentPeekPopover(hostingController, atLine: line)
            }
        }

        /// The "Peek Change at Line" command's editor-side entry point:
        /// resolves the caret's current line and delegates to
        /// `presentHunkPeek(atLine:)`.
        func presentHunkPeekAtCaretLine() {
            guard let textView else { return }
            let caret = textView.selectedRange().location
            let line = gutterRuler?.lineNumber(forOffset: caret) ?? 1
            presentHunkPeek(atLine: line)
        }

        /// Builds and presents the blame-hover card from the cached blame
        /// line for the currently shown inline-blame annotation — hovering
        /// never re-fetches blame. A no-op when there is no cached line, no
        /// wiring, or no annotation currently shown.
        func presentBlameHover() {
            guard let gitPeekActions, let line = cachedInlineBlameLine, let textView,
                let annotationLine = textView.inlineBlameAnnotation?.lineNumber
            else { return }
            let capturedTheme = theme
            let card = GitBlameHoverCard(
                line: line,
                theme: capturedTheme,
                copySHA: {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(line.commitID, forType: .string)
                },
                showInHistory: { gitPeekActions.showCommitInHistory(line) },
                openBlameCanvas: { gitPeekActions.openBlameCanvas() }
            )
            let hostingController = NSHostingController(rootView: card.rafuTypeScope())
            hostingController.sizingOptions = [.preferredContentSize]
            textView.presentPeekPopover(hostingController, atLine: annotationLine)
        }

        private func refreshSelectionDecorations() {
            guard let textView else { return }
            let selection = textView.selectedRange()
            textView.matchedBracketRanges =
                selection.length == 0
                ? BracketMatcher.matchedRanges(
                    in: textView.string, caretLocation: selection.location) ?? []
                : []
            // Redraw the visible background (caret line moved) and the
            // gutter's active line number.
            textView.setNeedsDisplay(textView.visibleRect)
            gutterRuler?.needsDisplay = true
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !isLoading else { return }
            (notification.object as? RafuTextView)?.collapseCaretSetToNativeSelectionIfNeeded()
            refreshSelectionDecorations()
            scheduleInlineBlame()
            // A caret move away from the scheduled/shown completion position
            // invalidates the ghost (typing re-schedules via textDidChange,
            // which runs before this notification and updates the caret).
            if let pendingCaret = aiCompletionCaret,
                textView?.selectedRange().location != pendingCaret
            {
                clearAICompletion()
            }
        }

        func textView(
            _ textView: NSTextView,
            shouldChangeTextIn affectedCharRange: NSRange,
            replacementString: String?
        ) -> Bool {
            if let textView = textView as? RafuTextView,
                textView.isPerformingMultiCaretEdit
            {
                return true
            }
            // Auto-indent typed newlines only: a plain "\n" landing at the
            // caret with no marked text (IME) in play. Programmatic edits and
            // find-and-replace pass through untouched.
            guard replacementString == "\n",
                !textView.hasMarkedText(),
                affectedCharRange == textView.selectedRange()
            else { return true }
            let insertion = AutoIndenter.newlineInsertion(
                forCaretAt: affectedCharRange.location,
                in: textView.string,
                fileExtension: document?.url.pathExtension.lowercased() ?? ""
            )
            guard insertion != "\n" else { return true }
            textView.insertText(insertion, replacementRange: affectedCharRange)
            return false
        }

        nonisolated func textStorage(
            _ textStorage: NSTextStorage,
            didProcessEditing editedMask: NSTextStorageEditActions,
            range editedRange: NSRange,
            changeInLength delta: Int
        ) {
            MainActor.assumeIsolated {
                syntaxPipeline?.didProcessEditing(
                    editedMask: editedMask,
                    editedRange: editedRange,
                    changeInLength: delta
                )
                if editedMask.contains(.editedCharacters) {
                    // A text edit invalidates any shown hover tooltip (its
                    // anchored range and payload may no longer be valid) and
                    // any shown GX2 peek popover (its anchored line/hunk may
                    // have shifted).
                    textView?.dismissHover()
                    textView?.closePeekPopover()
                }
                if editedMask.contains(.editedCharacters), !isLoading {
                    document?.recordEditDelta(editedRange: editedRange, changeInLength: delta)
                }
            }
        }
    }
}
