import Foundation
import Observation

@Observable
@MainActor
final class WorkspaceCanvasStore {
    private(set) var boards: [CanvasID: CanvasBoardState] = [:]
    private(set) var library: [CanvasSummary] = []
    var libraryNotice: String?
    var isLoading = false
    /// Boards bound to a workspace `.rafuensemble` file (X5). They save to that
    /// file instead of the Application Support store. Small metadata only.
    private(set) var fileBindings: [CanvasID: CanvasEnsembleFileBinding] = [:]
    @ObservationIgnored private let persistence: CanvasPersistenceStore
    @ObservationIgnored private let files: CanvasEnsembleFileStore
    @ObservationIgnored private(set) var root: URL?
    @ObservationIgnored private(set) var workspace: TerminalGroupWorkspaceKey?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored var prepareResourceSnapshot: ((inout CanvasDocument) -> Void)?
    @ObservationIgnored var onBoardHidden: ((CanvasID) -> Void)?

    /// False for the sample workspace of the live preview: the store never gets
    /// a workspace, so it makes no folder and no lock file, and saves nothing.
    @ObservationIgnored private let usesDisk: Bool
    @ObservationIgnored private let clock: any Clock<Duration>

    /// The wait before the first write of a change, and before the next write
    /// when only the viewport moved during one.
    static let saveDelay = Duration.milliseconds(250)

    init(
        persistence: CanvasPersistenceStore = .shared, files: CanvasEnsembleFileStore = .shared,
        usesDisk: Bool = true, clock: any Clock<Duration> = ContinuousClock()
    ) {
        self.clock = clock
        self.usesDisk = usesDisk
        self.persistence = persistence
        self.files = files
    }

    /// Puts a board of the live preview in a store with no disk, so that the
    /// tab strip finds it. It never saves.
    func showSample(_ board: CanvasBoardState) {
        guard !usesDisk else { return }
        boards[board.id] = board
    }

    var hasPendingWrites: Bool {
        boards.values.contains { $0.isDirty || $0.isSaving || $0.saveTask != nil }
    }
    var savedIDs: [CanvasID] { boards.values.filter { $0.revision > 0 }.map(\.id) }

    func configure(root: URL) async -> Bool {
        guard usesDisk else { return false }
        let key = TerminalGroupWorkspaceKey(standardizedRoot: root)
        if workspace == key { return true }
        guard await flushAll() else { return false }
        for id in boards.keys { onBoardHidden?(id) }
        boards = [:]
        fileBindings = [:]
        library = []
        workspace = key
        self.root = root.standardizedFileURL
        generation = UUID()
        await refreshLibrary()
        return true
    }

    func refreshResourceSnapshots() {
        for board in boards.values {
            board.refreshResources(prepareResourceSnapshot)
            if board.isDirty { board.requestSave?() }
        }
    }

    func clearAfterWorkspaceFlush() {
        guard !hasPendingWrites else { return }
        for board in boards.values {
            board.requestSave = nil
            onBoardHidden?(board.id)
        }
        boards = [:]
        fileBindings = [:]
        library = []
        workspace = nil
        root = nil
        generation = UUID()
    }

    func refreshLibrary() async {
        guard let workspace else { return }
        let ticket = generation
        isLoading = true
        defer { if generation == ticket { isLoading = false } }
        do {
            let result = try await persistence.list(workspace: workspace)
            guard generation == ticket else { return }
            library = result.boards
            libraryNotice =
                result.unavailableCount == 0 ? nil : "One or more saved Ensembles are unavailable."
        } catch { if generation == ticket { libraryNotice = error.localizedDescription } }
    }

    func create(title: String, copying original: CanvasDocument? = nil) async -> CanvasBoardState? {
        guard let workspace else { return nil }
        guard boards.count < CanvasLimits.boards else {
            libraryNotice = CanvasError.capacity.localizedDescription
            return nil
        }
        let ticket = generation
        do {
            var document = original ?? CanvasDocument(title: title)
            document.id = CanvasID()
            document.title = title
            document.revision = 0
            let saved = try await persistence.save(
                document, expectedRevision: 0, workspace: workspace)
            guard ticket == generation else { return nil }
            let board = install(saved)
            await refreshLibrary()
            return board
        } catch {
            libraryNotice = error.localizedDescription
            return nil
        }
    }

