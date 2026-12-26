/// A ready-made set of values. `custom` is the appearance of today: a user
/// who updates has it, and nobody picks it.
nonisolated enum AppearanceLook: String, CaseIterable, Sendable {
    case quiet, rafu, playful, custom

    static let key = AppearanceOption.keyPrefix + "look"
    /// The looks that a user can pick, in the order of the page.
    static let picks: [AppearanceLook] = [.quiet, .rafu, .playful]

    var title: String {
        switch self {
        case .quiet: "Quiet"
        case .rafu: "Rafu"
        case .playful: "Playful"
        case .custom: "Custom"
        }
    }

    var summary: String {
        switch self {
        case .quiet: "Docked sidebar, flat cards, calm motion"
        case .rafu: "Floating sidebar, glass, glow, mascot"
        case .playful: "Rafu, with spotlight and the gear lever"
        case .custom: "Your own choices"
        }
    }

    /// The value of each option in this look. An option that the look does
    /// not name has its default.
    var values: AppearanceValues {
        var values = AppearanceValues()
        switch self {
        case .custom:
            break
        case .quiet:
            values.motion = .calm
            values.boardMessageField = true
            values.boardEmptyState = .thread
        case .rafu, .playful:
            values.sidebarStyle = .float
            values.boardCards = .stateEdge
            values.boardFocus = self == .playful ? .spotlight : .glow
            values.boardUnfocusedTerminals = .glassSlab
            values.boardMessageField = true
            values.boardMascot = true
            values.boardEmptyState = .pocket
            values.effortControl = .ladder
            values.funMode = self == .playful
        }
        return values
    }
}
