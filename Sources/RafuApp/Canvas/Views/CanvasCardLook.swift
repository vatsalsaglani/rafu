import SwiftUI

/// The options of the Customize page for an Ensemble. A window root puts them
/// in the environment one time, so that the live preview can show other values
/// with the same views.
nonisolated struct CanvasCardAppearance: Equatable, Sendable {
    var cards = AppearanceBoardCards.quiet
    var focus = AppearanceBoardFocus.plain
    var unfocused = AppearanceUnfocusedTerminals.flat
    /// When Real frost blurs. Not an option of the user.
    var frostForm = CanvasFrostForm.standard
    var showsMessageField = false
    /// Never without the message field (`AppearanceResolver`).
    var showsMascot = false
    /// Only with the message field or its small button.
    var replies = AppearanceBoardReplies.flow
    var emptyState = AppearanceBoardEmptyState.plain
    /// The look has the field and the user hid it: a small button brings it back.
    var offersMessageField = false

    init(
        cards: AppearanceBoardCards = .quiet, focus: AppearanceBoardFocus = .plain,
        unfocused: AppearanceUnfocusedTerminals = .flat, showsMessageField: Bool = false,
        showsMascot: Bool = false, replies: AppearanceBoardReplies = .flow,
        emptyState: AppearanceBoardEmptyState = .plain
    ) {
        self.cards = cards
        self.focus = focus
        self.unfocused = unfocused
        self.showsMessageField = showsMessageField
        self.showsMascot = showsMascot
        self.replies = replies
        self.emptyState = emptyState
    }

    init(_ values: AppearanceValues) {
        self.init(
            cards: values.boardCards, focus: values.boardFocus,
            unfocused: values.boardUnfocusedTerminals,
            showsMessageField: values.boardMessageField, showsMascot: values.boardMascot,
            replies: values.boardReplies, emptyState: values.boardEmptyState)
    }

    /// The options in effect in the app.
    @MainActor init(_ settings: AppearanceSettings) {
        self.init(settings.effective)
        offersMessageField =
            !showsMessageField && settings.changed.contains(.boardMessageField)
    }

    /// How the replies show on a board, or nil when they do not.
    /// `wasHidden`: the user hid the field of this board in this run.
    func replyMode(wasHidden: Bool) -> CanvasReplyMode? {
        showsMessageField || offersMessageField || wasHidden ? replies.mode : nil
    }
}

extension EnvironmentValues {
    /// How a card draws. The default is the card with no option chosen.
    @Entry var canvasCardAppearance = CanvasCardAppearance()
}

extension View {
    /// Gives this window's cards the options in effect. Apply once, at the
    /// root of a window that can show an Ensemble.
    func canvasCardAppearanceScope() -> some View { modifier(CanvasCardAppearanceScope()) }
}

private struct CanvasCardAppearanceScope: ViewModifier {
    private let settings = AppearanceSettings.shared

    func body(content: Content) -> some View {
        content.environment(\.canvasCardAppearance, CanvasCardAppearance(settings))
    }
}

/// What one card draws now, from the options and its state. Pure.
nonisolated struct CanvasCardLook: Equatable, Sendable {
    /// The one line around the card.
    enum Border: Equatable, Sendable {
        case rest, hover, selected, focused
        /// The agent waits for the user.
        case attention
        /// State edge: the rest line with a part of the state colour.
        case state
    }

    enum Glass: Equatable, Sendable {
        case none, slab, bent, frost
        /// Real frost while the board moves: the picture of the Glass slab on
        /// an opaque card. The terminal keeps its see-through background over
        /// that card, so that no terminal draws again when a pan starts.
        case movingFrost

        var isFrost: Bool { self == .frost || self == .movingFrost }
    }

    enum FocusEffect: Equatable, Sendable {
        case none, glow, halo
    }

    /// The facts of one card.
    struct Card: Equatable, Sendable {
        var isTerminal = true
        /// It shows its content, not the zoomed-out face.
        var isLive = true
        var status: AgentCardStatus?
        /// A zoomed-out agent card: the colour of its state is on all of it.
        var usesStateFace = false
        /// The keyboard is in this card, or the message field talks to it.
        var isFocused = false
        /// The same for another card of the board.
        var isAnotherCardFocused = false
        var isSelected = false
        var isHovering = false
        /// A part of it is above another card. It is then solid, so that no
        /// card shows through another one.
        var liesOverACard = false
        var movement = CanvasBoardMovement.none
    }

    var border = Border.rest
    /// A zoomed-out card shows selection and the keyboard as a ring outside
    /// it, so that the border keeps the state.
    var showsRing = false
    var glass = Glass.none
    /// Weaker glass: the card waits for the user and stays awake.
    var isAwake = false
    var focusEffect = FocusEffect.none
    /// Spotlight is on another card.
    var isDimmed = false
    /// The colour line on the top edge, the coloured border and the tile
    /// behind the agent mark.
    var showsStateEdge = false
    var tintsHeader = false
    /// The word beside the state glyph. Without it the tooltip and VoiceOver
    /// have the word.
    var showsStateWord = true

    static func resolve(
        _ appearance: CanvasCardAppearance, card: Card, reduceTransparency: Bool = false,
        increaseContrast: Bool = false
    ) -> CanvasCardLook {
        var look = CanvasCardLook()
        let needsUser = card.status?.needsUser == true
        let edge = appearance.cards == .stateEdge && card.status != nil

        look.border =
            if card.isFocused, card.isLive {
                .focused
            } else if needsUser {
                .attention
            } else if card.isSelected, card.isLive {
                .selected
            } else if edge || (card.usesStateFace && card.status != nil) {
                .state
            } else {
                card.isHovering ? .hover : .rest
            }

        look.showsStateEdge = edge && card.isLive
        look.tintsHeader = look.showsStateEdge && !increaseContrast
        look.showsStateWord = !edge || needsUser || card.status == .failed

        if card.isFocused, !increaseContrast {
            look.focusEffect =
                switch appearance.focus {
                case .glow: .glow
                case .spotlight: .halo
                case .plain: .none
                }
        }
        // The glow and the halo of a zoomed-out card already show the focus.
        look.showsRing =
            !card.isLive && (card.isSelected || card.isFocused && look.focusEffect == .none)
        // A card that waits for the user never goes dim.
        look.isDimmed =
            appearance.focus == .spotlight && card.isAnotherCardFocused && !card.isFocused
            && !needsUser && !increaseContrast

        if card.isTerminal, card.isLive, !card.isFocused, !reduceTransparency, !increaseContrast {
            look.glass =
                switch appearance.unfocused {
                case .flat: .none
                case .glassSlab: .slab
                case .bentScreen: .bent
                case .realFrost:
                    if card.liesOverACard {
                        .slab
                    } else {
                        appearance.frostForm.blurs(during: card.movement) ? .frost : .movingFrost
                    }
                }
            look.isAwake = needsUser && look.glass != .none
        }
        return look
    }
}