    func open(_ id: CanvasID) async -> CanvasBoardState? {
        if let board = boards[id] { return board }
        guard let workspace else { return nil }
        guard boards.count < CanvasLimits.boards else {
            libraryNotice = CanvasError.capacity.localizedDescription
            return nil
        }
        let ticket = generation
        do {
            guard let document = try await persistence.load(id, workspace: workspace) else {
                // A restored tab may belong to a workspace `.rafuensemble` file.
                if let path = try await persistence.fileBoardPath(id, workspace: workspace) {
                    guard ticket == generation else { return nil }
                    return await openFile(atRelativePath: path, preferredID: id)?.board
                }
                throw CanvasError.unavailable
            }
            guard ticket == generation else { return nil }
            return install(document)
        } catch {
            if generation == ticket { libraryNotice = error.localizedDescription }
            return nil
        }
    }

    /// Opens the workspace `.rafuensemble` file at `relativePath` as a board
    /// bound to that file, or returns the board already bound to it. A file
    /// whose board ID is already open under another source gets a fresh ID
    /// (written back on its next save). Returns embedded images that are not
    /// in the workspace, so the caller can offer to restore them.
    func openFile(atRelativePath relativePath: String, preferredID: CanvasID? = nil) async
        -> (board: CanvasBoardState, missingEmbeddedImages: [String: Data])?
    {
        if let id = fileBindings.first(where: { $0.value.relativePath == relativePath })?.key,
            let board = boards[id]
        {
            return (board, [:])
        }
        guard let workspace, let root else { return nil }
        guard boards.count < CanvasLimits.boards else {
            libraryNotice = CanvasError.capacity.localizedDescription
            return nil
        }
        let ticket = generation
        do {
            let snapshot = try await files.read(relativePath: relativePath, root: root)
            guard ticket == generation else { return nil }
            var document = snapshot.document
            if let preferredID, boards[preferredID] == nil {
                document.id = preferredID
            } else if boards[document.id] != nil {
                document.id = CanvasID()
            }
            let board = install(document)
            fileBindings[document.id] = snapshot.binding
            try? await persistence.rememberFileBoard(
                document.id, relativePath: relativePath, workspace: workspace)
            return (board, snapshot.missingEmbeddedImages)
        } catch {
            if generation == ticket { libraryNotice = error.localizedDescription }
            return nil
        }
    }

    /// Save As: writes a snapshot of board `id` to a new workspace file and
    /// opens that file as its own bound board. The original board is kept
    /// unchanged, like "Save Copy".
    func saveAsFile(_ id: CanvasID, to url: URL) async -> CanvasBoardState? {
        guard let board = boards[id], let root, let workspace else { return nil }
        let ticket = generation
        do {
            var snapshot = try board.snapshot()
            prepareResourceSnapshot?(&snapshot)
            snapshot.id = CanvasID()
            snapshot.revision = 1
            snapshot.terminalGroups = nil
            CanvasNotePictureFiles.shared.keep(in: Self.noteTexts(snapshot))
            guard
                let binding = try await files.write(
                    snapshot, to: url, root: root, embedImagesFrom: nil)
            else { throw CanvasError.invalidPath }
            guard ticket == generation else { return nil }
            fileBindings[snapshot.id] = binding
            let saved = install(snapshot)
            try? await persistence.rememberFileBoard(
                snapshot.id, relativePath: binding.relativePath, workspace: workspace)
            return saved
        } catch {
            board.showNotice(error.localizedDescription)
            return nil
        }
    }

    /// Export: writes a portable snapshot of board `id` anywhere the user
    /// chose, embedding small workspace images. Nothing is bound or opened.
    func exportFile(_ id: CanvasID, to url: URL) async -> Bool {
        guard let board = boards[id], let root else { return false }
        do {
            var snapshot = try board.snapshot()
            prepareResourceSnapshot?(&snapshot)
            snapshot.terminalGroups = nil
            CanvasNotePictureFiles.shared.keep(in: Self.noteTexts(snapshot))
            _ = try await files.write(snapshot, to: url, root: nil, embedImagesFrom: root)
            return true
        } catch {
            board.showNotice(error.localizedDescription)
            return false
        }
    }

    private static func noteTexts(_ document: CanvasDocument) -> [String] {
        document.cards.compactMap { card in
            if case .note(let text) = card.content { text } else { nil }
        }
    }

