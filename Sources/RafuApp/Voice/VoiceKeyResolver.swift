import Foundation
import RafuCore

/// Text from the server or from a stored value, cut to 40 plain characters
/// before the user reads it.
nonisolated enum VoicePlainText {
    private static let allowed = Set(
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_- .")

    static func cut(_ text: String) -> String {
        String(text.filter { allowed.contains($0) }.prefix(40))
    }
}

/// The last start that GPT-Live refused. The code does not say if the model or
/// the voice is the cause, so Rafu names the two and changes neither.
nonisolated struct VoiceRefusal: Equatable, Sendable {
    let model: VoiceLiveModel
    let voice: VoiceVoice
    let code: String
}

/// Voice errors the user reads. Sentences carry no payload, key or transcript.
nonisolated enum VoiceError: Error, Equatable, LocalizedError {
    case noOpenAIKey
    case microphoneDenied
    case monthlyCapReached
    case startTimedOut
    case disconnected
    case audioUnavailable
    case refused(code: String, model: VoiceLiveModel)
    /// The local engine only: no speech files, no start, or a problem that
    /// ends the session.
    case speechNotInstalled
    case localEngineFailed
    case localEngine(VoiceEngineProblem)

    var errorDescription: String? { blobReason }

    /// A short reason for the blob and the status item.
    var blobReason: String {
        switch self {
        case .noOpenAIKey: "Add an OpenAI key in Settings ▸ Providers & keys"
        case .microphoneDenied: "Microphone access is off"
        case .monthlyCapReached: "Monthly voice cap reached"
        case .startTimedOut: "GPT-Live did not answer"
        case .disconnected: "Voice disconnected"
        case .audioUnavailable: "Audio is unavailable"
        case .refused(let code, let model): "\(model.title) refused the session (\(code))"
        case .speechNotInstalled: "Speech for English is not installed. See Settings ▸ Voice."
        case .localEngineFailed: "The voice engine of this Mac did not start"
        case .localEngine(let problem): problem.words
        }
    }
}

/// Reads the OpenAI key through the existing AI provider store only: the
/// selected configuration when it is OpenAI, else the first OpenAI one. The
/// key goes from here into one request header and nowhere else.
enum VoiceKeyResolver {
    static func openAIKey(
        configurations: any AIProviderConfigurationStoring =
            UserDefaultsAIProviderConfigurationStore(),
        secrets: any AISecretStoring = KeychainAISecretStore()
    ) async throws -> String {
        guard let id = await configurationID(configurations),
            let key = try? await secrets.secret(for: id), !key.isEmpty
        else { throw VoiceError.noOpenAIKey }
        return key
    }

    /// Whether voice has a key, for Settings ▸ Voice. It does not read the key.
    static func hasOpenAIKey(
        configurations: any AIProviderConfigurationStoring =
            UserDefaultsAIProviderConfigurationStore(),
        secrets: any AISecretStoring = KeychainAISecretStore()
    ) async -> Bool {
        guard let id = await configurationID(configurations) else { return false }
        return await secrets.hasSecret(for: id)
    }

    private static func configurationID(_ configurations: any AIProviderConfigurationStoring)
        async -> UUID?
    {
        let all = (try? await configurations.load()) ?? []
        return AIProviderSelection.forVoice(
            all, selectedID: await configurations.selectedConfigurationID())?.id
    }
}
