import AppKit
import RafuCore
import SwiftUI
import UniformTypeIdentifiers

/// The SwiftUI half of the board's drop target. Over a visible board, the
/// board owns EVERY drag: files, Agent History rows, Terminals-panel
/// Terminal Group rows, and editor tabs. Type
/// priority is `rafuEnsembleDrag` > `rafuEditorDrag` > `fileURL`, and the
/// proposal is an explicit `.copy`. AppKit can route the same drag to
/// `CanvasScrollBridge` instead (see `CanvasBoardDropTarget`); both halves
/// share `CanvasFileDrop`, so a drop is handled once either way.
///
/// While the drag hovers (`validateDrop`, `dropEntered`, `dropUpdated`),
/// this delegate reads type presence only (`DropInfo.hasItemsConforming`)
/// and NEVER calls `DropInfo.itemProviders(for:)`. SwiftUI writes any drag
/// type that conforms to `public.data` with a file promise (Rafu's private
/// types now conform to `public.item` to avoid it, but a stale or external
/// drag can still carry one). Building item providers for it outside
/// `performDragOperation` makes `NSFilePromiseReceiver` raise
/// `NSInternalInconsistencyException`. AppKit catches it, cancels the
/// drag, and the unwind leaves the window's SwiftUI input dead: no tab,
/// row, or button reacts to a click again. Providers are decoded in
/// `performDrop` only. See `docs/references/swiftui-drop-hover-file-promise.md`.
struct CanvasFileDropDelegate: DropDelegate {
    let boardID: CanvasID
    let session: WorkspaceSession
    /// The board surface, in the same space as `DropInfo.location`. The edge
    /// bands of a dropped tab are measured against it.
    var surfaceSize: CGSize = .zero

    /// The board that owns the hover preview (`CanvasBoardState.dropPreview`).
    /// Both drop halves write the same value, so either half's end-of-drag
    /// hook clears what the other drew.
    private var board: CanvasBoardState? { session.canvas.boards[boardID] }

    func dropEntered(info: DropInfo) {
        let (valid, _) = updatePreview(info: info)
        EnsembleDropLogState.swiftUIProposal.reset()
        logHover("dropEntered", info: info, valid: valid, force: true)
    }

    func dropExited(info: DropInfo) {
        EnsembleDropLog.logExited(
            half: .swiftUI,
            fullScreen: EnsembleDropWindowState(EnsembleDropLogState.eventWindow()).fullScreen,
            buttons: NSEvent.pressedMouseButtons)
        board?.clearDropPreview()
        EnsembleDropLogState.swiftUI.reset()
        EnsembleDropLogState.swiftUIProposal.reset()
    }

    func validateDrop(info: DropInfo) -> Bool {
        let kind = hoverKind(info)
        let valid = accepts(kind, fileCount: kind == .files ? hoverFileCount() : 0)
        logHover("validateDrop", info: info, valid: valid, force: false)
        // SwiftUI sends no `dropExited` or `performDrop` for a drop it does
        // not validate, so a refused drop clears here.
        if !valid { board?.clearDropPreview() }
        return valid
    }

