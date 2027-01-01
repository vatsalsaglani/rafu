/// When Rafu says that it hears another voice: three such sounds in one minute,
/// and one time in a session. Pure numbers: no clock.
public nonisolated struct VoiceOtherVoiceHint: Sendable {
    static let sounds = 3
    static let window: Duration = .seconds(60)

    private var heardAt: [Duration] = []
    private var isShown = false

    public init() {}

    /// - Parameter canShow: nothing else is on the card. Else the next sound
    ///   asks again.
    /// - Returns: true when the hint must show now.
    public mutating func note(
        _ decision: VoiceHearingFacts.Decision, at now: Duration, canShow: Bool
    ) -> Bool {
        guard !isShown, decision == .otherVoice || decision == .quietSound else { return false }
        heardAt = heardAt.filter { now - $0 < Self.window } + [now]
        guard heardAt.count >= Self.sounds, canShow else { return false }
        isShown = true
        return true
    }
}