nonisolated extension AgentCardStatus {
    /// The agent waits for the user: an approval or an answer.
    var needsUser: Bool {
        if case .needsYou = self { true } else { false }
    }
}

/// Sizes of the card, in board points.
nonisolated enum CanvasCardMetrics {
    static let radius: CGFloat = 12
    /// The part of the state colour in the fill of a zoomed-out agent card.
    static let stateFill = 0.09
    /// In the far zoom the corners grow with the glyph, to a limit.
    static func radius(scale: Double, isFar: Bool) -> CGFloat {
        isFar ? radius * min(1 / max(scale, 0.05), 2.2) : radius
    }

    static let headerHeight: CGFloat = 30
    /// The body starts here. The 3 pt below the header belong to it, so the
    /// rules for a click and a scroll in the body did not change
    /// (`CanvasBodyClick.headerHeight`).
    static let bodyTop: CGFloat = 33
    static let line: CGFloat = 1
    static let strongLine: CGFloat = 1.5

    /// The space around the text of a terminal. SwiftTerm keeps about 16 pt
    /// at the right for its scroller, thus nothing more there.
    static let terminalInset = EdgeInsets(top: 1, leading: 14, bottom: 6, trailing: 0)

    /// The model and effort show always on a wide card, else while the card
    /// has the pointer, the selection or the keyboard. A small card on the
    /// screen has no room for them.
    static func modelText(width: Double, scale: Double, isActive: Bool) -> ModelText {
        guard width >= 300, scale >= 0.7 else { return .absent }
        return width >= wideWidth || isActive ? .shown : .reserved
    }

    enum ModelText: Equatable, Sendable {
        case shown
        /// Its place stays, so that nothing moves under the pointer.
        case reserved
        case absent
    }

    static let wideWidth = 360.0

    // MARK: Bent screen

    /// The left padding of a bent header. The mark of the agent starts here.
    static let bentHeaderLeading: CGFloat = 18
    /// The highest point of what is in a bent header (the 15 pt mark).
    private static let bentHeaderTop: CGFloat = 8

    /// How far the top and bottom edges of a bent card curve: 3.4 % of its
    /// height, and never so far that the curve cuts the mark in the header.
    static func bow(width: Double, height: Double) -> CGFloat {
        guard width > 2 * bentHeaderLeading, height > 0 else { return 0 }
        // The curve is a half ellipse. `fall` is the part of the bow that is
        // left at the mark.
        let side = 1 - 2 * bentHeaderLeading / width
        let fall = 1 - (1 - side * side).squareRoot()
        return min(height * 0.034, bentHeaderTop / fall)
    }

    /// The space below the content of a card that can bend: the straight sides
    /// end `bow` above the lowest point, and a terminal with square corners
    /// must stay above them. The same with and without the keyboard, so that a
    /// click never changes the size of the text grid.
    static func bentBodyInset(width: Double, height: Double) -> CGFloat {
        bow(width: width, height: height).rounded(.up)
    }

    /// `terminalInset` for one style. `bentBodyInset` has the space below.
    static func terminalInset(_ style: AppearanceUnfocusedTerminals) -> EdgeInsets {
        var inset = terminalInset
        if style == .bentScreen { inset.bottom = 1 }
        return inset
    }
}