    /// A warn-tone preview refuses the drop: the cursor shows "not allowed"
    /// and `performDrop` never runs (`CanvasDropAcceptance`).
    func dropUpdated(info: DropInfo) -> DropProposal? {
        let (valid, preview) = updatePreview(info: info)
        let acceptance = CanvasDropAcceptance.resolve(valid: valid, preview: preview)
        logProposal(acceptance)
        switch acceptance {
        case .copy: return DropProposal(operation: .copy)
        case .cancel: return DropProposal(operation: .cancel)
        case .forbidden: return DropProposal(operation: .forbidden)
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        board?.clearDropPreview()
        // `performDrop` runs inside `performDragOperation`, the one phase in
        // which decoding item providers (and so receiving a file promise)
        // is legal. Every provider read in this type lives below this line.
        let kind = hoverKind(info)
        let fileProviders = kind == .files ? info.itemProviders(for: [.fileURL]) : []
        let valid = accepts(kind, fileCount: fileProviders.count)
        let ensembleProviders =
            kind == .ensemble ? info.itemProviders(for: [.rafuEnsembleDrag]) : []
        // When the ensemble type is missing, the log lists every provider's
        // registered type identifiers (legal here, at perform).
        let providerTypes: [String]? =
            kind == .ensemble
            ? nil : info.itemProviders(for: [.item]).flatMap(\.registeredTypeIdentifiers)
        logPerform(
            info: info, kind: kind, valid: valid,
            providerCount: kind == .ensemble ? ensembleProviders.count : fileProviders.count,
            providerTypes: providerTypes)
        EnsembleDropLogState.swiftUI.reset()
        EnsembleDropLogState.swiftUIProposal.reset()
        guard valid else {
            if kind == .ensemble {
                EnsembleDropLog.logOutcome(half: .swiftUI, .refused("notAccepted"))
            }
            return false
        }
        let location = info.location
        let surface = surfaceSize
        switch kind {
        case .ensemble:
            guard let provider = ensembleProviders.first else {
                EnsembleDropLog.logOutcome(half: .swiftUI, .refused("noProvider"))
                return false
            }
            // `action` closes over only a `@MainActor` class and the board id,
            // so it is safe to hand to the off-actor load handler.
            let action: @MainActor @Sendable (EnsembleDropLoadOutcome) -> Void = {
                [session, boardID] outcome in
                EnsembleDropLog.logLoad(half: .swiftUI, outcome: outcome)
                guard let payload = outcome.payload else {
                    EnsembleDropLog.logOutcome(half: .swiftUI, .refused("unreadable"))
                    session.canvas.boards[boardID]?.showNotice(
                        "Rafu could not read what was dropped.")
                    return
                }
                let content: CanvasBoardDropContent
                switch payload {
                case .agentSession:
                    guard let sessionKey = payload.sessionKey else { return }
                    content = .agentSession(sessionKey)
                case .terminalGroup(let id):
                    content = .terminalGroup(id)
                case .agentStart(let kind, let profile):
                    content = .agentStart(kind: kind, profile: profile)
                case .rosterAgentStart(let cli):
                    content = .rosterAgentStart(cli)
                }
                let accepted = CanvasFileDrop.accepts(content, boardID: boardID, session: session)
                let added = CanvasFileDrop.perform(
                    content, at: location, surface: surface, boardID: boardID, session: session)
                let name = EnsembleDropLog.caseName(content)
                EnsembleDropLog.logOutcome(
                    half: .swiftUI,
                    added
                        ? .added(name)
                        : .refused(accepted ? "dropRefused \(name)" : "notAccepted \(name)"))
            }
            _ = provider.loadDataRepresentation(for: .rafuEnsembleDrag) { data, error in
                let outcome = EnsembleDropLoadOutcome.resolve(data: data, error: error)
                Task { @MainActor in action(outcome) }
            }
            return true
        case .editor:
            guard let provider = info.itemProviders(for: [.rafuEditorDrag]).first else {
                return false
            }
            // A cancelled or cross-window drag can leave a stale session cache.
            // Only the incoming provider identifies this drop, so it is
            // always decoded: a file path or a tab id.
            let collector = CanvasFileDropCollector(
                count: 1, boardID: boardID, location: location, session: session,
                clearsEditorDrag: true)
            let action: @MainActor @Sendable (CanvasBoardDropContent?) -> Void = {
                [session, boardID] content in
                switch content {
                case .tab(let id)?:
                    CanvasFileDrop.perform(
                        .tab(id), at: location, surface: surface, boardID: boardID,
                        session: session)
                case .files(let urls, _)?:
                    collector.receive(urls.first, at: 0)
                default:
                    collector.receive(nil, at: 0)
                }
            }
            _ = provider.loadDataRepresentation(for: .rafuEditorDrag) { data, _ in
                let content = data.flatMap(CanvasFileDropDecoder.editorContent)
                Task { @MainActor in action(content) }
            }
            return true
        case .files:
            let collector = CanvasFileDropCollector(
                count: fileProviders.count, boardID: boardID, location: location,
                session: session)
            for (index, provider) in fileProviders.enumerated() {
                _ = provider.loadDataRepresentation(for: .fileURL) { data, _ in
                    let url = data.flatMap(CanvasFileDropDecoder.externalURL)
                    Task { @MainActor in collector.receive(url, at: index) }
                }
            }
            return true
        case .none:
            return false
        }
    }

    /// Logs a hover result (`EnsembleDropLog`): always on `dropEntered`,
    /// otherwise only when this drag's accept result changes. Reads type
    /// presence and drag pasteboard types only, never an item provider.
    private func logHover(_ event: String, info: DropInfo, valid: Bool, force: Bool) {
        let key = EnsembleDropLogGate.Key(
            drag: EnsembleDropLogState.dragPasteboardChangeCount, valid: valid)
        if force { EnsembleDropLogState.swiftUI.reset() }
        guard EnsembleDropLogState.swiftUI.shouldLog(key) else { return }
        let hasEnsemble = info.hasItemsConforming(to: [.rafuEnsembleDrag])
        let hasEditor = info.hasItemsConforming(to: [.rafuEditorDrag])
        let hasFileURL = info.hasItemsConforming(to: [.fileURL])
        let kind = CanvasBoardDropHoverKind.resolve(
            hasEnsembleDrag: hasEnsemble, hasEditorDrag: hasEditor, hasFileURL: hasFileURL)
        EnsembleDropLog.logHover(
            event, half: .swiftUI, hasEnsembleDrag: hasEnsemble, hasEditorDrag: hasEditor,
            hasFileURL: hasFileURL, valid: valid, branch: kind.logName,
            pasteboardTypes: hasEnsemble ? nil : EnsembleDropLogState.dragPasteboardTypes(),
            fullScreen: EnsembleDropWindowState(EnsembleDropLogState.eventWindow()).fullScreen)
    }

    /// Logs the drop proposal once per drag and change
    /// (`EnsembleDropProposalGate`). Reads the drag pasteboard's change
    /// count only, never an item provider.
    private func logProposal(_ acceptance: CanvasDropAcceptance) {
        let key = EnsembleDropProposalGate.Key(
            drag: EnsembleDropLogState.dragPasteboardChangeCount, proposal: acceptance)
        guard EnsembleDropLogState.swiftUIProposal.shouldLog(key) else { return }
        EnsembleDropLog.logProposal(acceptance)
    }

    /// Logs the start of a drop. `providerTypes` comes from `performDrop`,
    /// the one phase where reading item providers is legal.
    private func logPerform(
        info: DropInfo, kind: CanvasBoardDropHoverKind, valid: Bool, providerCount: Int,
        providerTypes: [String]?
    ) {
        EnsembleDropLog.logPerform(
            half: .swiftUI, hasEnsembleDrag: kind == .ensemble,
            hasEditorDrag: info.hasItemsConforming(to: [.rafuEditorDrag]),
            hasFileURL: info.hasItemsConforming(to: [.fileURL]), valid: valid,
            branch: kind.logName, providerCount: providerCount, providerTypes: providerTypes,
            fullScreen: EnsembleDropWindowState(EnsembleDropLogState.eventWindow()).fullScreen)
    }

    /// What the drag carries, from type presence alone. Safe in every drag
    /// phase: `hasItemsConforming(to:)` never builds an item provider.
    private func hoverKind(_ info: DropInfo) -> CanvasBoardDropHoverKind {
        CanvasBoardDropHoverKind.resolve(
            hasEnsembleDrag: info.hasItemsConforming(to: [.rafuEnsembleDrag]),
            hasEditorDrag: info.hasItemsConforming(to: [.rafuEditorDrag]),
            hasFileURL: info.hasItemsConforming(to: [.fileURL]))
    }

    /// The board's acceptance rule for `kind`. `fileCount` matters only for
    /// `.files`: the hover count from the drag pasteboard, or the real
    /// provider count at `performDrop`.
    private func accepts(_ kind: CanvasBoardDropHoverKind, fileCount: Int) -> Bool {
        switch kind {
        case .ensemble:
            return CanvasFileDrop.acceptsAgentSession(boardID: boardID, session: session)
        case .editor:
            // The session cache only hints at the kind. An editor tab is
            // handled by the board even when no file would fit on it.
            if case .tab? = session.activeEditorDrag {
                return CanvasFileDrop.acceptsTab(boardID: boardID, session: session)
            }
            return CanvasFileDrop.accepts(count: 1, boardID: boardID, session: session)
        case .files:
            return CanvasFileDrop.accepts(count: fileCount, boardID: boardID, session: session)
        case .none:
            return false
        }
    }

    /// How many files a hovering external drag carries, read the way the
    /// AppKit half reads them (`NSURL` objects, file URLs only, straight from
    /// the drag pasteboard) — never through an item provider, so a file
    /// promise is never received. At least 1: a drag that only promises its
    /// files has no URLs until it is dropped.
    private func hoverFileCount() -> Int {
        max(1, CanvasBoardDropHoverKind.dragPasteboardFileURLs().count)
    }

    /// Updates `dropPreview` from the best hint available WITHOUT decoding
    /// the provider (type presence, and the same-window `activeEditorDrag`/
    /// `activeEnsembleDragHint` caches `validateDrop` already uses) and
    /// returns whether the drag validates, with the preview it drew. The
    /// real drop always decodes at `performDrop`; a warn-tone preview
    /// refuses it (`dropUpdated`).
    @discardableResult
    private func updatePreview(info: DropInfo) -> (valid: Bool, preview: CanvasDropPreview?) {
        let kind = hoverKind(info)
        let valid = accepts(kind, fileCount: kind == .files ? hoverFileCount() : 0)
        let preview: CanvasDropPreview? =
            valid
            ? hintedContent(for: kind).flatMap {
                CanvasFileDrop.preview(
                    for: $0, at: info.location, surface: surfaceSize, boardID: boardID,
                    session: session)
            } : nil
        board?.updateDropPreview(preview)
        return (valid, preview)
    }

    /// What this drag probably carries, from type presence and same-window
    /// hints only — never a provider decode. A cross-window drag with no
    /// cached hint still gets a generic, never-incorrect preview.
    private func hintedContent(for kind: CanvasBoardDropHoverKind) -> CanvasBoardDropContent? {
        switch kind {
        case .ensemble:
            if case .terminalGroup = session.activeEnsembleDragHint {
                return .terminalGroup(TerminalGroupID())
            }
            if case .agentStart(let kind, let profile) = session.activeEnsembleDragHint {
                return .agentStart(kind: kind, profile: profile)
            }
            if case .rosterAgentStart(let cli) = session.activeEnsembleDragHint {
                return .rosterAgentStart(cli)
            }
            return .agentSession(AgentHistorySessionKey(provider: .claudeCode, sessionID: ""))
        case .editor:
            if case .tab(let id)? = session.activeEditorDrag { return .tab(id) }
            if case .file(let path)? = session.activeEditorDrag,
                let url = CanvasFileDropDecoder.url(for: .file(path: path))
            {
                return .files([url], fromFilesTree: true)
            }
            return .files([CanvasDropAction.unknownFileURL], fromFilesTree: true)
        case .files:
            let urls = CanvasBoardDropHoverKind.dragPasteboardFileURLs()
            guard !urls.isEmpty else {
                return .files([CanvasDropAction.unknownFileURL], fromFilesTree: false)
            }
            return .files(urls, fromFilesTree: false)
        case .none:
            return nil
        }
    }
}

/// What a drag hovering the board carries, from type presence only, with
/// the board's priority: `rafuEnsembleDrag` > `rafuEditorDrag` > `fileURL`.
/// The hover half of `CanvasFileDropDelegate` decides with this instead of
/// `DropInfo.itemProviders(for:)` (see that type's comment for why).
nonisolated enum CanvasBoardDropHoverKind: Equatable, Sendable {
    case ensemble
    case editor
    case files
    case none

    static func resolve(hasEnsembleDrag: Bool, hasEditorDrag: Bool, hasFileURL: Bool) -> Self {
        if hasEnsembleDrag { return .ensemble }
        if hasEditorDrag { return .editor }
        if hasFileURL { return .files }
        return .none
    }

    /// The branch name for `EnsembleDropLog`.
    var logName: String {
        switch self {
        case .ensemble: "ensemble"
        case .editor: "editor"
        case .files: "files"
        case .none: "none"
        }
    }

    /// The acceptable local file URLs on the system drag pasteboard, read as
    /// `NSURL` objects (file URLs only). Reading `NSURL` never constructs an
    /// `NSFilePromiseReceiver`, so it is safe while a drag hovers.
    @MainActor
    static func dragPasteboardFileURLs() -> [URL] {
        let objects = NSPasteboard(name: .drag).readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        return ((objects as? [URL]) ?? []).filter(CanvasFileDropDecoder.isAcceptable)
    }
}

/// The one drop policy for the board, shared by the SwiftUI delegate and the
/// AppKit bridge.
@MainActor
enum CanvasFileDrop {
    /// A workspace is open, the board exists, and the files fit on it.
    static func accepts(count: Int, boardID: CanvasID, session: WorkspaceSession) -> Bool {
        guard session.rootURL != nil, let board = session.canvas.boards[boardID] else {
            return false
        }
        return CanvasDroppedFileKind.fits(count: count, existing: board.cards.count)
    }