    /// The text of each note of the open and the saved boards of the workspace,
    /// also of the steps that Undo and Redo hold. Nil when a board cannot be
    /// read. The clean-up of pictures asks it.
    func allNoteTexts() async -> [String]? {
        guard let workspace, let library = try? await persistence.list(workspace: workspace),
            library.unavailableCount == 0
        else { return nil }
        var texts: [String] = []
        for summary in library.boards {
            guard let loaded = try? await persistence.load(summary.id, workspace: workspace)
            else { return nil }
            texts += Self.noteTexts(loaded)
        }
        for board in boards.values {
            guard let live = try? board.snapshot() else { return nil }
            texts += Self.noteTexts(live) + board.historyNoteTexts
        }
        return texts
    }

    /// Writes embedded images that a file carried to their workspace paths.
    func restoreEmbeddedImages(_ images: [String: Data]) async throws -> Int {
        guard let root else { return 0 }
        return try await files.restore(images: images, root: root)
    }

    func reload(_ id: CanvasID) async -> Bool {
        guard let workspace else { return false }
        if let pending = boards[id]?.saveTask {
            pending.cancel()
            _ = await pending.value
        }
        let ticket = generation
        do {
            var document: CanvasDocument
            if let binding = fileBindings[id], let root {
                let snapshot = try await files.read(relativePath: binding.relativePath, root: root)
                document = snapshot.document
                document.id = id
                guard ticket == generation else { return false }
                fileBindings[id] = snapshot.binding
            } else {
                guard let saved = try await persistence.load(id, workspace: workspace) else {
                    throw CanvasError.unavailable
                }
                document = saved
            }
            guard ticket == generation else { return false }
            onBoardHidden?(id)
            _ = install(document)
            return true
        } catch {
            boards[id]?.saveFailureMessage = error.localizedDescription
            return false
        }
    }

    func saveCopy(_ id: CanvasID) async -> CanvasBoardState? {
        guard let board = boards[id] else { return nil }
        do {
            var snapshot = try board.snapshot()
            prepareResourceSnapshot?(&snapshot)
            return await create(
                title: String(board.title.prefix(100)) + " Copy", copying: snapshot)
        } catch {
            board.saveFailureMessage = error.localizedDescription
            return nil
        }
    }

    func deleteSaved(_ summary: CanvasSummary) async -> Bool {
        guard let workspace, boards[summary.id] == nil else { return false }
        do {
            try await persistence.delete(
                summary.id, expectedRevision: summary.revision, workspace: workspace)
            await refreshLibrary()
            return true
        } catch {
            libraryNotice = error.localizedDescription
            return false
        }
    }

    func forgetClosed(_ id: CanvasID) {
        saveAttentionAtClose(id)
        boards[id]?.discardPendingTerminalLines()
        onBoardHidden?(id)
        boards[id] = nil
        fileBindings[id] = nil
    }

    func save(_ id: CanvasID) async -> Bool {
        guard let board = boards[id] else { return true }
        if let pending = board.saveTask {
            board.saveIsAwaited = true
            board.savePause?.cancel()
            return await pending.value
        }
        board.refreshResources(prepareResourceSnapshot)
        guard board.isDirty else { return true }
        board.saveIsAwaited = true
        let task = Task(name: "Flush Ensemble changes") { [weak self, weak board] in
            guard let self, let board else { return false }
            let result = await self.writeUntilClean(board)
            board.saveTask = nil
            return result
        }
        board.saveTask = task
        return await task.value
    }

    func flushAll() async -> Bool {
        for board in Array(boards.values) { await flushAttention(board) }
        for id in Array(boards.keys) {
            guard await save(id) else { return false }
        }
        return true
    }

    // MARK: Attention

    /// Writes the focus time a board has gathered since its last flush to the
    /// sidecar. Cheap and safe to call at any boundary: with nothing gathered
    /// it does nothing, and a write that fails keeps the time for later.
    func flushAttention(_ board: CanvasBoardState) async {
        guard let workspace, boards[board.id] === board else { return }
        let delta = board.takeAttentionDelta()
        guard !delta.isEmpty else { return }
        let saved = await persistence.recordAttention(
            board.id, delta: delta, live: Set(board.cards.map(\.id)), workspace: workspace)
        if let saved {
            board.adoptSavedAttention(saved)
        } else {
            board.restoreAttentionDelta(delta)
        }
    }

