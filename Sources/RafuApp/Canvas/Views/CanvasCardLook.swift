import SwiftUI

/// The options of the Customize page for an Ensemble. A window root puts them
/// in the environment one time, so that the live preview can show other values
/// with the same views.
nonisolated struct CanvasCardAppearance: Equatable, Sendable {
    var cards = AppearanceBoardCards.quiet
    var focus = AppearanceBoardFocus.plain
    var unfocused = AppearanceUnfocusedTerminals.flat
    var showsMessageField = false
    /// Never without the message field (`AppearanceResolver`).
    var showsMascot = false
    var emptyState = AppearanceBoardEmptyState.plain
    /// The look has the field and the user hid it: a small button brings it back.
    var offersMessageField = false

    init(
        cards: AppearanceBoardCards = .quiet, focus: AppearanceBoardFocus = .plain,
        unfocused: AppearanceUnfocusedTerminals = .flat, showsMessageField: Bool = false,
        showsMascot: Bool = false, emptyState: AppearanceBoardEmptyState = .plain
    ) {
        self.cards = cards
        self.focus = focus
        self.unfocused = unfocused
        self.showsMessageField = showsMessageField
        self.showsMascot = showsMascot
        self.emptyState = emptyState
    }

    init(_ values: AppearanceValues) {
        self.init(
            cards: values.boardCards, focus: values.boardFocus,
            unfocused: values.boardUnfocusedTerminals,
            showsMessageField: values.boardMessageField, showsMascot: values.boardMascot,
            emptyState: values.boardEmptyState)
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
        var appearance = CanvasCardAppearance(settings.effective)
        appearance.offersMessageField =
            !appearance.showsMessageField && settings.changed.contains(.boardMessageField)
        return content.environment(\.canvasCardAppearance, appearance)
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
        case none, slab
        /// A weaker slab: the card waits for the user and stays awake.
        case awake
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
        /// It shows only its icon and its state (`CanvasZoomFace.silhouette`).
        var isFar = false
        /// The keyboard is in this card, or the message field talks to it.
        var isFocused = false
        /// The same for another card of the board.
        var isAnotherCardFocused = false
        var isSelected = false
        var isHovering = false
    }

    var border = Border.rest
    var glass = Glass.none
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
            if card.isFocused {
                .focused
            } else if needsUser {
                .attention
            } else if card.isSelected {
                .selected
            } else if edge || (card.isFar && card.status != nil) {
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
        // A card that waits for the user never goes dim.
        look.isDimmed =
            appearance.focus == .spotlight && card.isAnotherCardFocused && !card.isFocused
            && !needsUser && !increaseContrast

        if card.isTerminal, card.isLive, !card.isFocused, !reduceTransparency, !increaseContrast {
            look.glass =
                switch appearance.unfocused {
                case .flat: .none
                // Bent screen and Real frost are not built. Their values
                // cannot be stored (`AppearanceUnfocusedTerminals.built`).
                case .glassSlab, .bentScreen, .realFrost: needsUser ? .awake : .slab
                }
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
}