    /// A workspace is open and the board exists — the shared precondition
    /// for every drag carrying the private `rafuEnsembleDrag` type (an Agent
    /// History row or a Terminals-panel Terminal Group row). Each carries
    /// ids only; a full board, "already on an Ensemble", or "more than one
    /// pane" is refused at drop time with a message, as for any resume.
    static func acceptsEnsembleDragPayload(boardID: CanvasID, session: WorkspaceSession) -> Bool {
        session.rootURL != nil && session.canvas.boards[boardID] != nil
    }

    static func acceptsAgentSession(boardID: CanvasID, session: WorkspaceSession) -> Bool {
        acceptsEnsembleDragPayload(boardID: boardID, session: session)
    }

    static func acceptsTerminalGroupDrag(boardID: CanvasID, session: WorkspaceSession) -> Bool {
        acceptsEnsembleDragPayload(boardID: boardID, session: session)
    }

    /// The board exists. Whether the tab moves onto it or splits the editor
    /// group is decided at drop time (`CanvasBoardTabDrop`).
    static func acceptsTab(boardID: CanvasID, session: WorkspaceSession) -> Bool {
        session.canvas.boards[boardID] != nil
    }

    static func accepts(
        _ content: CanvasBoardDropContent, boardID: CanvasID, session: WorkspaceSession
    ) -> Bool {
        switch content {
        case .files(let urls, _):
            accepts(count: urls.count, boardID: boardID, session: session)
        case .agentSession:
            acceptsAgentSession(boardID: boardID, session: session)
        case .tab:
            acceptsTab(boardID: boardID, session: session)
        case .terminalGroup:
            acceptsTerminalGroupDrag(boardID: boardID, session: session)
        case .agentStart, .rosterAgentStart:
            acceptsEnsembleDragPayload(boardID: boardID, session: session)
        }
    }

