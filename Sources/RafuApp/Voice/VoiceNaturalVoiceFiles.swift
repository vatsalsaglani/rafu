import Foundation
import Observation
import RafuCore
import Synchronization

/// Where the files of the natural voice are, in the app data of Rafu:
/// `Voice/Models/supertonic-3/<revision>/`.
nonisolated struct VoiceNaturalVoiceInstall: Sendable {
    static let folderName = VoiceNaturalVoiceCatalog.localFolderName

    let modelsRoot: URL
    var revision = VoiceNaturalVoiceCatalog.revision
    var files = VoiceNaturalVoiceCatalog.files

    static var live: VoiceNaturalVoiceInstall {
        VoiceNaturalVoiceInstall(
            modelsRoot: RafuAppIdentity.current.applicationSupportRoot()
                .appending(path: "Voice", directoryHint: .isDirectory)
                .appending(path: "Models", directoryHint: .isDirectory))
    }

    /// The model folder for the helper, or nil when the install is not there or
    /// not complete. It reads one small file.
    var folder: URL? {
        let folder =
            modelsRoot
            .appending(path: Self.folderName, directoryHint: .isDirectory)
            .appending(path: revision, directoryHint: .isDirectory)
        return MeetingModelInstallFiles.isVerifiedInstall(folder: folder, revision: revision)
            ? folder : nil
    }
}

/// The full text of the licence of Supertonic 3, which the app has, so that
/// the user can read it before the download. In the app bundle, or in the
/// checkout for `swift run` and `swift test`.
nonisolated enum VoiceNaturalVoiceLicence {
    static let fileName = "BigScience-Open-RAIL-M.txt"

    @concurrent
    static func text() async -> String {
        let folder = "Licences"
        let bundled = Bundle.main.url(forResource: folder, withExtension: nil)
        let url =
            bundled
            ?? URL(filePath: FileManager.default.currentDirectoryPath)
            .appending(path: "Resources/\(folder)", directoryHint: .isDirectory)
        return (try? String(contentsOf: url.appending(path: fileName), encoding: .utf8))
            ?? "\(VoiceNaturalVoiceCatalog.licenseName)\n\(VoiceNaturalVoiceCatalog.licenseURL)\n"
    }
}

/// The files of the natural voice, for Settings ▸ Voice. Only `startDownload()`
/// downloads, and only the button of the licence window calls it.
@MainActor
@Observable
final class VoiceNaturalVoiceFiles {
    nonisolated enum State: Hashable, Sendable {
        /// Rafu has not looked yet.
        case looking
        case notInstalled
        /// 0...1 of the bytes.
        case downloading(Double)
        case checking
        /// The files are there, and the helper loads them for the first time.
        case preparing
        case installed
        case failed(MeetingModelInstallFailure)

        var hasFiles: Bool { self == .installed || self == .preparing }
    }

    static let shared = VoiceNaturalVoiceFiles(install: .live)

    private(set) var state = State.looking
    /// The voice of the last session, or of the first load.
    var health: VoiceNaturalSpeaker.Health?

    @ObservationIgnored private let install: VoiceNaturalVoiceInstall
    @ObservationIgnored private let transport: any MeetingModelTransport
    @ObservationIgnored private let suiteName: String?
    @ObservationIgnored private let warmUp: (URL) async -> Bool
    @ObservationIgnored private var job: Task<Void, Never>?

    /// - Parameter warmUp: loads the voice one time. False when it cannot.
    init(
        install: VoiceNaturalVoiceInstall,
        transport: any MeetingModelTransport = URLSessionMeetingModelTransport(),
        suiteName: String? = nil,
        warmUp: @escaping (URL) async -> Bool = VoiceNaturalVoiceFiles.loadOnce
    ) {
        self.install = install
        self.transport = transport
        self.suiteName = suiteName
        self.warmUp = warmUp
    }

    /// Looks, and downloads nothing.
    func refresh() async {
        guard job == nil else { return }
        let hasFiles = await Self.look(install)
        // The user can start a download in the meantime.
        guard job == nil else { return }
        // The reason of a failure stays until the files are there.
        if case .failed = state, !hasFiles { return }
        state = hasFiles ? .installed : .notInstalled
    }

