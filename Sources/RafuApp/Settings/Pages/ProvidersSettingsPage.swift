import SwiftUI

/// Settings ▸ Providers & keys: the providers for commit messages, ignore
/// files, voice and theme design.
struct ProvidersSettingsPage: View {
    private let model: AIProviderSettingsModel?
    private let preview: SettingsPreviewModel
    private let opensAdvanced: Bool

    /// The parameters are for tests and pictures.
    init(
        model: AIProviderSettingsModel? = nil, preview: SettingsPreviewModel? = nil,
        opensAdvanced: Bool = false
    ) {
        self.model = model
        self.preview = preview ?? SettingsPreviewModel()
        self.opensAdvanced = opensAdvanced
    }

    var body: some View {
        SettingsPage(.providers) {
            AIProviderSettingsSection(
                model: model ?? AIProviderSettingsModel(), preview: preview,
                opensAdvanced: opensAdvanced)
        }
    }
}

/// The words of the page, for each state.
nonisolated enum ProvidersSettingsPresentation {
    static let providers =
        "The selected provider writes commit messages, ignore files and themes. "
        + "Keys stay in the Keychain of this Mac."

    /// The second line of a provider in the list.
    static func detail(_ configuration: AIProviderConfiguration, isSaved: Bool) -> String {
        isSaved ? configuration.displayModelName : "Not saved yet"
    }

    /// Only an OpenAI-compatible provider needs an address from the user, thus
    /// the address of the others is in Advanced.
    static func showsBaseURLFirst(_ kind: AIProviderKind) -> Bool { kind == .openAICompatible }

    static func hasTransport(_ kind: AIProviderKind) -> Bool {
        kind == .openAI || kind == .openAICompatible
    }

    /// The fields in Advanced: the alias, and the base URL and the API when
    /// they are there.
    static func advancedCount(_ kind: AIProviderKind) -> Int {
        1 + (showsBaseURLFirst(kind) ? 0 : 1) + (hasTransport(kind) ? 1 : 0)
    }

    static func removeProvider(_ name: String) -> String {
        "Rafu removes “\(name)” and deletes its key from the Keychain."
    }

    static func removeKey(_ name: String) -> String {
        "Rafu deletes the key of “\(name)” from the Keychain. "
            + "The features that use this provider stop until you add a key."
    }
}