    /// Handles one decoded drop at `location` (board view space, top-left
    /// origin) on a surface of size `surface`.
    @discardableResult
    static func perform(
        _ content: CanvasBoardDropContent, at location: CGPoint, surface: CGSize,
        boardID: CanvasID, session: WorkspaceSession
    ) -> Bool {
        // A decoded drop ends the drag session for this board, whatever
        // happens next (a card, a refusal notice, a forwarded tab).
        let board = session.canvas.boards[boardID]
        board?.clearDropPreview()
        guard accepts(content, boardID: boardID, session: session) else { return false }
        let landingBefore = board?.landing?.token
        let result: Bool
        switch content {
        case .files(let urls, let fromFilesTree):
            // Files land later (after the off-actor plan, or the consent
            // sheet); `placeCanvasDroppedFiles` plays their haptic.
            return perform(
                urls, fromFilesTree: fromFilesTree, boardID: boardID, at: location,
                session: session)
        case .agentSession(let key):
            result = session.dropAgentSessionOnCanvas(key, boardID: boardID, at: location)
        case .tab(let id):
            result = session.dropEditorTabOnCanvas(
                id, boardID: boardID, at: location, surface: surface)
        case .terminalGroup(let id):
            result = session.dropTerminalGroupOnCanvas(id, boardID: boardID, at: location)
        case .agentStart(let kind, let profile):
            result = session.dropAgentStartOnCanvas(
                kind: kind, profile: profile, boardID: boardID, at: location)
        case .rosterAgentStart(let cli):
            result = session.dropAgentStartOnCanvas(cli: cli, boardID: boardID, at: location)
        }
        // One set-down haptic when the drop landed a card (S1); a refusal
        // notice or a tab forwarded to the editor group plays none.
        if let board, let landing = board.landing, landing.token != landingBefore {
            RafuHaptics.alignment(channel: CanvasLanding.hapticChannel)
        }
        return result
    }

