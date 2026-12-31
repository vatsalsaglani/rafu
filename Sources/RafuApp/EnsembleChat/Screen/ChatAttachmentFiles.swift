import Foundation
import RafuCore

/// The one folder of pasted pictures and long quotes for the chat, and the files in
/// it that are in use now. A file that the user dropped stays where it is.
@MainActor
final class ChatAttachmentFiles {
    static let shared = ChatAttachmentFiles(root: defaultRoot, queue: .shared)

    nonisolated static let policy = RafuAttachmentPolicy(
        maximumFileBytes: MarkdownImagePastePolicy.maximumImageBytes,
        maximumTotalBytes: 500 * 1_024 * 1_024, maximumFileCount: 500,
        maximumAge: 30 * 24 * 3_600, whenFull: .removeOldest)

    private struct Composer { weak var model: ChatScreenModel? }

    let root: URL
    private let store: RafuAttachmentStore
    private let queue: ChatSendQueue
    private var composers: [Composer] = []
    private var hasSwept = false

    init(root: URL, queue: ChatSendQueue) {
        self.root = root
        store = RafuAttachmentStore(root: root, policy: Self.policy)
        self.queue = queue
    }

    /// `Application Support/<app>/Attachments`. A process with no app bundle, for
    /// example a test, gets a temporary folder.
    private static var defaultRoot: URL {
        let identity = RafuAppIdentity.current
        let base =
            Bundle.main.bundleIdentifier == identity.bundleIdentifier
            ? identity.applicationSupportRoot()
            : FileManager.default.temporaryDirectory.appending(
                path: "rafu-\(UUID().uuidString)", directoryHint: .isDirectory)
        return base.appending(path: "Attachments", directoryHint: .isDirectory)
    }

    /// The files of `model` stay in the folder while its message field has them.
    func keepFiles(of model: ChatScreenModel) {
        composers.removeAll { $0.model == nil }
        guard !composers.contains(where: { $0.model === model }) else { return }
        composers.append(Composer(model: model))
    }

    var pathsInUse: Set<String> {
        composers.reduce(into: queue.attachmentPaths) { paths, composer in
            paths.formUnion(composer.model?.files.given.map(\.path) ?? [])
            paths.formUnion(composer.model?.quotes.given.compactMap(\.filePath) ?? [])
        }
    }

    /// Checks the picture and saves it as PNG.
    func save(picture: Data) async throws -> ChatAttachmentRef {
        let png = try await Self.png(picture)
        let url = try await store.save(png, fileExtension: "png", keeping: pathsInUse)
        guard
            let ref = ChatAttachmentRef(
                path: url.path(percentEncoded: false), kind: .image, byteCount: Int64(png.count))
        else { throw RafuAttachmentError.cannotWrite }
        return ref
    }

    /// Saves a quote that does not go in the line: see `ChatQuoteLine.canBeInLine`.
    func save(quote text: String) async throws -> String {
        try await store.save(quote: text, keeping: pathsInUse).path(percentEncoded: false)
    }

    /// Removes the old files, one time for each run of Rafu. The first chat
    /// calls it, because a user who never opens Chat has no such files.
    func sweepOnce() {
        guard !hasSwept else { return }
        hasSwept = true
        let paths = pathsInUse
        Task { [store] in try? await store.sweep(keeping: paths) }
    }

    @concurrent
    nonisolated private static func png(_ data: Data) async throws -> Data {
        try MarkdownImageAssetWriter.validatedPNG(from: data)
    }

    /// The words for an error of `save`.
    nonisolated static func reason(_ error: any Error) -> String {
        switch error {
        case let error as MarkdownImageAssetError:
            error.errorDescription ?? "Rafu could not read the pasted image."
        case RafuAttachmentError.tooLarge(let limit):
            "This picture is larger than \(limit / 1_048_576) MiB as PNG. Save it as a file, then add the file."
        case RafuAttachmentError.full:
            "The folder for pasted pictures is full of files that wait to be sent."
        default: "Rafu could not save the pasted picture."
        }
    }
}
