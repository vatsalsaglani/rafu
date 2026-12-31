import Foundation
import RafuCore

/// One card of Settings ▸ Voice ▸ Voice engine: what goes where, and how the
/// two engines compare.
nonisolated struct VoiceEngineDescription: Hashable, Sendable {
    struct Fact: Hashable, Sendable, Identifiable {
        let symbol: String
        let text: String

        var id: String { text }
    }

    let kind: VoiceEngineKind
    /// The Mac can run the engine.
    let isAvailable: Bool

    init(_ kind: VoiceEngineKind, isLocalSupported: Bool) {
        self.kind = kind
        isAvailable = kind != .local || isLocalSupported
    }

    var title: String { Self.title(kind) }

    static func title(_ kind: VoiceEngineKind) -> String {
        switch kind {
        case .gptLive: "GPT-Live"
        case .local: "Speech on this Mac"
        }
    }

    static let needsSystem = "Needs macOS 26."

    /// What the arrow to OpenAI carries.
    var goes: Fact {
        switch kind {
        case .gptLive: Fact(symbol: "waveform", text: "Sound")
        case .local: Fact(symbol: "text.alignleft", text: "Text")
        }
    }

    /// What does not leave the Mac.
    var stays: Fact? { kind == .local ? Fact(symbol: "waveform", text: "Sound stays") : nil }

    var facts: [Fact] {
        switch kind {
        case .gptLive:
            [
                Fact(symbol: "bolt", text: "Faster and more natural"),
                Fact(
                    symbol: "dollarsign.circle",
                    text: String(format: "$%.2f a minute", VoiceCostMeter.dollarsPerMinute)),
            ]
        case .local:
            [
                Fact(symbol: "clock", text: "Answers after a short pause, in English only"),
                Fact(symbol: "dollarsign.circle", text: "Costs only the text of each request"),
            ]
        }
    }

    /// The picture in words, for VoiceOver.
    var path: String {
        switch kind {
        case .gptLive: "The sound of your voice goes to OpenAI."
        case .local:
            "The sound stays on this Mac. The text of each request, and board facts for the answer, go to OpenAI."
        }
    }

    /// What VoiceOver says after the name.
    var spoken: String {
        ([path] + facts.map { $0.text + "." } + (isAvailable ? [] : [Self.needsSystem]))
            .joined(separator: " ")
    }
}