    /// Adds the dropped files as cards at `location` (board view space).
    /// Folders are ignored. Images from outside the workspace are copied in
    /// after consent; any other file from outside refuses the batch with a
    /// notice (`WorkspaceSession.addCanvasDroppedFiles`).
    @discardableResult
    static func perform(
        _ urls: [URL], fromFilesTree: Bool, boardID: CanvasID, at location: CGPoint,
        session: WorkspaceSession
    ) -> Bool {
        guard accepts(count: urls.count, boardID: boardID, session: session) else { return false }
        if fromFilesTree { session.clearEditorDrag() }
        Task { [weak session] in
            await session?.addCanvasDroppedFiles(urls, to: boardID, at: location)
        }
        return true
    }

    /// The `CanvasDropAction.Context` for `content` on `boardID`, built once
    /// and shared by both drop halves so a hover label and the drop it
    /// describes cannot disagree. Mirrors the refusal order checked at drop
    /// time in `WorkspaceSession.moveTerminalGroupToEnsemble` and
    /// `CanvasDroppedFileKind.fits`.
    static func previewContext(
        for content: CanvasBoardDropContent, boardID: CanvasID, session: WorkspaceSession
    ) -> CanvasDropAction.Context {
        guard let board = session.canvas.boards[boardID] else {
            return CanvasDropAction.Context(hasWorkspace: session.rootURL != nil)
        }
        var context = CanvasDropAction.Context(
            hasWorkspace: session.rootURL != nil, cardCount: board.cards.count,
            boardFull: board.cards.count >= CanvasLimits.cards,
            rootPath: session.rootURL?.standardizedFileURL.path,
            occupied: CanvasBoardDropGeometry.obstacles(in: board.cards))
        if case .files = content, let root = session.rootURL {
            // A few `lstat` calls on the root path, once per hover update,
            // so a workspace opened through a symlink still accepts the
            // real paths Finder sends (a warn preview refuses the drop).
            let resolved = root.standardizedFileURL.resolvingSymlinksInPath().path
            if resolved != context.rootPath { context.resolvedRootPath = resolved }
        }
        var groupID: TerminalGroupID?
        if case .terminalGroup(let id) = content {
            groupID = id
            context.isTerminalGroupTab = true
        } else if case .tab(let value) = content, let uuid = UUID(uuidString: value) {
            let tabID = EditorTabID(rawValue: uuid)
            if let tab = session.editorLayout.group(containing: tabID)?.tabs.first(where: {
                $0.id == tabID
            }), case .terminalGroup(let id) = tab.resource {
                groupID = id
                context.isTerminalGroupTab = true
            }
        }
        if let groupID {
            context.paneCount = session.terminal.terminalGroup(groupID)?.panes.count ?? 0
            let terminalContent = CanvasCardContent.terminal(groupID: groupID)
            context.alreadyOnABoard = session.canvas.boards.values.contains {
                $0.cards.contains { $0.content == terminalContent }
            }
        }
        return context
    }

