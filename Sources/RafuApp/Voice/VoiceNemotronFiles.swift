import Foundation
import Observation
import RafuCore

/// The files of Nemotron English for Settings ▸ Voice. Meetings and Voice share
/// one install: the same folder, and the same installer object, so that two
/// downloads cannot meet. Only `startDownload()` downloads, and only the button
/// of the row calls it. Settings ▸ Meetings removes the files.
@MainActor
@Observable
final class VoiceNemotronFiles {
    static let model = MeetingModelID.nemotronEnglish1120
    nonisolated static var entry: MeetingModelCatalogEntry {
        MeetingModelCatalog.entry(for: .nemotronEnglish1120)
    }

    static let shared = VoiceNemotronFiles {
        MeetingsFeatureFactory.shared.resolve().modelInstaller
    }

    /// `nil` before Rafu looked.
    private(set) var state: MeetingModelInstallState?
    /// The recognition of the session that is open, or `.stopped` from the last
    /// one.
    var health: VoiceWorkerSession.Health?

    var isInstalled: Bool { state?.isInstalled == true }

    /// The helper of a voice session has the files open.
    var isInUse: Bool { health == .preparing || health == .ready }

    @ObservationIgnored private let findInstaller: () -> (any MeetingModelInstalling)?

    init(installer: @escaping () -> (any MeetingModelInstalling)?) { findInstaller = installer }

    /// The model folder for the helper, or nil when the install is not there or
    /// not complete. It reads one small file.
    nonisolated static func installedFolder(
        modelsRoot: URL = MeetingModelInstaller.defaultModelsRoot()
    ) -> URL? {
        let folder = MeetingModelInstallFiles.installFolder(modelsRoot: modelsRoot, entry: entry)
        return MeetingModelInstallFiles.isVerifiedInstall(folder: folder, entry: entry)
            ? folder : nil
    }

    /// Follows the state while the row shows, and downloads nothing.
    func follow() async {
        guard let installer = findInstaller() else { return }
        for await state in installer.stateUpdates(for: Self.model) { self.state = state }
    }

    /// The task is for tests. The download goes on when Settings closes.
    @discardableResult
    func startDownload() -> Task<Void, Never>? {
        guard let installer = findInstaller() else { return nil }
        health = nil
        return Task { _ = await installer.install(Self.model) }
    }

    @discardableResult
    func cancelDownload() -> Task<Void, Never>? {
        guard let installer = findInstaller() else { return nil }
        return Task { await installer.cancelInstall(Self.model) }
    }
}
