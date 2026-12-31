import RafuCore
import SwiftUI

/// Settings ▸ Ensemble: what agents may do on the board, images from the web
/// and haptics. The picture stays in view and shows what each choice does.
struct EnsembleSettingsPage: View {
    @State private var preview: SettingsPreviewModel
    private let images: RemoteImageTrustModel
    private let views: ChatRichViews
    private let folders: ChatSharedFolderList
    private let check: ChatViewCheckSwitch

    init(
        images: RemoteImageTrustModel = .shared, views: ChatRichViews = .shared,
        folders: ChatSharedFolderList = .shared, check: ChatViewCheckSwitch = .shared,
        preview: SettingsPreviewModel = SettingsPreviewModel()
    ) {
        self.images = images
        self.views = views
        self.folders = folders
        self.check = check
        _preview = State(initialValue: preview)
    }

    var body: some View {
        SettingsPage(.ensemble) {
            EnsembleRulesSettingsSection()
            ImageTrustSettingsSection(model: images)
            // The picture does not show the rest, thus it must not say "Preview".
            Group {
                SavedViewsSettingsSection(views: views, check: check)
                SharedPictureFoldersSettingsSection(list: folders)
                EnsembleHapticsSettingsSection()
            }
            .environment(nil as SettingsPreviewModel?)
        } picture: {
            SmallEnsemblePicture(images: images)
        }
        .environment(preview)
    }
}

/// The haptics of the board.
struct EnsembleHapticsSettingsSection: View {
    @AppStorage(RafuHaptics.canvasHapticsDefaultsKey) private var canvasHapticsEnabled = true

    var body: some View {
        SettingsSection("Feel") {
            SettingsSwitchRow(
                .haptics, isOn: $canvasHapticsEnabled,
                text: EnsembleSettingsPresentation.haptics(canvasHapticsEnabled))
        }
    }
}

/// The one sentence of each row, for each state.
nonisolated enum EnsembleSettingsPresentation {
    /// "Off, Ask or Allow".
    static var agentControlValue: String {
        CanvasAgentControlMode.allCases.map(\.title).formatted(
            .list(type: .or).locale(Locale(identifier: "en_GB")))
    }

    static let agentControl = "In the header of each Ensemble."

    static func channelPrompt(_ isOn: Bool) -> String {
        isOn
            ? "Only in an Ensemble set to Allow. Rafu presses Return one time."
            : "You answer it each time."
    }

    static func antigravityTrust(_ isOn: Bool) -> String {
        isOn
            ? "Rafu presses Return one time. In an Ensemble, only when it is set to Allow."
            : "You answer it each time."
    }

    static func fullAccess(_ isOn: Bool) -> String {
        isOn ? "Rafu asks you each time." : "Rafu refuses each request."
    }

    static func webImages(_ mode: CanvasRemoteImageMode) -> String {
        switch mode {
        case .off: "Views show a placeholder."
        case .ask: "One time for each Ensemble."
        case .always: "From each public https host."
        }
    }

    static func trustedImageHosts(isEmpty: Bool) -> String {
        isEmpty ? "None yet." : "They load with no question."
    }

    static func sharedPictureFolders(isEmpty: Bool) -> String {
        isEmpty ? "None yet. You add one on a picture in Chat." : "Their pictures show at once."
    }

    /// Nil while Rafu counts them.
    static func savedViews(_ count: Int?) -> String? {
        switch count {
        case nil: nil
        case 0: "None yet."
        case 1: "1 view that an agent made for a reply."
        case let count?: "\(count.formatted()) views that agents made for replies."
        }
    }

    static func correctViews(_ isOn: Bool, areViewsOn: Bool) -> String {
        guard areViewsOn else { return "Views in replies are off in Appearance." }
        return isOn
            ? "When Rafu cannot draw a view, the agent writes it again at once."
            : "When Rafu cannot draw a view, you see its text and the reason."
    }

    static let deleteSavedViews =
        "This deletes the views that agents made for their replies, in all Ensembles: tables, charts and forms. The conversations, the text of each reply, and the views on your boards stay. You cannot undo this."

    static func haptics(_ isOn: Bool) -> String? {
        isOn
            ? "A tap when a card snaps to a guide, a link port, its smallest size or 100% zoom."
            : nil
    }

    /// The value of a link row.
    static func value(_ isOn: Bool) -> String { isOn ? "On" : "Off" }
}
