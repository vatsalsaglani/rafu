import AppKit
import RafuCore

/// The content folders of the What's New window: `Resources/WhatsNew/<version>/`
/// with `whats-new.json`, and the pictures in `indigo/` and `khadi/`. In the app
/// bundle, or in the checkout for `swift run` and `swift test` (see
/// `OnboardingAssetCatalog`).
nonisolated struct WhatsNewAssets: Sendable {
    let folder: URL

    static let bundled = WhatsNewAssets(
        folder: {
            let name = "WhatsNew"
            if let url = Bundle.main.url(forResource: name, withExtension: nil) { return url }
            return URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appending(path: "Resources/\(name)", directoryHint: .isDirectory)
        }())

    /// The versions that have content, in no order.
    func versions() -> [String] {
        let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
        return (names ?? []).filter { name in
            SemanticVersion(name) != nil
                && FileManager.default.fileExists(atPath: contentURL(name).path)
        }
    }

    func content(of version: String) -> WhatsNewContent? {
        guard let file = try? FileHandle(forReadingFrom: contentURL(version)) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: WhatsNewContent.maximumBytes + 1) else {
            return nil
        }
        return try? WhatsNewContent.decode(data)
    }

    func stillURL(_ name: String, version: String, grade: OnboardingGrade) -> URL {
        folder.appending(path: "\(version)/\(grade.rawValue)/\(name).jpg")
    }

    private func contentURL(_ version: String) -> URL {
        folder.appending(path: "\(version)/\(WhatsNewContent.fileName)")
    }
}