    @concurrent
    private nonisolated static func look(_ install: VoiceNaturalVoiceInstall) async -> Bool {
        install.folder != nil
    }

    /// The task is for tests. The download goes on when Settings closes.
    @discardableResult
    func startDownload() -> Task<Void, Never> {
        if let job { return job }
        state = .downloading(0)
        health = nil
        let job = Task {
            await download()
            self.job = nil
        }
        self.job = job
        return job
    }

    func cancelDownload() {
        // After the check the files stay, and the first load goes on.
        switch state {
        case .downloading, .checking: job?.cancel()
        default: break
        }
    }

    /// Deletes the files. A natural voice that was selected becomes the
    /// standard voice of macOS.
    func remove() async {
        guard job == nil else { return }
        let folder = install.modelsRoot.appending(path: VoiceNaturalVoiceInstall.folderName)
        await Self.delete(folder)
        if VoiceNaturalVoiceCatalog.isNatural(savedID: savedID) {
            defaults.removeObject(forKey: VoicePreferences.localVoiceIDKey)
        }
        health = nil
        state = await Self.look(install) ? .installed : .notInstalled
    }

    @concurrent
    private nonisolated static func delete(_ folder: URL) async {
        try? FileManager.default.removeItem(at: folder)
    }

    private func download() async {
        let catalog = VoiceNaturalVoiceCatalog.self
        let job = ModelInstallJob(
            name: VoiceNaturalVoiceInstall.folderName, revision: install.revision,
            files: install.files, licenseText: await VoiceNaturalVoiceLicence.text(),
            noticeText: catalog.attribution + "\n", modelsRoot: install.modelsRoot,
            transport: transport)
        let progress = VoiceDownloadProgress(total: install.files.reduce(0) { $0 + $1.bytes })
        let outcome = await job.run(
            onBytes: { count in
                guard let part = progress.add(count) else { return }
                Task { @MainActor in self.progressed(part) }
            },
            onVerify: { Task { @MainActor in self.startsCheck() } })
        switch outcome {
        case .cancelled: state = .notInstalled
        case .failed(let failure, _, _): state = .failed(failure)
        case .installed:
            state = .preparing
            // The user asked for this voice with the click. Another voice that
            // he selected before stays.
            if savedID.isEmpty, let mira = catalog.voice(id: catalog.defaultVoiceID) {
                defaults.set(catalog.savedID(mira), forKey: VoicePreferences.localVoiceIDKey)
            }
            if let folder = install.folder, await !warmUp(folder) { health = .stopped }
            state = .installed
        }
    }

    /// The values come from other threads, so one can be late.
    private func progressed(_ part: Double) {
        guard case .downloading(let old) = state else { return }
        state = .downloading(max(old, part))
    }

    private func startsCheck() {
        if case .downloading = state { state = .checking }
    }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    private var savedID: String {
        defaults.string(forKey: VoicePreferences.localVoiceIDKey) ?? ""
    }

    /// Core ML prepares the files one time for this Mac and this version of
    /// Rafu: some seconds that the first session then does not need.
    nonisolated static func loadOnce(_ folder: URL) async -> Bool {
        let speaker = VoiceNaturalSpeaker(
            modelFolder: folder.path(percentEncoded: false),
            voiceID: VoiceNaturalVoiceCatalog.defaultVoiceID,
            helperURL: MeetingWorkerProcess.bundledHelperURL())
        await speaker.start()
        let isReady = await speaker.waitUntilReady()
        await speaker.close()
        return isReady
    }
}

/// Adds the bytes and gives a new part when it moved by 0.5 %.
private nonisolated final class VoiceDownloadProgress: Sendable {
    private let total: Int64
    private let state = Mutex((bytes: Int64(0), part: 0.0))

    init(total: Int64) { self.total = max(1, total) }

    func add(_ count: Int64) -> Double? {
        state.withLock { state in
            state.bytes += count
            let part = min(1, Double(state.bytes) / Double(total))
            guard part - state.part >= 0.005 || (part == 1 && state.part < 1) else { return nil }
            state.part = part
            return part
        }
    }
}