    /// The preview `content` would produce at `location`/`surface` on
    /// `boardID`, or `nil` when there is no board or no workspace.
    static func preview(
        for content: CanvasBoardDropContent, at location: CGPoint, surface: CGSize,
        boardID: CanvasID, session: WorkspaceSession
    ) -> CanvasDropPreview? {
        guard let board = session.canvas.boards[boardID] else { return nil }
        if session.rootURL != nil, case .files(let urls, _) = content,
            let note = session.canvasNote(at: location, on: board, for: urls)
        {
            return CanvasDropPreview(
                label: "Add to this note", tone: .accept, shape: .card(note.rect.cgRect),
                glyph: "photo", name: urls.first?.lastPathComponent)
        }
        let context = previewContext(for: content, boardID: boardID, session: session)
        return CanvasDropAction.resolve(
            content: content, at: location, surface: surface, viewport: board.viewport,
            context: context)
    }

    /// The AppKit half of the drop target for one board. It writes the same
    /// board-owned preview as the SwiftUI delegate.
    static func target(boardID: CanvasID, session: WorkspaceSession) -> CanvasBoardDropTarget {
        CanvasBoardDropTarget(
            accepts: { [weak session] content in
                guard let session else { return false }
                return accepts(content, boardID: boardID, session: session)
            },
            preview: { [weak session] content, point, surface in
                guard let session else { return nil }
                return preview(
                    for: content, at: point, surface: surface, boardID: boardID, session: session)
            },
            update: { [weak session] value in
                session?.canvas.boards[boardID]?.updateDropPreview(value)
            },
            perform: { [weak session] content, point, surface in
                guard let session else { return false }
                return perform(
                    content, at: point, surface: surface, boardID: boardID, session: session)
            })
    }
}

/// Pure rules for what a dropped file becomes. Kept free of AppKit so the
/// tests can check them directly.
nonisolated enum CanvasDroppedFileKind {
    /// Raster formats the image card decodes (ImageIO). SVG and PDF stay
    /// file cards.
    static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "heif", "tif", "tiff", "bmp", "webp",
    ]

