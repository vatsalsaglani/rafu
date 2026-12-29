import RafuCore
import SwiftUI

/// Settings ▸ General: about, updates, files and Markdown. Each section with a
/// picture owns the preview of that picture.
struct GeneralSettingsPage: View {
    private let updates: AppUpdateStore
    private let filesPreview: SettingsPreviewModel

    /// The parameters are for tests and pictures.
    init(updates: AppUpdateStore = .shared, filesPreview: SettingsPreviewModel? = nil) {
        self.updates = updates
        self.filesPreview = filesPreview ?? SettingsPreviewModel()
    }

    var body: some View {
        SettingsPage(.general) {
            GeneralAboutSection()
            AppUpdateSettingsSection(store: updates)
            GeneralFilesSection(preview: filesPreview)
            MarkdownImageSettingsSection()
        }
    }
}

/// The one sentence of each row, for each state.
nonisolated enum GeneralSettingsPresentation {
    static let about = "Focused repository mending, native to macOS."

    static func commandLineTool(_ name: String) -> String { "\(name), in the app" }

    static func automaticUpdates(_ isOn: Bool) -> String {
        isOn ? "One time each day." : "Only when you ask."
    }

    static let availableUpdate = "Install is your choice."

    static func checkNow(version: String, isBusy: Bool) -> String {
        isBusy ? "A check or an install is in progress." : "You have version \(version)."
    }

    /// Why the update rows are off. `nil`: Rafu can update itself.
    static func updateReason(isRunning: Bool, explanation: String?) -> String? {
        isRunning ? nil : explanation ?? "The updater did not start."
    }

    static func colouredFileIcons(_ isOn: Bool) -> String? {
        isOn ? "In the Files list and in tabs." : nil
    }

    static let imageFolder = "Beside the Markdown file."
    static let imageFolderRefused =
        "Use a relative folder without “..”, for example assets or ${name}.assets."
}

private struct GeneralAboutSection: View {
    var body: some View {
        SettingsSection(SettingsRowID.about.info.section) {
            SettingsRow(.about, title: "\(RafuBuildInformation.appName) રફૂ") {
                SettingsValueText(GeneralSettingsPresentation.about)
            }
            SettingsRow(.version) { SettingsValueText(RafuBuildInformation.version) }
            SettingsRow(.commandLineTool) {
                SettingsValueText(
                    GeneralSettingsPresentation.commandLineTool(RafuBuildInformation.cliName))
            }
        }
    }
}

private struct GeneralFilesSection: View {
    @AppStorage("showsProcessMemory") private var showsProcessMemory = false
    @AppStorage(FileIconProvider.colouredFileIconsKey) private var colouredFileIcons = false
    @State private var preview: SettingsPreviewModel

    init(preview: SettingsPreviewModel) {
        _preview = State(initialValue: preview)
    }

    var body: some View {
        SettingsSection(
            SettingsRowID.colouredFileIcons.info.section, picturePlace: .beside
        ) {
            SettingsSwitchRow(
                .colouredFileIcons, isOn: $colouredFileIcons,
                text: GeneralSettingsPresentation.colouredFileIcons(colouredFileIcons))
            SettingsSwitchRow(.processMemory, isOn: $showsProcessMemory)
        } picture: {
            FilesPicture(showsColours: colouredFileIcons, showsMemory: showsProcessMemory)
        }
        .environment(preview)
    }
}
