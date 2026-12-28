import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The place in a note that gets pictures, kept while files are read and the
/// user answers the question about files from outside the workspace.
nonisolated struct CanvasNotePictureTarget: Equatable, Sendable {
    let card: CanvasCardID
    /// Nil: at the caret at the time of the insertion.
    var before: Int?
    /// The picture becomes the cover, and does not go into the text.
    var isCover = false
}

/// Paste, drop and pick. Each one ends in one insertion, which is one Undo step.
extension WorkspaceSession {
    /// Pictures from the pasteboard have no file: they are copied into the
    /// workspace at once, because the user pasted them.
    func addNotePictures(
        _ data: [Data], to target: CanvasNotePictureTarget, on boardID: CanvasID
    ) async {
        await addNotePictures(data.map { .imageData($0) }, inside: [:], to: target, on: boardID)
    }

    /// A file of the workspace stays where it is. A picture from outside is
    /// copied after the user agrees, as for a card on the board.
    func addNotePictures(
        files urls: [URL], to target: CanvasNotePictureTarget, on boardID: CanvasID,
        preferences: CanvasAssetImportPreferences = CanvasAssetImportPreferences()
    ) async {
        guard let root = rootURL, let board = canvas.boards[boardID], !urls.isEmpty else { return }
        guard urls.allSatisfy(MarkdownImagePastePolicy.isImageFile) else {
            board.showNotice("A note takes pictures only. Drop another file beside the note.")
            return
        }
        guard urls.count <= CanvasNotePictureFiles.maximumAtOnce else {
            board.showNotice(
                "Add at most \(CanvasNotePictureFiles.maximumAtOnce) pictures at one time.")
            return
        }
        do {
            let plan = try await Self.notePicturePlan(urls, root: root)
            guard rootURL == root, canvas.boards[boardID] === board else { return }
            guard plan.refused.isEmpty else {
                board.showNotice(CanvasAssetImportPlan.refusalMessage(for: plan.refused))
                return
            }
            var request = CanvasAssetImportRequest(
                boardID: boardID, plan: plan, location: .zero,
                folder: CanvasNotePictureFiles.folder)
            request.note = target
            if plan.externalImages.isEmpty
                || preferences.entry(forRootPath: root.path).alwaysCopy
            {
                await importNotePictures(request)
            } else {
                board.pendingAssetImport = request
            }
        } catch {
            board.showNotice(error.localizedDescription)
        }
    }

    /// The user agreed, or there is nothing to copy.
    func importNotePictures(_ request: CanvasAssetImportRequest) async {
        guard let target = request.note else { return }
        var sources: [MarkdownImageSource] = []
        var inside: [Int: String] = [:]
        for (index, item) in request.plan.items.enumerated() {
            switch item {
            case .inside(let path): inside[index] = path
            case .externalImage(let url): sources.append(.fileURL(url))
            }
        }
        await addNotePictures(sources, inside: inside, to: target, on: request.boardID)
    }

    /// `inside` has the files that stay, at their place in the row.
    private func addNotePictures(
        _ sources: [MarkdownImageSource], inside: [Int: String],
        to target: CanvasNotePictureTarget, on boardID: CanvasID
    ) async {
        guard let root = rootURL, let board = canvas.boards[boardID],
            let card = board.cards.first(where: { $0.id == target.card }),
            let buffer = canvasResources[boardID]?.note(for: card)
        else { return }
        let files = CanvasNotePictureFiles.shared
        var saved: [String] = []
        do {
            if !sources.isEmpty {
                saved = try await files.save(sources, root: root, note: buffer.id)
            }
            var next = saved.makeIterator()
            let paths = (0..<(sources.count + inside.count)).compactMap {
                inside[$0] ?? next.next()
            }
            // The words of a composed letter come first.
            await buffer.compositionEnds()
            guard rootURL == root, canvas.boards[boardID] === board,
                board.cards.contains(where: { $0.id == target.card })
            else {
                await files.remove(saved)
                return
            }
            if target.isCover {
                // One file, from the open panel.
                guard let path = paths.first else { return }
                if let cover = CanvasNoteCoverChoice(file: path) {
                    if setNoteCover(cover, of: target.card, on: board) { return }
                } else {
                    board.showNotice("The path of this picture is too long for a cover.")
                }
                await files.remove(saved)
                return
            }
            let place: CanvasNotePictureEdits.Place =
                target.before.map { .before($0) }
                ?? .caret(buffer.textView.selectedRange().location)
            let pictures = paths.map {
                CanvasNotePicture(path: CanvasNotePicture.target(ofFile: $0))
            }
            guard buffer.insert(pictures, at: place) else {
                await files.remove(saved)
                board.showNotice(
                    "This note is full. A note holds at most 64 KiB of Markdown.")
                return
            }
        } catch {
            board.showNotice(CanvasNotePictureFiles.reason(error))
        }
    }

