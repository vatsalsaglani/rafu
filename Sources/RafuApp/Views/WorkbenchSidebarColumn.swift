import SwiftUI

/// The sidebar in the Float and Grow styles. The column itself is only the
/// width that it takes from the editor. The pill and the panel are drawn over
/// it, so an open panel can lie over the editor.
struct WorkbenchPillSidebar: View {
    @Bindable var session: WorkspaceSession
    let edge: WorkbenchSidebarEdge
    let showsShortcutHints: Bool

    @Environment(\.rafuSidebar) private var appearance
    @Environment(\.workbenchWidestSidebar) private var widestPinned
    @Environment(\.rafuMotionLevel) private var level

    var body: some View {
        if session.showsNavigatorRail {
            let layout = WorkbenchSidebarLayout(
                session: session, appearance: appearance, widestPinned: widestPinned)
            WindowDragHandle()
                .frame(width: layout.columnWidth)
                .frame(maxHeight: .infinity)
                .overlay(alignment: edge.seamOverlayAlignment) {
                    ZStack(alignment: edge.seamOverlayAlignment) {
                        if layout.style == .grow {
                            WorkbenchGrownSurface(layout: layout)
                                .padding(edge.side, WorkbenchSidebarLayout.pillInset)
                        }
                        if layout.isOpen { panel(layout) }
                        pill(layout)
                    }
                }
        }
    }

    private func pill(_ layout: WorkbenchSidebarLayout) -> some View {
        WorkbenchSidebarPill(
            session: session, edge: edge, layout: layout, mark: appearance.mark,
            showsShortcutHints: showsShortcutHints
        )
        .background {
            if layout.style == .float {
                WorkbenchSidebarSurface(radius: 18, thread: .pill, shadow: .pill)
            }
        }
        .previewPart(.rail)
        .padding(edge.side, WorkbenchSidebarLayout.pillInset)
        .frame(maxHeight: .infinity)
    }

    private func panel(_ layout: WorkbenchSidebarLayout) -> some View {
        let isFloat = layout.style == .float
        return WorkbenchSidebarPanelCard(session: session, edge: edge, layout: layout)
            .padding(
                edge.side,
                isFloat
                    ? WorkbenchSidebarLayout.floatPanelInset
                    : WorkbenchSidebarLayout.growPanelInset
            )
            .padding(.top, WorkbenchSidebarLayout.panelTop + (isFloat ? 0 : 2))
            .padding(.bottom, WorkbenchSidebarLayout.panelBottom + (isFloat ? 0 : 2))
            .transition(WorkbenchSidebarPanelTransition(isFloat: isFloat, edge: edge, level: level))
    }
}

extension WorkbenchSidebarEdge {
    var side: Edge.Set { self == .leading ? .leading : .trailing }
}

