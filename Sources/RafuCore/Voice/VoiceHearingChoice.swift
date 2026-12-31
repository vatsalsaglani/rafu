import Foundation

/// Which recognition hears the user in the engine with speech on this Mac.
public nonisolated enum VoiceHearingChoice: String, CaseIterable, Sendable {
    case automatic
    case nemotron
    case apple

    public enum Listener: Equatable, Sendable { case nemotron, apple }

    /// "Automatic" means Apple speech until recordings of a real voice show
    /// that Nemotron English hears better. This one value changes it.
    public static let automaticPrefersNemotron = false

    /// A saved text that this version does not know reads as automatic.
    public init(saved: String?) {
        self = saved.flatMap(Self.init(rawValue:)) ?? .automatic
    }

    public var wantsNemotron: Bool {
        self == .nemotron || (self == .automatic && Self.automaticPrefersNemotron)
    }

    /// Nemotron hears only when its files are on this Mac.
    public func listener(isNemotronInstalled: Bool) -> Listener {
        wantsNemotron && isNemotronInstalled ? .nemotron : .apple
    }
}