    @concurrent
    nonisolated private static func notePicturePlan(_ urls: [URL], root: URL) async throws
        -> CanvasAssetImportPlan
    {
        try CanvasAssetImportPlan.resolve(urls: urls, root: root)
    }

    /// The open panel of the system.
    func chooseNotePicture(for target: CanvasNotePictureTarget, on boardID: CanvasID) {
        guard rootURL != nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = rootURL
        panel.prompt = "Add"
        panel.message = "Choose pictures for the note."
        panel.allowedContentTypes = [.image]
        panel.begin { [weak self] response in
            guard response == .OK, let self else { return }
            let urls = panel.urls
            Task { await self.addNotePictures(files: urls, to: target, on: boardID) }
        }
    }

    /// The open panel for the picture that becomes the cover.
    func chooseNoteCover(for card: CanvasCardID, on boardID: CanvasID) {
        guard rootURL != nil else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = rootURL
        panel.prompt = "Use as Cover"
        panel.message = "Choose a picture for the cover of the note."
        // Rafu draws no vector file here.
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .gif, .webP, .bmp]
        panel.begin { [weak self] response in
            guard response == .OK, let self, let url = panel.url else { return }
            Task {
                await self.addNotePictures(
                    files: [url], to: CanvasNotePictureTarget(card: card, isCover: true),
                    on: boardID)
            }
        }
    }

    // MARK: Drop on the board

    /// The note below a drop of pictures on the board. Other files, and a drop
    /// beside a note, become cards.
    func canvasNote(at location: CGPoint, on board: CanvasBoardState, for urls: [URL])
        -> CanvasCard?
    {
        guard MarkdownImagePastePolicy.areAllImageFiles(urls) else { return nil }
        let point = CanvasBoardDropGeometry.boardPoint(location, viewport: board.viewport)
        guard let card = board.cards.last(where: { $0.rect.cgRect.contains(point) }),
            case .note = card.content
        else { return nil }
        return card
    }

    func dropNotePictures(_ urls: [URL], on card: CanvasCard, board: CanvasBoardState) async {
        let buffer = canvasResources[board.id]?.note(for: card)
        await addNotePictures(
            files: urls,
            to: CanvasNotePictureTarget(
                card: card.id, before: buffer?.dropOffset(at: NSEvent.mouseLocation)),
            on: board.id)
    }

    /// The text of the notes of this workspace, in each window. Nil: not known.
    func canvasNoteTexts() async -> [String]? {
        let root = rootURL?.standardizedFileURL
        var texts: [String] = []
        for entry in WorkspaceWindowRegistry.shared.entries.values {
            guard let session = entry.session, session !== self,
                session.rootURL?.standardizedFileURL == root
            else { continue }
            guard let more = await session.canvas.allNoteTexts() else { return nil }
            texts += more
        }
        guard let own = await canvas.allNoteTexts() else { return nil }
        return texts + own
    }
}

/// Reads pictures from a pasteboard with the rules of the Markdown editor.
enum CanvasNotePasteboard {
    enum Content: Equatable {
        case files([URL])
        case data(Data)
    }

