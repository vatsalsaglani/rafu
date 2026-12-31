import Observation

/// The files of macOS for English speech recognition, for Settings ▸ Voice.
/// Meetings uses the same ones. Only `download()` starts a download, and only a
/// click calls it.
@MainActor
@Observable
final class VoiceSpeechFiles {
    nonisolated enum State: Hashable, Sendable {
        /// Rafu has not looked yet.
        case checking
        case installed
        case missing
        /// 0...1 of the download that Rafu asked for.
        case downloading(Double)
        /// Another part of macOS or another app downloads them.
        case systemDownloads
        case failed
        case unsupported

        /// Rafu looked, and Apple speech cannot hear now.
        var isMissing: Bool { self != .checking && self != .installed }
    }

    static let shared = VoiceSpeechFiles(
        status: {
            guard #available(macOS 26, *) else { return .unsupported }
            return await SystemAppleSpeechAnalyzer().assetStatus()
        },
        install: { progress in
            guard #available(macOS 26, *) else { return }
            try await SystemAppleSpeechAnalyzer().installSystemAssets(onProgress: progress)
        })

    private(set) var state = State.checking

    @ObservationIgnored private let status: () async -> AppleSpeechAssetStatus
    @ObservationIgnored private let install:
        (@escaping @Sendable (Double) -> Void) async throws -> Void
    @ObservationIgnored private var download: Task<Void, Never>?

    init(
        status: @escaping () async -> AppleSpeechAssetStatus,
        install: @escaping (@escaping @Sendable (Double) -> Void) async throws -> Void
    ) {
        self.status = status
        self.install = install
    }

    /// Looks, and downloads nothing.
    func refresh() async {
        guard download == nil else { return }
        let new = Self.state(of: await status())
        // The user can start a download in the meantime.
        guard download == nil else { return }
        // The reason of a failure stays until the files are there.
        if state != .failed || new != .missing { state = new }
    }

    /// The task is for tests. The download goes on when Settings closes.
    @discardableResult
    func startDownload() -> Task<Void, Never> {
        if let download { return download }
        state = .downloading(0)
        let task = Task {
            do {
                try await install { part in Task { @MainActor in self.progressed(part) } }
                let new = Self.state(of: await status())
                state = new == .missing ? .failed : new
            } catch {
                state = .failed
            }
            download = nil
        }
        download = task
        return task
    }

    /// The values come from other threads, so one can be late.
    private func progressed(_ part: Double) {
        guard case .downloading(let old) = state, part.isFinite else { return }
        state = .downloading(min(1, max(old, part)))
    }

    private nonisolated static func state(of status: AppleSpeechAssetStatus) -> State {
        switch status {
        case .installed: .installed
        case .needsSystemDownload: .missing
        case .downloading: .systemDownloads
        case .unsupported: .unsupported
        }
    }
}
