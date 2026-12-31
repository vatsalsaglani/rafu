import Foundation
import RafuCore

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
