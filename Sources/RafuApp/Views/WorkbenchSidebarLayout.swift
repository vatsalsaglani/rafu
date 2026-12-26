import SwiftUI

/// The sidebar options of one window. `WorkspaceWindowView` reads them once
/// and puts them in the environment, so that the live preview can show other
/// values. The default is the docked rail and sidebar.
nonisolated struct WorkbenchSidebarAppearance: Equatable, Sendable {
    var style = AppearanceSidebarStyle.dock
    var isPinned = true
    var mark = AppearanceSidebarMark.solid
    var chatAgents = AppearanceChatAgents.ownRail

    init() {}

    init(_ values: AppearanceValues) {
        style = values.sidebarStyle
        isPinned = values.sidebarPinned
        mark = values.sidebarMark
        chatAgents = values.sidebarChatAgents
    }
}

extension EnvironmentValues {
    @Entry var rafuSidebar = WorkbenchSidebarAppearance()
    /// The widest sidebar that can be pinned with its editor at least at its
    /// minimum width. Only a window knows it; elsewhere each width fits.
    @Entry var workbenchWidestSidebar: Double = .infinity
    /// Set inside the card of a floating or grown sidebar, `nil` in a docked one.
    @Entry var workbenchSidebarCard: WorkbenchSidebarCard?
}

/// What a panel must know about the card that it is in.
nonisolated struct WorkbenchSidebarCard: Equatable, Sendable {
    let isPinned: Bool
    /// False when the window is too narrow for a sidebar beside the editor.
    let canPin: Bool
}

/// Where the pill, its panel and the editor are, for the Float and Grow
/// styles. Dock keeps the rules of `WorkbenchDeckLane`. Each distance is from
/// the window edge that holds the sidebar.
nonisolated struct WorkbenchSidebarLayout: Equatable, Sendable {
    enum Presentation: Equatable, Sendable {
        case closed
        /// Over the editor.
        case peek
        /// Beside the editor, which moves aside.
        case pinned
    }

    static let pillInset: CGFloat = 5
    static let pillWidth: CGFloat = 36
    /// The space of the closed pill. With the deck's own inset the editor
    /// starts 46 pt from the window edge.
    static let closedColumnWidth: CGFloat = 38
    static let floatPanelInset: CGFloat = 46
    static let growPanelInset: CGFloat = 42
    static let editorMinimumWidth: CGFloat = 472
    static let panelTop = RafuMetrics.deckInsetTop
    static let panelBottom = RafuMetrics.deckInsetBottom

    let style: AppearanceSidebarStyle
    let presentation: Presentation
    let paneWidth: CGFloat
    let canPin: Bool

    init(
        style: AppearanceSidebarStyle, isOpen: Bool, isPinned: Bool, sidebarWidth: Double,
        widestPinned: Double = .infinity
    ) {
        let width = WorkbenchSidebarResize.clamp(sidebarWidth)
        self.style = style
        paneWidth = width
        canPin = width <= widestPinned
        let isBeside = style == .dock || isPinned && canPin
        presentation = !isOpen ? .closed : isBeside ? .pinned : .peek
    }

    var isOpen: Bool { presentation != .closed }

    /// The width that the sidebar takes from the row. A peek takes no more
    /// than the closed pill.
    var columnWidth: CGFloat {
        presentation == .pinned
            ? paneWidth + Self.pinnedExtra(style) : Self.closedColumnWidth
    }

    /// The pill, the panel and their gaps, without the deck's own inset.
    private static func pinnedExtra(_ style: AppearanceSidebarStyle) -> CGFloat {
        style == .grow ? 40 : 44
    }

    /// The one surface of the Grow style, from the pill's outer edge.
    var grownWidth: CGFloat { Self.pillWidth + paneWidth + 2 }

    /// The deck-facing edge of what is open, where the split handle sits.
    var openEdge: CGFloat {
        guard isOpen else { return Self.pillInset + Self.pillWidth }
        return style == .grow
            ? Self.pillInset + grownWidth : Self.floatPanelInset + paneWidth
    }

    /// The tooltip of the one sidebar toggle. From a peek it keeps the sidebar.
    var toggleTitle: String {
        switch presentation {
        case .closed: "Show Sidebar"
        case .peek: canPin ? "Keep Sidebar Open" : "Hide Sidebar"
        case .pinned: "Hide Sidebar"
        }
    }

    /// The split handle: the gap beside the open edge, and a little of the card.
    var handleWidth: CGFloat {
        let gap: CGFloat =
            isOpen && style == .float ? 6 : 5
        return gap + WorkbenchDeckLane.handleDeckOverlap
    }

    /// The widest pane that leaves the editor its minimum width in a row of
    /// `rowWidth`. A width past the sidebar's own limits is of no interest, so
    /// a resize of a wide window changes nothing.
    static func widestPinned(rowWidth: CGFloat, style: AppearanceSidebarStyle) -> Double {
        let insets = RafuMetrics.deckInsetLeading + RafuMetrics.deckInsetTrailing
        let left = rowWidth - editorMinimumWidth - insets - pinnedExtra(style)
        return min(
            max(left, WorkbenchSidebarResize.minimumWidth - 1), WorkbenchSidebarResize.maximumWidth)
    }
}