/// The open section: a card of its own in Float, a part of the grown pill in Grow.
private struct WorkbenchSidebarPanelCard: View {
    @Bindable var session: WorkspaceSession
    let edge: WorkbenchSidebarEdge
    let layout: WorkbenchSidebarLayout

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuMotionLevel) private var level
    @Environment(WorkbenchSidebarPeek.self) private var peek: WorkbenchSidebarPeek?
    /// Counts the sections that a click showed. Each one fades in.
    @State private var clickedSections = 0

    var body: some View {
        let isFloat = layout.style == .float
        WorkspaceSidebarPanelView(session: session)
            .keyframeAnimator(initialValue: 1.0, trigger: clickedSections) { content, opacity in
                content.opacity(opacity)
            } keyframes: { _ in
                MoveKeyframe(0.35)
                LinearKeyframe(1, duration: 0.12, timingCurve: .easeOut)
            }
            .onChange(of: session.navigatorMode) {
                guard level == .full, NSApp.currentEvent?.type == .leftMouseUp else { return }
                clickedSections += 1
            }
            .environment(
                \.workbenchSidebarCard,
                WorkbenchSidebarCard(
                    isPinned: layout.presentation == .pinned, canPin: layout.canPin)
            )
            .frame(width: layout.paneWidth, alignment: edge.frameAlignment)
            .frame(maxHeight: .infinity, alignment: .top)
            .clipShape(.rect(cornerRadius: isFloat ? 12 : 0, style: .continuous))
            .background {
                if isFloat {
                    WorkbenchSidebarSurface(
                        radius: 12, thread: .panel,
                        shadow: layout.presentation == .peek ? .peek : .none)
                }
            }
            .overlay {
                if isFloat { WorkbenchSidebarThread(radius: 12, thread: .panel) }
            }
            .overlay(alignment: edge.frameAlignment) {
                if !isFloat {
                    Rectangle()
                        .fill(theme.palette.borderSubtle)
                        .frame(width: 1)
                        .padding(.vertical, 14)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            // The editor below a peek gets no click and no text pointer.
            .contentShape(.rect)
            .pointerStyle(.default)
            .background { if let peek { WorkbenchSidebarPeekMarker(peek: peek) } }
            .onExitCommand {
                if layout.presentation == .peek { session.isSidebarCollapsed = true }
            }
            .previewPart(.sidebar)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Sidebar")
    }
}

/// The one surface of the Grow style. Closed it is the pill, open it holds
/// the icons and the section. The icons do not move.
private struct WorkbenchGrownSurface: View {
    let layout: WorkbenchSidebarLayout
    @Environment(\.rafuMotionLevel) private var level

    var body: some View {
        let isOpen = layout.isOpen
        WorkbenchSidebarSurface(
            radius: isOpen ? 14 : 18, thread: .pill,
            shadow: layout.presentation == .peek ? .peek : .pill
        )
        .frame(width: isOpen ? layout.grownWidth : WorkbenchSidebarLayout.pillWidth)
        .frame(maxHeight: isOpen ? .infinity : WorkbenchSidebarPill.height)
        .padding(.top, isOpen ? WorkbenchSidebarLayout.panelTop : 0)
        .padding(.bottom, isOpen ? WorkbenchSidebarLayout.panelBottom : 0)
        .frame(maxHeight: .infinity)
        .transaction { transaction in
            WorkbenchSidebarMotion.replace(
                in: &transaction, with: WorkbenchSidebarMotion.growSurface, level: level)
        }
    }
}

/// How the panel comes and goes. Float: it fades, and moves out of the pill.
/// Grow: it fades in after the surface has grown.
struct WorkbenchSidebarPanelTransition: Transition {
    let isFloat: Bool
    let edge: WorkbenchSidebarEdge
    let level: RafuMotionLevel

    func body(content: Content, phase: TransitionPhase) -> some View {
        let travels = isFloat && level == .full && !phase.isIdentity
        let fade =
            isFloat
            ? WorkbenchSidebarMotion.panelFade
            : phase == .didDisappear
                ? WorkbenchSidebarMotion.growFadeOut : WorkbenchSidebarMotion.growFadeIn
        content
            .transaction { transaction in
                WorkbenchSidebarMotion.replace(
                    in: &transaction, with: fade, level: level, travels: false)
            } body: {
                $0.opacity(phase.isIdentity ? 1 : 0)
            }
            .transaction { transaction in
                WorkbenchSidebarMotion.replace(
                    in: &transaction, with: WorkbenchSidebarMotion.panelTravel, level: level)
            } body: {
                $0.modifier(WorkbenchSidebarPanelPose(closed: travels ? 1 : 0, edge: edge))
            }
    }
}

/// The floating panel on its way: 0 is open, 1 is at the pill.
struct WorkbenchSidebarPanelPose: ViewModifier {
    let closed: CGFloat
    let edge: WorkbenchSidebarEdge

    func body(content: Content) -> some View {
        content
            .scaleEffect(
                1 - closed * (1 - WorkbenchSidebarMotion.floatScale),
                anchor: edge == .leading ? .leading : .trailing
            )
            .offset(x: edge.seamOffset(distance: -closed * WorkbenchSidebarMotion.floatOffset))
    }
}

/// The pin in the header of each panel, only in a floating or grown sidebar.
/// It changes the setting, thus each window follows. It is not a second
/// sidebar toggle: it never hides the sidebar.
struct RafuSidebarPinButton: View {
    @Environment(\.workbenchSidebarCard) private var card
    @Environment(\.rafuMotionLevel) private var level
    @Environment(AppearanceSettings.self) private var settings: AppearanceSettings?

    var body: some View {
        if let card {
            RafuIconButton(
                "Keep Sidebar Open", icon: "pin", tooltip: Self.tooltip(card),
                isActive: card.isPinned, size: 22
            ) {
                WorkbenchSidebarMotion.perform(level) {
                    (settings ?? .shared).set(.sidebarPinned, to: .flag(!card.isPinned))
                }
            }
            .disabled(!card.canPin)
        }
    }

    nonisolated static func tooltip(_ card: WorkbenchSidebarCard) -> String {
        guard card.canPin else { return "Make the window wider to keep the sidebar open" }
        return card.isPinned
            ? "Unpin: the sidebar floats over the editor" : "Keep open beside the editor"
    }
}

// MARK: - The surface

/// The solid surface of the pill and of its panel. It is a card, not a part
/// of the window frame, so it stays opaque in a frosted window.
struct WorkbenchSidebarSurface: View {
    enum Shadow { case none, pill, peek }

    let radius: CGFloat
    let thread: WorkbenchSidebarThread.Kind
    let shadow: Shadow
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let color = Self.shadow(theme)
        shape
            .fill(theme.palette.elevatedBackground)
            .shadow(
                color: shadow == .none ? .clear : color, radius: shadow == .peek ? 15 : 5,
                y: shadow == .peek ? 10 : 3
            )
            .shadow(color: shadow == .peek ? color : .clear, radius: 3, y: 2)
            .overlay { WorkbenchSidebarThread(radius: radius, thread: thread) }
    }

    static func shadow(_ theme: RafuTheme) -> Color {
        theme.isDark
            ? .black.opacity(0.55)
            : Color(red: 60 / 255, green: 45 / 255, blue: 20 / 255, opacity: 0.22)
    }
}

