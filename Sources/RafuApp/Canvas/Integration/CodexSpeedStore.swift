import Foundation
import Observation
import RafuCore

/// The speeds of the Codex models, from the list that Codex keeps on this Mac.
/// It reads the list of the default Codex folder, and only when it changed.
@Observable
@MainActor
final class CodexSpeedStore {
    static let shared = CodexSpeedStore()

    /// Tests set this for one task tree instead of the shared instance.
    @TaskLocal static var override: CodexSpeedStore?

    static var current: CodexSpeedStore { override ?? shared }

    private(set) var catalog: CodexSpeedCatalog
    @ObservationIgnored private let codexHome: URL?
    @ObservationIgnored private var stamp: ChatFileStamp?

    init(codexHome: URL = AgentHistoryLocations.resolve().codexHomeDirectory) {
        self.codexHome = codexHome
        catalog = .empty
    }

    /// A fixed list that reads no file.
    init(catalog: CodexSpeedCatalog) {
        codexHome = nil
        self.catalog = catalog
    }

    func refresh() async {
        guard let codexHome else { return }
        let now = ChatFileStamp.read(CodexSpeedCatalog.file(in: codexHome))
        guard now == nil || now != stamp else { return }
        let loaded = await CodexSpeedCatalog.load(codexHome: codexHome)
        stamp = now
        if loaded != catalog { catalog = loaded }
    }
}
