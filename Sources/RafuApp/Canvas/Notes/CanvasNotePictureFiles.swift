import Foundation
import ImageIO
import RafuCore
import UniformTypeIdentifiers

/// The pictures of notes as files: `RafuAttachmentStore` with its own folder,
/// `.rafu/ensemble-assets` in the workspace, and its own limits. A note holds
/// only the short path, so each agent program can read the file.
///
/// A picture in use never goes away to make room: a full folder refuses the
/// new one. Rafu removes a file only when it made the file in this run, no note
/// has it any more, and Undo cannot bring it back, because the note itself is
/// gone from memory (`noteClosed`). A file that is still there after a crash
/// or a quit stays: a saved board could use it.
@MainActor
final class CanvasNotePictureFiles {
    static let shared = CanvasNotePictureFiles()

    nonisolated static let folder = CanvasAssetImporter.defaultFolder
    nonisolated static let policy = RafuAttachmentPolicy(
        maximumFileBytes: CanvasAssetImporter.maxFileBytes,
        maximumTotalBytes: 500 * 1_024 * 1_024, maximumFileCount: 500, whenFull: .refuse)
    /// The most pictures that one paste or drop adds.
    nonisolated static let maximumAtOnce = 20

    private struct Made {
        let root: URL
        /// Each note that had the picture in this run.
        var notes: Set<UUID>
        /// A copy of the text is in a place that Rafu does not follow.
        var isKept = false
    }

    private let policy: RafuAttachmentPolicy
    private var stores: [URL: RafuAttachmentStore] = [:]
    private var made: [String: Made] = [:]

    init(policy: RafuAttachmentPolicy = CanvasNotePictureFiles.policy) { self.policy = policy }

    // MARK: Save

    /// Checks the pictures, saves them all or none, and gives their paths in
    /// the workspace.
    func save(_ sources: [MarkdownImageSource], root: URL, note: UUID) async throws -> [String] {
        let folder = try await Self.prepareFolder(root: root)
        let root = root.resolvingSymlinksInPath().standardizedFileURL
        let store = stores[root] ?? RafuAttachmentStore(root: folder, policy: policy)
        stores[root] = store
        var paths: [String] = []
        do {
            for source in sources.prefix(Self.maximumAtOnce) {
                let (data, type) = try await Self.checked(source)
                let url = try await store.save(data, fileExtension: type)
                let path = Self.folder + "/" + url.lastPathComponent
                paths.append(path)
                made[path] = Made(root: root, notes: [note])
            }
        } catch {
            await remove(paths)
            throw error
        }
        return paths
    }

    /// The folder in the workspace, with no way out of it through a link.
    @concurrent
    nonisolated private static func prepareFolder(root: URL) async throws -> URL {
        let base = root.resolvingSymlinksInPath().standardizedFileURL
        let folder = try CanvasAssetImporter.preparedFolder(Self.folder, base: base)
        // A link inside the workspace would put the file at another path than
        // the one in the note.
        guard folder.path == base.appending(path: Self.folder).path else {
            throw CanvasAssetImporter.ImportError.folderOutsideWorkspace
        }
        return folder
    }

    /// PNG, JPEG, GIF and WebP stay as they are, because agent programs read
    /// them. Each other form becomes PNG.
    @concurrent
    nonisolated private static func checked(_ source: MarkdownImageSource) async throws -> (
        Data, String
    ) {
        let data =
            switch source {
            case .imageData(let data): data
            case .fileURL(let url): try CanvasAssetImporter.boundedRead(url)
            }
        try Task.checkCancellation()
        // Checks the size in pixels before it decodes.
        let png = try MarkdownImageAssetWriter.validatedPNG(from: data)
        let type =
            CGImageSourceCreateWithData(data as CFData, nil)
            .flatMap { CGImageSourceGetType($0) as String? }.flatMap { UTType($0) }
        return switch type {
        case .jpeg?: (data, "jpg")
        case .gif?: (data, "gif")
        case .webP?: (data, "webp")
        default: (png, "png")
        }
    }

    // MARK: Clean-up

    /// The note has these paths now, so no other note can take them away.
    func noteHas(_ paths: Set<String>, note: UUID) {
        for path in paths where made[path]?.notes.contains(note) == false {
            made[path]?.notes.insert(note)
        }
    }

    /// The text goes to a file or a board that Rafu does not follow.
    func keep(in texts: [String]) {
        for path in made.keys where texts.contains(where: { $0.contains(path) }) {
            made[path]?.isKept = true
        }
    }

    /// The note is gone from memory with its Undo steps. `text` is what was
    /// saved, or nil when the note itself was deleted. `others` gives the text
    /// of the boards that are saved or open, or nil when that is not known.
    func noteClosed(
        _ note: UUID, text: String?, others: @escaping @MainActor () async -> [String]?
    ) {
        let left = text.map { CanvasNotePictureEdits.paths(in: $0, folder: Self.folder) } ?? []
        for path in left { made[path] = nil }
        let unused = made.filter { $0.value.notes == [note] && !$0.value.isKept }
        guard !unused.isEmpty else { return }
        cleanUp = Task { [cleanUp] in
            await cleanUp?.value
            // Boards that cannot be read: a file could be in use, so all stay.
            guard let texts = await others() else { return }
            await remove(
                unused.keys.filter { path in
                    made[path]?.notes == [note] && made[path]?.isKept == false
                        && !texts.contains { $0.contains(path) }
                })
        }
    }

    /// The last clean-up, for a test.
    private(set) var cleanUp: Task<Void, Never>?

    /// Removes files that this run made.
    func remove(_ paths: some Sequence<String>) async {
        for path in paths {
            guard let item = made.removeValue(forKey: path) else { continue }
            let folder = item.root.appending(path: Self.folder)
            let name = (path as NSString).lastPathComponent
            try? await stores[item.root]?.remove([
                folder.appending(path: name).path(percentEncoded: false)
            ])
        }
    }

    // MARK: Words

    nonisolated static func reason(_ error: any Error) -> String {
        switch error {
        case RafuAttachmentError.tooLarge(let limit):
            "This picture is larger than \(limit / 1_048_576) MiB. Rafu did not add it."
        case RafuAttachmentError.full:
            "The picture folder of this workspace is full. Remove files that you do not need from \(folder)."
        case RafuAttachmentError.unsafeFolder,
            CanvasAssetImporter.ImportError.folderOutsideWorkspace:
            "The folder \(folder) is a link or belongs to another user. Rafu did not add the picture."
        case is RafuAttachmentError: "Rafu could not save the picture."
        default: error.localizedDescription
        }
    }
}