    static func decision(_ pasteboard: NSPasteboard) -> MarkdownImagePastePolicy.Decision {
        let types = Set((pasteboard.types ?? []).map(\.rawValue))
        let files =
            types.contains(NSPasteboard.PasteboardType.fileURL.rawValue)
            ? pasteboard.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            : []
        guard
            !files.isEmpty
                || !types.isDisjoint(with: MarkdownImagePastePolicy.imageDataTypeIdentifiers)
        else { return .defaultPaste }
        return MarkdownImagePastePolicy.decide(
            typeIdentifiers: types, fileURLs: files,
            plainText: files.isEmpty ? pasteboard.string(forType: .string) : nil,
            isMarkdown: true, hasDirectory: true)
    }

    static func pictures(_ pasteboard: NSPasteboard) -> Content? {
        switch decision(pasteboard) {
        case .defaultPaste: nil
        case .copyFiles(let urls): .files(urls)
        case .insertImageData(let type):
            pasteboard.data(forType: NSPasteboard.PasteboardType(type)).map(Content.data)
        }
    }
}

// MARK: - Drop in the side panel

/// The board has its own drop. The side panel has no board below it, so the
/// note itself takes the pictures and asks about files from outside.
struct CanvasNotePictureDrop: ViewModifier {
    let isOn: Bool
    let card: CanvasCardID
    let board: CanvasBoardState
    let session: WorkspaceSession
    let buffer: CanvasNoteBuffer

    func body(content: Content) -> some View {
        if isOn {
            content
                .canvasAssetImportConsent(board: board, session: session)
                .onDrop(
                    of: [.fileURL, .png, .tiff],
                    delegate: Delegate(card: card, board: board, session: session, buffer: buffer))
        } else {
            content
        }
    }

    private struct Delegate: DropDelegate {
        let card: CanvasCardID
        let board: CanvasBoardState
        let session: WorkspaceSession
        let buffer: CanvasNoteBuffer

        func dropUpdated(info: DropInfo) -> DropProposal? {
            buffer.showDropLine(at: NSEvent.mouseLocation)
            return DropProposal(operation: .copy)
        }

        func dropExited(info: DropInfo) { buffer.showDropLine(at: nil) }

        /// The files are read here, and not while the pointer moves.
        func performDrop(info: DropInfo) -> Bool {
            let target = CanvasNotePictureTarget(
                card: card, before: buffer.dropOffset(at: NSEvent.mouseLocation))
            buffer.showDropLine(at: nil)
            let files = info.itemProviders(for: [.fileURL])
            let pictures = files.isEmpty ? info.itemProviders(for: [.png, .tiff]) : []
            guard !files.isEmpty || !pictures.isEmpty else { return false }
            let boardID = board.id
            let session = session
            Task {
                if files.isEmpty {
                    var data: [Data] = []
                    for provider in pictures.prefix(CanvasNotePictureFiles.maximumAtOnce) {
                        let type =
                            provider.hasItemConformingToTypeIdentifier(UTType.png.identifier)
                            ? UTType.png : UTType.tiff
                        if let item = await Self.data(provider, type) { data.append(item) }
                    }
                    await session.addNotePictures(data, to: target, on: boardID)
                } else {
                    var urls: [URL] = []
                    for provider in files {
                        guard let data = await Self.data(provider, .fileURL),
                            let url = URL(dataRepresentation: data, relativeTo: nil),
                            url.isFileURL
                        else { continue }
                        urls.append(url)
                    }
                    await session.addNotePictures(files: urls, to: target, on: boardID)
                }
            }
            return true
        }

        private static func data(_ provider: NSItemProvider, _ type: UTType) async -> Data? {
            await withCheckedContinuation { continuation in
                _ = provider.loadDataRepresentation(for: type) { data, _ in
                    continuation.resume(returning: data)
                }
            }
        }
    }
}
