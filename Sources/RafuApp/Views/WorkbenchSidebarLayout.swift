import SwiftUI

/// The sidebar options of one window. `WorkspaceWindowView` reads them once
/// and puts them in the environment, so that the live preview can show other
/// values. The default is the docked rail and sidebar.
nonisolated struct WorkbenchSidebarAppearance: Equatable, Sendable {
    var style = AppearanceSidebarStyle.dock
    var isPinned = true
    var mark = AppearanceSidebarMark.solid
    var chatAgents = AppearanceChatAgents.ownRail
    /// Not in the sidebar, but the chat reads it from the same place.
    var runningWork = AppearanceRunningWork.rows
    /// The same: how the views in the replies of the chat look.
    var replyViews = AppearanceReplyViews.agent

    init() {}

    init(_ values: AppearanceValues) {
        style = values.sidebarStyle
        isPinned = values.sidebarPinned
        mark = values.sidebarMark
        chatAgents = values.sidebarChatAgents
        runningWork = values.chatRunningWork
        replyViews = values.chatReplyViews
    }
}

extension EnvironmentValues {
    @Entry var rafuSidebar = WorkbenchSidebarAppearance()
    /// The widest sidebar that can be pinned with its editor at least at its
    /// minimum width. Only a window knows it; elsewhere each width fits.
    @Entry var workbenchWidestSidebar: Double = .infinity
    /// Set inside the panel of a pill (Float, Grow, Top), `nil` in a docked one.
    @Entry var workbenchSidebarCard: WorkbenchSidebarCard?
}

/// What a panel must know about the card that it is in.
nonisolated struct WorkbenchSidebarCard: Equatable, Sendable {
    let isPinned: Bool
    /// False when the window is too narrow for a sidebar beside the editor.
    let canPin: Bool
    /// True when the panel has its own opaque fill below the section.
    var paintsSurface = true
    /// True when the icons are in a row above the header of the section.
    var hasIconRow = false
}

/// Where the pill, its panel and the editor are, for the Float, Grow and Top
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
    /// The Top style: the space of the row of icons above the section, the
    /// distance of the row from the edges of the panel, and the space between
    /// the row and the header of the section.
    static let iconRowHeight: CGFloat = 42
    static let iconRowInset: CGFloat = 8
    static let iconRowHeaderInset: CGFloat = 2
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

    /// The Top style with its sidebar open: the pill lies down.
    var isIconRow: Bool { style == .header && isOpen }

    /// The width that the sidebar takes from the row. A peek takes no more
    /// than the closed pill.
    var columnWidth: CGFloat {
        presentation == .pinned
            ? paneWidth + Self.pinnedExtra(style) : Self.closedColumnWidth
    }

    /// The pill, the panel and their gaps, without the deck's own inset.
    private static func pinnedExtra(_ style: AppearanceSidebarStyle) -> CGFloat {
        switch style {
        case .grow: 40
        // Only the gap of 6 pt, less the deck's own inset of 8 pt.
        case .header: -2
        case .float, .dock: 44
        }
    }

    /// The one surface of the Grow style, from the pill's outer edge.
    var grownWidth: CGFloat { Self.pillWidth + paneWidth + 2 }

    /// The deck-facing edge of what is open, where the split handle sits.
    var openEdge: CGFloat {
        guard isOpen else { return Self.pillInset + Self.pillWidth }
        return switch style {
        case .grow: Self.pillInset + grownWidth
        case .header: paneWidth
        case .float, .dock: Self.floatPanelInset + paneWidth
        }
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
            isOpen && (style == .float || style == .header) ? 6 : 5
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

/// The icons of the lying pill. When not all of them fit in the sidebar, the
/// last place is a menu with the others.
nonisolated struct WorkbenchSidebarIconFit: Equatable, Sendable {
    let visible: [WorkspaceNavigatorMode]
    let hidden: [WorkspaceNavigatorMode]

    /// All icons, in the standing pill.
    init(all modes: [WorkspaceNavigatorMode]) {
        visible = modes
        hidden = []
    }

    /// The icons that fit in `paneWidth`. The icon of the open section is
    /// always visible: it takes the last place before the menu.
    init(
        _ modes: [WorkspaceNavigatorMode], paneWidth: CGFloat, current: WorkspaceNavigatorMode
    ) {
        let places = Self.places(paneWidth: paneWidth)
        guard modes.count > places else {
            visible = modes
            hidden = []
            return
        }
        var visible = Array(modes.prefix(places - 1))
        var hidden = Array(modes.dropFirst(places - 1))
        if let index = hidden.firstIndex(of: current) {
            hidden.remove(at: index)
            hidden.insert(visible.removeLast(), at: 0)
            visible.append(current)
        }
        self.visible = visible
        self.hidden = hidden
    }

    /// The row can end 4 pt from the other edge of the panel, thus all icons
    /// fit in a sidebar of the standard width.
    private static func places(paneWidth: CGFloat) -> Int {
        let free =
            paneWidth - WorkbenchSidebarLayout.iconRowInset - 4
            - WorkbenchSidebarPill.length(buttons: 0)
        return max(3, Int(free / (WorkbenchSidebarPill.iconSize + 2)))
    }
}

/// The motion of the Float, Grow and Top styles. A pointer starts it; a key gives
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
    static let turn = Animation.timingCurve(drawer, duration: 0.28)
    static let flatTravel = Animation.timingCurve(ease, duration: 0.22)
    static let mark = Animation.timingCurve(ease, duration: 0.26)
    static let markFill = Animation.easeInOut(duration: 0.15)
    static let calmFade = Animation.linear(duration: 0.08)

    /// How far a closed floating panel sits toward its edge, and its scale.
    static let floatOffset: CGFloat = 10
    static let floatScale: CGFloat = 0.97
    /// The same distance for the flat panel of the Top style.
    static let flatOffset: CGFloat = 14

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
