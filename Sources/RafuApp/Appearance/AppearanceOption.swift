import CoreFoundation
import Foundation
import RafuCore

/// One option of the Customize page. The raw value is its defaults key
/// without the prefix.
nonisolated enum AppearanceOption: String, CaseIterable, Sendable {
    case interfaceTextSize, codeFontSize, terminalFontSize, readingTextSize, density
    case motion
    case sidebarStyle = "sidebar.style"
    case sidebarPinned = "sidebar.pinned"
    case sidebarMark = "sidebar.mark"
    case sidebarChatAgents = "sidebar.chatAgents"
    case chatRunningWork = "chat.runningWork"
    case chatReplyViews = "chat.replyViews"
    case boardCards = "board.cards"
    case boardFocus = "board.focus"
    case boardUnfocusedTerminals = "board.unfocusedTerminals"
    case boardMessageField = "board.messageField"
    case boardMascot = "board.mascot"
    case boardReplies = "board.replies"
    case boardEmptyState = "board.emptyState"
    case effortControl = "effort.control"
    case funMode
    case effortFunControl = "effort.funControl"
    case notesLiveMarkdown = "notes.liveMarkdown"
    case notesFormatBar = "notes.formatBar"
    case notesCovers = "notes.covers"

    static let keyPrefix = "appearance."
    var key: String { Self.keyPrefix + rawValue }

    /// Whether a look sets this option. A look never changes the theme, the
    /// text sizes or the density; the last four are the user's own habits.
    var isSetByLook: Bool {
        switch self {
        case .motion, .sidebarStyle, .sidebarMark, .boardCards, .boardFocus,
            .boardUnfocusedTerminals, .boardMessageField, .boardMascot, .boardEmptyState,
            .effortControl, .funMode, .effortFunControl:
            true
        case .interfaceTextSize, .codeFontSize, .terminalFontSize, .readingTextSize, .density,
            .sidebarPinned, .sidebarChatAgents, .chatRunningWork, .chatReplyViews, .boardReplies,
            .notesLiveMarkdown, .notesFormatBar, .notesCovers:
            false
        }
    }
}

// MARK: - Values

/// A value the user picks from a short list. The raw value is what is stored.
nonisolated protocol AppearanceChoice: CaseIterable, Hashable, Sendable, RawRepresentable
where RawValue == String {
    var title: String { get }
    /// The values that work today. The Customize page shows only these, and no
    /// other one can be stored. All, unless a type says so.
    static var built: [Self] { get }
}

nonisolated extension AppearanceChoice {
    static var built: [Self] { Array(allCases) }
}

nonisolated extension RafuInterfaceTextSize: AppearanceChoice {
    var title: String {
        switch self {
        case .standard: "Standard"
        case .large: "Large"
        case .larger: "Larger"
        }
    }
}

nonisolated extension RafuDensity: AppearanceChoice {
    var title: String {
        switch self {
        case .compact: "Compact"
        case .comfortable: "Comfortable"
        }
    }
}

nonisolated extension RafuMotionLevel: AppearanceChoice {
    var title: String {
        switch self {
        case .full: "Full"
        case .calm: "Calm"
        case .off: "Off"
        }
    }
}

/// The text size of chat messages and notes.
nonisolated enum AppearanceReadingTextSize: String, AppearanceChoice {
    case small, standard, large

    var title: String {
        switch self {
        case .small: "Small"
        case .standard: "Standard"
        case .large: "Large"
        }
    }

    var points: CGFloat {
        switch self {
        case .small: 13
        case .standard: 14
        case .large: 17
        }
    }
}

nonisolated enum AppearanceSidebarStyle: String, AppearanceChoice {
    case float, grow, header, dock

    var title: String {
        switch self {
        case .float: "Float"
        case .grow: "Grow"
        case .header: "Top"
        case .dock: "Dock"
        }
    }
}

nonisolated enum AppearanceSidebarMark: String, AppearanceChoice {
    case solid, tinted

    var title: String {
        switch self {
        case .solid: "Solid"
        case .tinted: "Tinted"
        }
    }
}

nonisolated enum AppearanceChatAgents: String, AppearanceChoice {
    case ownRail, topRow

    var title: String {
        switch self {
        case .ownRail: "Own rail"
        case .topRow: "Top row"
        }
    }
}

/// How the subagents, commands and monitors of an agent show at the message
/// field of the chat.
nonisolated enum AppearanceRunningWork: String, AppearanceChoice {
    case rows, line, off

    var title: String {
        switch self {
        case .rows: "Rows"
        case .line: "Line"
        case .off: "Off"
        }
    }
}