extension WorkbenchSidebarLayout {
    init(
        session: WorkspaceSession, appearance: WorkbenchSidebarAppearance, widestPinned: Double
    ) {
        self.init(
            style: appearance.style, isOpen: session.showsSidebarPane,
            isPinned: appearance.isPinned, sidebarWidth: session.sidebarWidth,
            widestPinned: widestPinned)
    }
}

/// The motion of the Float and Grow styles. A pointer starts it; a key gives
/// no animation, thus each value here only replaces an animation that runs.
nonisolated enum WorkbenchSidebarMotion {
    static let ease = UnitCurve.bezier(
        startControlPoint: .init(x: 0.23, y: 1), endControlPoint: .init(x: 0.32, y: 1))
    static let drawer = UnitCurve.bezier(
        startControlPoint: .init(x: 0.32, y: 0.72), endControlPoint: .init(x: 0, y: 1))

    static let deck = Animation.timingCurve(drawer, duration: 0.24)
    static let panelTravel = Animation.timingCurve(ease, duration: 0.2)
    static let panelFade = Animation.easeOut(duration: 0.14)
    static let growSurface = Animation.timingCurve(drawer, duration: 0.28)
    static let growFadeIn = Animation.easeOut(duration: 0.16).delay(0.12)
    static let growFadeOut = Animation.easeOut(duration: 0.12)
    static let mark = Animation.timingCurve(ease, duration: 0.26)
    static let markFill = Animation.easeInOut(duration: 0.15)
    static let calmFade = Animation.linear(duration: 0.08)

    /// How far a closed floating panel sits toward its edge, and its scale.
    static let floatOffset: CGFloat = 10
    static let floatScale: CGFloat = 0.97

    /// Runs `change` with the motion of the sidebar when a click started it.
    @MainActor static func perform(
        _ level: RafuMotionLevel, event: NSEvent.EventType? = NSApp.currentEvent?.type,
        _ change: () -> Void
    ) {
        let isPointer = event == .leftMouseUp || event == .leftMouseDown
        withAnimation(isPointer ? level.once(deck, reduced: calmFade) : nil, change)
    }

    /// Replaces a running animation. A part that travels stands still in Calm.
    static func replace(
        in transaction: inout Transaction, with animation: Animation, level: RafuMotionLevel,
        travels: Bool = true
    ) {
        guard transaction.animation != nil else { return }
        switch level {
        case .full: transaction.animation = animation
        case .calm: transaction.animation = travels ? nil : calmFade
        case .off: transaction.animation = nil
        }
    }
}
