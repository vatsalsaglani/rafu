import RafuCore
import SwiftUI

/// Settings ▸ Ensemble: what agents may do on the board, images from the web
/// and haptics. The picture stays in view and shows what each choice does.
struct EnsembleSettingsPage: View {
    @State private var preview: SettingsPreviewModel
    private let images: RemoteImageTrustModel

    init(
        images: RemoteImageTrustModel = .shared,
        preview: SettingsPreviewModel = SettingsPreviewModel()
    ) {
        self.images = images
        _preview = State(initialValue: preview)
    }

    var body: some View {
        SettingsPage(.ensemble) {
            EnsembleRulesSettingsSection()
            ImageTrustSettingsSection(model: images)
            // The picture does not show haptics, thus it must not say "Preview".
            EnsembleHapticsSettingsSection()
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

    static func haptics(_ isOn: Bool) -> String? {
        isOn
            ? "A tap when a card snaps to a guide, a link port, its smallest size or 100% zoom."
            : nil
    }

    /// The value of a link row.
    static func value(_ isOn: Bool) -> String { isOn ? "On" : "Off" }
}