    /// The board is closing: ends its running stretch and writes what is left.
    private func saveAttentionAtClose(_ id: CanvasID) {
        guard let workspace, let board = boards[id] else { return }
        board.requestAttentionFlush = nil
        board.suspendAttention()
        let delta = board.takeAttentionDelta()
        guard !delta.isEmpty else { return }
        let live = Set(board.cards.map(\.id))
        Task(name: "Save Ensemble attention") { [persistence] in
            _ = await persistence.recordAttention(
                id, delta: delta, live: live, workspace: workspace)
        }
    }

    private func loadAttention(into board: CanvasBoardState) {
        guard let workspace else { return }
        let ticket = generation
        let id = board.id
        Task(name: "Load Ensemble attention") { [weak self, weak board, persistence] in
            let saved = await persistence.loadAttention(id, workspace: workspace)
            guard let self, let board, self.generation == ticket, self.boards[board.id] === board,
                board.attentionSaved.isEmpty
            else { return }
            board.adoptSavedAttention(saved)
        }
    }

    private func install(_ document: CanvasDocument) -> CanvasBoardState {
        boards[document.id]?.requestSave = nil
        boards[document.id]?.requestAttentionFlush = nil
        let board = CanvasBoardState(document: document)
        CanvasFullAccessTerminals.shared.adopt(board.cards)
        board.requestAttentionFlush = { [weak self, weak board] in
            guard let self, let board else { return }
            Task(name: "Save Ensemble attention") { await self.flushAttention(board) }
        }
        board.revokeSessionLinks = { [weak board] ids in
            guard let board else { return }
            for id in ids { CanvasLiveBridge.shared.disable(id, in: board, cause: .boardEdit) }
        }
        board.requestSave = { [weak self, weak board] in
            guard let self, let board, self.boards[board.id] === board, board.saveTask == nil else {
                return
            }
            board.saveIsAwaited = false
            board.saveTask = Task(name: "Save Ensemble changes") { [weak self, weak board] in
                guard let self, let board else { return false }
                await self.pauseSave(of: board)
                let result = await self.writeUntilClean(board)
                board.saveTask = nil
                return result
            }
        }
        boards[document.id] = board
        loadAttention(into: board)
        return board
    }

    /// Waits for `saveDelay`. A flush ends the wait and lets the save go on; a
    /// cancel of the save task ends the wait too.
    private func pauseSave(of board: CanvasBoardState) async {
        guard !board.saveIsAwaited else { return }
        let pause = Task { [clock] in
            do { try await clock.sleep(for: Self.saveDelay) } catch { return }
        }
        board.savePause = pause
        await withTaskCancellationHandler {
            await pause.value
        } onCancel: {
            pause.cancel()
        }
        board.savePause = nil
    }

    private func writeUntilClean(_ board: CanvasBoardState) async -> Bool {
        guard let workspace else { return !board.isDirty }
        // Each repeat consumes edits that arrived during a real save. There is
        // no polling timer and no detached process or unbounded snapshot queue.
        // A pan moves the viewport during every write, so the next write of
        // only a viewport waits: a long pan makes a few saves, not a busy loop.
        while board.isDirty {
            guard boards[board.id] === board, !Task.isCancelled else { return false }
            let stamp = board.changeStamp
            do {
                var snapshot = try board.snapshot()
                prepareResourceSnapshot?(&snapshot)
                board.isSaving = true
                let saved: CanvasDocument
                if let binding = fileBindings[board.id], let root {
                    // The file format never writes terminal layouts; the board
                    // keeps them in memory so its resources stay stable.
                    let result = try await files.save(
                        snapshot, expectedRevision: board.revision, binding: binding, root: root)
                    guard boards[board.id] === board else { return false }
                    fileBindings[board.id] = result.binding
                    saved = result.document
                } else {
                    saved = try await persistence.save(
                        snapshot, expectedRevision: board.revision, workspace: workspace)
                }
                board.acceptSaved(saved, stamp: stamp)
                if board.saveFailureMessage != nil { board.saveFailureMessage = nil }
                if board.isDirty, board.changeStamp == stamp { await pauseSave(of: board) }
            } catch {
                board.isSaving = false
                board.saveFailureMessage = error.localizedDescription
                return false
            }
        }
        library = library.map { item in
            item.id == board.id
                ? CanvasSummary(
                    id: board.id, title: board.title, revision: board.revision,
                    cardCount: board.cards.count, modified: Date(),
                    silhouette: CanvasBoardSilhouette(cards: board.cards.map(\.rect))) : item
        }
        return true
    }
}
