import Foundation

/// The price of a text model for the local engine, in dollars for one million
/// tokens. `VoiceSession` uses it for each `VoiceLiveServerEvent.tokenUsage`.
/// Source: the public API prices of OpenAI, read on 2026-12-31.
public nonisolated struct VoiceTextPrice: Equatable, Sendable {
    public let input: Double
    public let cachedInput: Double
    public let output: Double

    public static let checkedOn = "2026-12-31"
    public static let terra = VoiceTextPrice(input: 1, cachedInput: 0.05, output: 5)

    /// The local engine uses Terra only. The API can answer with a dated name
    /// ("gpt-6.1-terra-2026-..."). `nil` when Rafu has no price.
    public static func price(for model: String) -> VoiceTextPrice? {
        let terra = VoiceBackendModel.terra.rawValue
        return model == terra || model.hasPrefix(terra + "-") ? .terra : nil
    }

    /// `input` has the cached tokens in it, as the API reports them.
    public func dollars(input: Int, cached: Int, output: Int) -> Double {
        let input = max(0, input)
        let cached = min(max(0, cached), input)
        return
            (Double(input - cached) * self.input + Double(cached) * cachedInput
            + Double(max(0, output)) * self.output) / 1_000_000
    }
}
