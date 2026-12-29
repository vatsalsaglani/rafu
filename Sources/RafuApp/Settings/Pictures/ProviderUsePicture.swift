import SwiftUI

/// Which provider each feature uses now. `AIProviderSelection` decides, as for
/// the features themselves. It knows only that a key exists, never the key.
nonisolated struct ProviderUseDescription: Hashable, Sendable {
    let steps: [SettingsChainStep]

    /// - Parameters:
    ///   - saved: the providers that the features can load.
    ///   - keyIDs: the providers with a key in the Keychain.
    init(saved: [AIProviderConfiguration], selectedID: UUID?, keyIDs: Set<UUID>) {
        let inUse = AIProviderSelection.inUse(saved, selectedID: selectedID)
        let voice = AIProviderSelection.forVoice(saved, selectedID: selectedID)

        func step(
            _ title: String, _ text: String, _ provider: AIProviderConfiguration?, none: String
        ) -> SettingsChainStep {
            guard let provider else {
                return SettingsChainStep(title: title, text: text, state: none, isReady: false)
            }
            let hasKey = keyIDs.contains(provider.id)
            return SettingsChainStep(
                title: title, text: text,
                state: hasKey ? "Uses \(provider.name)" : "\(provider.name) needs a key",
                isReady: hasKey)
        }

        steps = [
            step(
                "Commit message", "Source Control sends the diff that you select, when you ask",
                inUse, none: "Needs a provider"),
            step(
                "Ignore file",
                "Suggest .gitignore sends the file names and the file that you have, when you ask",
                inUse, none: "Needs a provider"),
            step(
                "Voice", "What you say goes to OpenAI, while you talk with Rafu", voice,
                none: "Needs an OpenAI key"),
            step(
                "Design a theme", "Appearance sends your description, when you ask", inUse,
                none: "Needs a provider"),
        ]
    }

    static let fact =
        "A key is used only when you start one of these actions or press Test Connection."

    var result: String { steps.map(\.words).joined(separator: ". ") + ". \(Self.fact)" }
}

struct ProviderUsePicture: View {
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let saved: [AIProviderConfiguration]
    let selectedID: UUID?
    let keyIDs: Set<UUID>

    var body: some View {
        let description = ProviderUseDescription(
            saved: saved, selectedID: Self.shown(selectedID, preview: preview), keyIDs: keyIDs)
        SettingsPicture(result: description.result, fact: ProviderUseDescription.fact) {
            SettingsChainDrawing(steps: description.steps)
        }
    }

    /// The selected provider, or the one below the pointer.
    static func shown(_ selectedID: UUID?, preview: SettingsPreviewModel?) -> UUID? {
        guard let hovered = preview?.hovered, hovered.row == .aiProviders,
            case .choice(let raw) = hovered.value
        else { return selectedID }
        return UUID(uuidString: raw) ?? selectedID
    }
}