/// The look of the views in the replies of a chat (`rafu` blocks).
nonisolated enum AppearanceReplyViews: String, AppearanceChoice {
    case agent, tint, card, flat, off

    var title: String {
        switch self {
        case .agent: "Agent decides"
        case .tint: "Tint"
        case .card: "Card"
        case .flat: "Flat"
        case .off: "Off"
        }
    }

    /// - Parameter wanted: the word of the agent. A look that the user chose
    ///   wins over it.
    func look(for wanted: ChatViewLook?) -> ChatViewLook {
        switch self {
        case .agent, .off: wanted ?? .tint
        case .tint: .tint
        case .card: .card
        case .flat: .flat
        }
    }
}

nonisolated enum AppearanceBoardCards: String, AppearanceChoice {
    case quiet, stateEdge

    var title: String {
        switch self {
        case .quiet: "Quiet"
        case .stateEdge: "State edge"
        }
    }
}

nonisolated enum AppearanceBoardFocus: String, AppearanceChoice {
    case glow, spotlight, plain

    var title: String {
        switch self {
        case .glow: "Glow"
        case .spotlight: "Spotlight"
        case .plain: "Plain"
        }
    }
}

nonisolated enum AppearanceUnfocusedTerminals: String, AppearanceChoice {
    case flat, glassSlab, bentScreen, realFrost

    var title: String {
        switch self {
        case .flat: "Flat"
        case .glassSlab: "Glass slab"
        case .bentScreen: "Bent screen"
        // No speed is measured yet with twelve terminals on a moving board.
        case .realFrost: "Real frost · experimental"
        }
    }
}

nonisolated enum AppearanceBoardEmptyState: String, AppearanceChoice {
    /// Plain is the empty board with three dashed places for cards.
    case plain, pocket, thread

    var title: String {
        switch self {
        case .plain: "Plain"
        case .pocket: "Pocket"
        case .thread: "Thread"
        }
    }
}

/// How the replies of the agents show above the message field.
nonisolated enum AppearanceBoardReplies: String, AppearanceChoice {
    case flow, slips, off

    var title: String {
        switch self {
        case .flow: "Flow"
        case .slips: "Slips"
        case .off: "Off"
        }
    }

    /// Nil: no reply shows on the board.
    var mode: CanvasReplyMode? {
        switch self {
        case .flow: .flow
        case .slips: .slips
        case .off: nil
        }
    }
}

nonisolated enum AppearanceEffortControl: String, AppearanceChoice {
    case slider, rail, ladder

    var title: String {
        switch self {
        case .slider: "Slider"
        case .rail: "Rail"
        case .ladder: "Ladder"
        }
    }
}

nonisolated enum AppearanceEffortFunControl: String, AppearanceChoice {
    case gearLever, dial, stitches

    var title: String {
        switch self {
        case .gearLever: "Gear lever"
        case .dial: "Dial"
        case .stitches: "Stitches"
        }
    }
}

/// One value for each option. The defaults are the behaviour of today, thus a
/// missing key changes nothing after an update. One exception: the replies on
/// the board are on, but they show only with the message field.
nonisolated struct AppearanceValues: Equatable, Sendable {
    var interfaceTextSize = RafuInterfaceTextSize.standard
    /// `nil`: the size of the theme.
    var codeFontSize: Double?
    /// `nil`: the same size as code.
    var terminalFontSize: Double?
    var readingTextSize = AppearanceReadingTextSize.standard
    var density = RafuDensity.compact
    var motion = RafuMotionLevel.full
    var sidebarStyle = AppearanceSidebarStyle.dock
    var sidebarPinned = true
    var sidebarMark = AppearanceSidebarMark.solid
    var sidebarChatAgents = AppearanceChatAgents.ownRail
    var chatRunningWork = AppearanceRunningWork.rows
    var chatReplyViews = AppearanceReplyViews.agent
    var boardCards = AppearanceBoardCards.quiet
    var boardFocus = AppearanceBoardFocus.plain
    var boardUnfocusedTerminals = AppearanceUnfocusedTerminals.flat
    var boardMessageField = false
    var boardMascot = false
    var boardReplies = AppearanceBoardReplies.flow
    var boardEmptyState = AppearanceBoardEmptyState.plain
    var effortControl = AppearanceEffortControl.slider
    var funMode = false
    var effortFunControl = AppearanceEffortFunControl.gearLever
    var notesLiveMarkdown = false
    var notesFormatBar = true
    var notesCovers = true

    /// The sizes that code and terminals can have.
    static let pointRange: ClosedRange<Double> = 11...20
}