    /// Whether `url` names a raster image the image card decodes, by its
    /// extension (case-insensitive). The only kind Rafu copies in from
    /// outside the workspace.
    static func isImage(_ url: URL) -> Bool {
        if case .image = content(forRelativePath: url.lastPathComponent) { true } else { false }
    }

    static func content(forRelativePath path: String) -> CanvasCardContent {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else {
            return .file(path: path)
        }
        let ext = name[name.index(after: dot)...].lowercased()
        return imageExtensions.contains(ext) ? .image(path: path) : .file(path: path)
    }

    /// At least one file, and no more than the board has room for.
    static func fits(count: Int, existing: Int) -> Bool {
        count > 0 && existing < CanvasLimits.cards && count <= CanvasLimits.cards - existing
    }
}

nonisolated enum CanvasFileDropDecoder {
    static func url(for payload: EditorDragPayload) -> URL? {
        guard case .file(let path) = payload, path.hasPrefix("/"),
            path.utf8.count <= 4_096, !path.contains("\0")
        else { return nil }
        return URL(fileURLWithPath: path)
    }

    static func privateURL(_ data: Data) -> URL? {
        guard data.count <= 16 * 1_024, let payload = try? EditorDragPayload(data: data) else {
            return nil
        }
        return url(for: payload)
    }

    /// What an editor-drag payload carries for the board: a file from the
    /// Files tree, or an editor tab (by a valid UUID string).
    static func editorContent(_ data: Data) -> CanvasBoardDropContent? {
        guard data.count <= 16 * 1_024, let payload = try? EditorDragPayload(data: data) else {
            return nil
        }
        switch payload {
        case .file:
            return url(for: payload).map { .files([$0], fromFilesTree: true) }
        case .tab(let id):
            return UUID(uuidString: id) == nil ? nil : .tab(id)
        }
    }

    static func externalURL(_ data: Data) -> URL? {
        guard data.count <= 16 * 1_024,
            let url = URL(dataRepresentation: data, relativeTo: nil), isAcceptable(url)
        else { return nil }
        return url
    }

    /// A local file URL with a bounded path and no NUL byte.
    static func isAcceptable(_ url: URL) -> Bool {
        url.isFileURL && url.path.utf8.count <= 4_096 && !url.path.contains("\0")
    }
}

/// Keep source order and reject an incomplete batch rather than adding only
/// the files whose asynchronous provider loads happened to succeed.
@MainActor
private final class CanvasFileDropCollector {
    private var received: Set<Int> = []
    private var urls: [URL?]
    private let boardID: CanvasID
    private let location: CGPoint
    private weak var session: WorkspaceSession?
    private weak var board: CanvasBoardState?
    private let root: URL?
    private let clearsEditorDrag: Bool

    init(
        count: Int, boardID: CanvasID, location: CGPoint, session: WorkspaceSession,
        clearsEditorDrag: Bool = false
    ) {
        urls = Array(repeating: nil, count: count)
        self.boardID = boardID
        self.location = location
        self.session = session
        board = session.canvas.boards[boardID]
        root = session.rootURL
        self.clearsEditorDrag = clearsEditorDrag
    }

    func receive(_ url: URL?, at index: Int) {
        guard urls.indices.contains(index), received.insert(index).inserted else { return }
        urls[index] = url
        guard received.count == urls.count, let session, let board,
            session.canvas.boards[boardID] === board, session.rootURL == root
        else { return }
        if clearsEditorDrag { session.clearEditorDrag() }
        let files = urls.compactMap { $0 }
        guard files.count == urls.count else {
            board.clearDropPreview()
            board.showNotice("Rafu could not read every dropped file. Nothing was added.")
            return
        }
        Task { [weak session] in
            await session?.addCanvasDroppedFiles(files, to: boardID, at: location)
        }
    }
}
