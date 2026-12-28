import AppKit
import Observation

/// The decoded pictures of one note while it is on the screen, for both modes.
/// Each one is a lease of the image pool of the workspace, so all pictures
/// together have one limit.
@Observable
final class CanvasNotePictureImages {
    private(set) var images: [String: NSImage] = [:]
    /// Paths with no picture that Rafu can show.
    private(set) var failed: Set<String> = []
    /// Pictures that the user added now: they come in with a short motion.
    @ObservationIgnored var fresh: Set<String> = []
    /// How many pictures the note has. More pictures have fewer pixels each.
    @ObservationIgnored var count = 1
    /// Edit mode draws again.
    @ObservationIgnored var changed: () -> Void = {}
    @ObservationIgnored private var leases: [CanvasImagePool.Lease] = []
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var root: URL?
    @ObservationIgnored private weak var pool: CanvasImagePool?
    @ObservationIgnored private var sample: NSImage?

    /// The bytes that the pictures of one note share: half of the pool.
    nonisolated static let budget = 4 * 1_024 * 1_024

    /// `sample` stands for each file; then no file is read.
    func use(root: URL?, pool: CanvasImagePool, sample: NSImage?) {
        self.root = root
        self.pool = pool
        self.sample = sample
    }

    /// The longer side of each picture.
    nonisolated static func pixels(count: Int) -> Int {
        min(1_024, max(160, Int((Double(budget) / 4 / Double(max(1, count))).squareRoot())))
    }

    /// `isNeeded` starts to read the file, with `minimumPixels` or more at its
    /// longer side.
    func image(
        for picture: CanvasNotePicture, isNeeded: Bool = false, minimumPixels: Int = 0
    ) -> NSImage? {
        guard !picture.path.isEmpty else { return nil }
        if let sample { return sample }
        if let image = images[picture.path] { return image }
        if isNeeded { load(picture, minimumPixels) }
        return nil
    }

    private func load(_ picture: CanvasNotePicture, _ minimum: Int) {
        let path = picture.path
        guard tasks[path] == nil, !failed.contains(path), let root, let pool else { return }
        let pixels = max(minimum, Self.pixels(count: count))
        tasks[path] = Task { [weak self] in
            var lease: CanvasImagePool.Lease?
            if let file = picture.file(baseURL: CanvasNoteLink.baseURL(for: root), root: root) {
                lease = try? await Self.lease(file, root, pixels, pool)
            }
            guard !Task.isCancelled, let self else { return }
            tasks[path] = nil
            if let lease {
                leases.append(lease)
                images[path] = lease.image
            } else {
                failed.insert(path)
            }
            changed()
        }
    }

    /// A full pool gives a smaller picture before it gives none.
    private static func lease(
        _ file: String, _ root: URL, _ pixels: Int, _ pool: CanvasImagePool
    ) async throws -> CanvasImagePool.Lease {
        do {
            return try await pool.load(path: file, root: root, pixels: pixels)
        } catch CanvasError.capacity {
            return try await pool.load(path: file, root: root, pixels: pixels / 3)
        }
    }

    /// The note left the screen.
    func releaseAll() {
        for task in tasks.values { task.cancel() }
        tasks = [:]
        leases = []
        if !images.isEmpty { images = [:] }
        if !failed.isEmpty { failed = [] }
        fresh = []
    }
}