// MARK: - Stored form

/// A value as it is in the defaults.
nonisolated enum AppearanceRaw: Hashable, Sendable {
    case text(String)
    case flag(Bool)
    case points(Double)

    init?(stored: Any?) {
        switch stored {
        case let text as String: self = .text(text)
        case let number as NSNumber where CFGetTypeID(number) == CFBooleanGetTypeID():
            self = .flag(number.boolValue)
        case let number as NSNumber: self = .points(number.doubleValue)
        default: return nil
        }
    }

    var stored: Any {
        switch self {
        case .text(let text): text
        case .flag(let flag): flag
        case .points(let points): points
        }
    }
}

nonisolated struct AppearanceChoiceItem: Hashable, Sendable {
    let raw: String
    let title: String
}

/// The one link between an option, its value and its stored form.
nonisolated struct AppearanceField {
    enum Kind: Equatable {
        case choice([AppearanceChoiceItem])
        case flag
        case points
    }

    let kind: Kind
    let read: (AppearanceValues) -> AppearanceRaw?
    /// False, with no change, when the raw value is not one of the option.
    let write: (inout AppearanceValues, AppearanceRaw?) -> Bool

    fileprivate static func choice<Choice: AppearanceChoice>(
        _ path: WritableKeyPath<AppearanceValues, Choice>
    ) -> AppearanceField {
        AppearanceField(
            kind: .choice(
                Choice.built.map { AppearanceChoiceItem(raw: $0.rawValue, title: $0.title) }),
            read: { .text($0[keyPath: path].rawValue) },
            write: { values, raw in
                guard case .text(let text) = raw, let value = Choice(rawValue: text),
                    Choice.built.contains(value)
                else {
                    return false
                }
                values[keyPath: path] = value
                return true
            })
    }

    fileprivate static func flag(
        _ path: WritableKeyPath<AppearanceValues, Bool>
    ) -> AppearanceField {
        AppearanceField(
            kind: .flag,
            read: { .flag($0[keyPath: path]) },
            write: { values, raw in
                guard case .flag(let value) = raw else { return false }
                values[keyPath: path] = value
                return true
            })
    }

    fileprivate static func points(
        _ path: WritableKeyPath<AppearanceValues, Double?>
    ) -> AppearanceField {
        AppearanceField(
            kind: .points,
            read: { $0[keyPath: path].map(AppearanceRaw.points) },
            write: { values, raw in
                switch raw {
                case nil: values[keyPath: path] = nil
                case .points(let value) where AppearanceValues.pointRange.contains(value):
                    values[keyPath: path] = value
                default: return false
                }
                return true
            })
    }
}

nonisolated extension AppearanceOption {
    var field: AppearanceField {
        switch self {
        case .interfaceTextSize: .choice(\.interfaceTextSize)
        case .codeFontSize: .points(\.codeFontSize)
        case .terminalFontSize: .points(\.terminalFontSize)
        case .readingTextSize: .choice(\.readingTextSize)
        case .density: .choice(\.density)
        case .motion: .choice(\.motion)
        case .sidebarStyle: .choice(\.sidebarStyle)
        case .sidebarPinned: .flag(\.sidebarPinned)
        case .sidebarMark: .choice(\.sidebarMark)
        case .sidebarChatAgents: .choice(\.sidebarChatAgents)
        case .chatRunningWork: .choice(\.chatRunningWork)
        case .chatReplyViews: .choice(\.chatReplyViews)
        case .boardCards: .choice(\.boardCards)
        case .boardFocus: .choice(\.boardFocus)
        case .boardUnfocusedTerminals: .choice(\.boardUnfocusedTerminals)
        case .boardMessageField: .flag(\.boardMessageField)
        case .boardMascot: .flag(\.boardMascot)
        case .boardReplies: .choice(\.boardReplies)
        case .boardEmptyState: .choice(\.boardEmptyState)
        case .effortControl: .choice(\.effortControl)
        case .funMode: .flag(\.funMode)
        case .effortFunControl: .choice(\.effortFunControl)
        case .notesLiveMarkdown: .flag(\.notesLiveMarkdown)
        case .notesFormatBar: .flag(\.notesFormatBar)
        case .notesCovers: .flag(\.notesCovers)
        }
    }
}