/// The 1 pt border with the thread: the accent at the top, violet at the bottom.
struct WorkbenchSidebarThread: View {
    enum Kind { case pill, panel }

    let radius: CGFloat
    let thread: Kind
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let palette = theme.palette
        let isPill = thread == .pill
        Group {
            if contrast == .increased {
                shape.strokeBorder(palette.borderStrong)
            } else {
                GeometryReader { proxy in
                    let ends = Self.ends(in: proxy.size)
                    shape.strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(
                                    color: palette.accent.opacity(isPill ? 0.6 : 0.5), location: 0),
                                .init(color: palette.borderSubtle, location: isPill ? 0.4 : 0.35),
                                .init(color: palette.borderSubtle, location: isPill ? 0.6 : 0.7),
                                .init(
                                    color: palette.violet.opacity(isPill ? 0.6 : 0.5), location: 1),
                            ], startPoint: ends.start, endPoint: ends.end))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The ends of a gradient at 165 degrees, by the rule of CSS: the first
    /// and the last colour are at two corners, at each size.
    nonisolated static func ends(in size: CGSize) -> (start: UnitPoint, end: UnitPoint) {
        guard size.width > 0, size.height > 0 else { return (.top, .bottom) }
        let angle = 165 * CGFloat.pi / 180
        let direction = CGVector(dx: sin(angle), dy: -cos(angle))
        let half = (abs(size.width * direction.dx) + abs(size.height * direction.dy)) / 2
        let x = half * direction.dx / size.width
        let y = half * direction.dy / size.height
        return (UnitPoint(x: 0.5 - x, y: 0.5 - y), UnitPoint(x: 0.5 + x, y: 0.5 + y))
    }
}
