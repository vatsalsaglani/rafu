import Foundation

/// Which recognition hears the user in the engine with speech on this Mac.
public nonisolated enum VoiceHearingChoice: String, CaseIterable, Sendable {
    case automatic
    case nemotron
    case apple

    public enum Listener: Equatable, Sendable { case nemotron, apple }

    /// A saved text that this version does not know reads as automatic.
    public init(saved: String?) {
        self = saved.flatMap(Self.init(rawValue:)) ?? .automatic
    }

    /// Automatic too: in a test with a real voice it heard better than Apple
    /// speech (2027-01-01).
    public var wantsNemotron: Bool { self != .apple }

    /// Nemotron hears only when its files are on this Mac.
    public func listener(isNemotronInstalled: Bool) -> Listener {
        wantsNemotron && isNemotronInstalled ? .nemotron : .apple
    }
}
