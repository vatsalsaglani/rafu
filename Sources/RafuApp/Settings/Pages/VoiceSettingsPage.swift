import SwiftUI

/// Settings ▸ Voice: talk to Rafu, what goes to OpenAI, and the cost.
struct VoiceSettingsPage: View {
    private let system: VoiceSettingsSystem
    private let pathPreview: SettingsPreviewModel
    private let costPreview: SettingsPreviewModel

    /// The parameters are for tests and pictures.
    init(
        system: VoiceSettingsSystem = .live, pathPreview: SettingsPreviewModel? = nil,
        costPreview: SettingsPreviewModel? = nil
    ) {
        self.system = system
        self.pathPreview = pathPreview ?? SettingsPreviewModel()
        self.costPreview = costPreview ?? SettingsPreviewModel()
    }

    var body: some View {
        SettingsPage(.voice) {
            VoiceSettingsSection(
                system: system, pathPreview: pathPreview, costPreview: costPreview)
        }
    }
}
