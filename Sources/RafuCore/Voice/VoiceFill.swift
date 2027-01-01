import Foundation

/// A short sound that Rafu makes while the user waits for the text model. Each
/// is one line of `Resources/VoiceEffects/fills.json`, with a recording for each
/// natural voice: a line that goes, or a new one, needs no code.
public nonisolated struct VoiceFill: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The model has no word yet.
        case thinking
        /// A tool starts.
        case tool
    }

    public let id: String
    public let kind: Kind
    /// The recording is `<file>-<voice ID>.wav`.
    public let file: String
    /// What a recognition can hear in it, for the rule about Rafu's own voice.
    /// Empty for a breath.
    public let texts: [String]
    /// Times the level of the speech of the voice.
    public let level: Double
    /// It can sound like an answer to a question.
    public let soundsLikeYes: Bool

    public init(
        id: String, kind: Kind, file: String, texts: [String] = [], level: Double = 1,
        soundsLikeYes: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.file = file
        self.texts = texts
        self.level = level
        self.soundsLikeYes = soundsLikeYes
    }
}

/// Which sound comes next: the one that was not used for the longest time, so
/// never the same one two times in a row.
nonisolated struct VoiceFillPicker: Sendable {
    static let maximumInSession = 24

    var fills: [VoiceFill] = []
    private(set) var count = 0
    /// The newest one is the last.
    private var used: [String] = []

    /// - Parameter mayAnswer: false after a question, so that no "Okay" sounds
    ///   like the answer to it.
    mutating func next(_ kind: VoiceFill.Kind, mayAnswer: Bool) -> VoiceFill? {
        guard count < Self.maximumInSession else { return nil }
        let fill = fills.filter {
            $0.kind == kind && $0.id != used.last && (mayAnswer || !$0.soundsLikeYes)
        }.min { age($0) < age($1) }
        guard let fill else { return nil }
        count += 1
        used.removeAll { $0 == fill.id }
        used.append(fill.id)
        return fill
    }

    private func age(_ fill: VoiceFill) -> Int { used.firstIndex(of: fill.id) ?? -1 }
}
