import SwiftUI

/// The icon strip of the Float, Grow and Top styles: a pill in the vertical
/// centre of its window edge. In the Top style it lies down at the top of the
/// open sidebar. It has the modes, badges and keys of `WorkspaceActivityRail`,
/// which the Dock style keeps.
struct WorkbenchSidebarPill: View {
    /// What the keyboard focus can be on.
    enum Item: Hashable {
        case mode(WorkspaceNavigatorMode)
        case more
    }

    @Bindable var session: WorkspaceSession
    let edge: WorkbenchSidebarEdge
    let layout: WorkbenchSidebarLayout
    let mark: AppearanceSidebarMark
    var showsShortcutHints = false

    @Environment(\.rafuTheme) private var theme
    @FocusState private var focusedItem: Item?

    nonisolated static let iconSize: CGFloat = 28
    nonisolated static let length = length(buttons: WorkspaceNavigatorMode.allCases.count)

    /// The pill from end to end. The icons do not grow with the text.
    nonisolated static func length(buttons: Int) -> CGFloat { iconOffset(buttons) + 2 }

    /// Where an icon starts, from the start of the pill: the border and the
    /// padding, the app mark, the line, and the icons before it, each with a
    /// gap of 2 pt.
    nonisolated static func iconOffset(_ index: Int) -> CGFloat {
        4 + iconSize + 2 + 7 + 2 + CGFloat(index) * (iconSize + 2)
    }

    var body: some View {
        let isRow = layout.isIconRow
        let fit =
            isRow
            ? WorkbenchSidebarIconFit(
                WorkspaceNavigatorMode.allCases, paneWidth: layout.paneWidth,
                current: session.navigatorMode)
            : WorkbenchSidebarIconFit(all: WorkspaceNavigatorMode.allCases)
        let length = Self.length(buttons: fit.visible.count + (fit.hidden.isEmpty ? 0 : 1))
        // One layout that turns, so each icon stays the same view and travels.
        let stack =
            isRow ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 2))
        stack {
            SidebarPillAppMark()
            Rectangle()
                .fill(theme.palette.borderSubtle)
                .frame(width: isRow ? 1 : 14, height: isRow ? 14 : 1)
                .padding(isRow ? .horizontal : .vertical, 3)
                .accessibilityHidden(true)
            ForEach(fit.visible, id: \.self) { mode in
                SidebarPillButton(
                    session: session, mode: mode, isOpen: layout.isOpen, isRow: isRow, mark: mark,
                    edge: edge, isFocused: focusedItem == .mode(mode),
                    showsShortcutHint: showsShortcutHints
                )
                .focused($focusedItem, equals: .mode(mode))
            }
            if !fit.hidden.isEmpty {
                SidebarPillMoreButton(
                    session: session, modes: fit.hidden, mark: mark, edge: edge,
                    isFocused: focusedItem == .more
                )
                .focused($focusedItem, equals: .more)
            }
        }
        .padding(4)
        .frame(
            width: isRow ? length : WorkbenchSidebarLayout.pillWidth,
            height: isRow ? WorkbenchSidebarLayout.pillWidth : length
        )
        .background(alignment: .topLeading) {
            if session.isNavigatorModeAvailable(session.navigatorMode),
                let index = fit.visible.firstIndex(of: session.navigatorMode)
            {
                SidebarPillMark(
                    isOpen: layout.isOpen, isPinned: layout.presentation == .pinned, isRow: isRow,
                    mark: mark, edge: edge, distance: Self.iconOffset(index))
            }
        }
        .onKeyPress(
            keys: isRow
                ? [.leftArrow, .rightArrow, .home, .end] : [.upArrow, .downArrow, .home, .end]
        ) { press in
            guard let focusedItem else { return .ignored }
            let modes = fit.visible.filter(session.isNavigatorModeAvailable).map(Item.mode)
            self.focusedItem = Self.item(
                after: focusedItem, key: press.key, in: modes + (fit.hidden.isEmpty ? [] : [.more]))
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Navigator")
    }

    /// The icon that an arrow key goes to. The ends are joined.
    nonisolated static func item<Item: Equatable>(
        after item: Item, key: KeyEquivalent, in items: [Item]
    ) -> Item {
        guard let index = items.firstIndex(of: item) else { return items.first ?? item }
        switch key {
        case .downArrow, .rightArrow: return items[(index + 1) % items.count]
        case .upArrow, .leftArrow: return items[(index + items.count - 1) % items.count]
        case .home: return items[0]
        case .end: return items[items.count - 1]
        default: return item
        }
    }
}

/// Rafu's mark at the top of the pill. Identity only, as in the rail.
struct SidebarPillAppMark: View {
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        ZStack {
            RafuSeamGlyph.Panes().fill(theme.palette.textPrimary.opacity(0.22))
            RafuSeamGlyph.Thread()
                .stroke(
                    theme.palette.textPrimary,
                    style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 15, height: 15)
        .frame(width: WorkbenchSidebarPill.iconSize, height: WorkbenchSidebarPill.iconSize)
        .background(theme.palette.tabActiveBackground, in: .circle)
        .overlay(Circle().strokeBorder(theme.palette.borderSubtle))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The one mark that moves between the icons. A ring: the last section, with
/// the sidebar closed. A disc: the section is open. A disc with a stitch
/// toward the panel: the sidebar is pinned. In a row the panel is below.
struct SidebarPillMark: View {
    let isOpen: Bool
    let isPinned: Bool
    var isRow = false
    let mark: AppearanceSidebarMark
    let edge: WorkbenchSidebarEdge
    /// From the start of the pill, along it.
    let distance: CGFloat

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuMotionLevel) private var level

    var body: some View {
        let palette = theme.palette
        let isTinted = mark == .tinted
        ZStack {
            Circle()
                .fill(isTinted ? palette.selection : palette.textPrimary)
                .shadow(
                    color: isTinted ? .clear : WorkbenchSidebarSurface.shadow(theme), radius: 2,
                    y: 1
                )
                .opacity(isOpen ? 1 : 0)
            Circle()
                .strokeBorder(
                    isOpen ? palette.accent : palette.borderStrong, lineWidth: 1.5
                )
                .opacity(isOpen && !isTinted ? 0 : 1)
        }
        .frame(width: WorkbenchSidebarPill.iconSize, height: WorkbenchSidebarPill.iconSize)
        .overlay(alignment: isRow ? .bottom : edge == .leading ? .trailing : .leading) {
            Capsule()
                .fill(palette.textPrimary)
                .frame(width: isRow ? 3 : 7, height: isRow ? 7 : 3)
                .offset(x: isRow ? 0 : edge.seamOffset(distance: 8), y: isRow ? 8 : 0)
                .opacity(isPinned ? 1 : 0)
        }
        .transaction { transaction in
            WorkbenchSidebarMotion.replace(
                in: &transaction, with: WorkbenchSidebarMotion.markFill, level: level)
        }
        // The place comes from the motions below, not from the one of the fill.
        .geometryGroup()
        .offset(x: isRow ? distance : 4, y: isRow ? 4 : distance)
        // When the pill turns, the mark stays with its icon.
        .transaction(value: isRow) { transaction in
            WorkbenchSidebarMotion.replace(
                in: &transaction, with: WorkbenchSidebarMotion.turn, level: level)
        }
        .transaction { transaction in
            WorkbenchSidebarMotion.replace(
                in: &transaction, with: WorkbenchSidebarMotion.mark, level: level)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct SidebarPillButton: View {
    @Bindable var session: WorkspaceSession
    let mode: WorkspaceNavigatorMode
    let isOpen: Bool
    let isRow: Bool
    let mark: AppearanceSidebarMark
    let edge: WorkbenchSidebarEdge
    let isFocused: Bool
    let showsShortcutHint: Bool

    @Environment(\.rafuMotionLevel) private var level
    @State private var isHovering = false
    @State private var showsTip = false

    var body: some View {
        let isEnabled = session.isNavigatorModeAvailable(mode)
        let isCurrent = isEnabled && session.navigatorMode == mode
        let attention =
            mode == .terminals
            ? TerminalsPanelModel.attentionCount(sessions: session.terminal.sessions) : 0
        Button(mode.title, glyph: mode.glyph) {
            showsTip = false
            WorkbenchSidebarMotion.perform(level) { session.selectNavigatorRailIcon(mode) }
        }
        .buttonStyle(
            SidebarPillButtonStyle(
                isCurrent: isCurrent, isOpen: isOpen, mark: mark, isHovering: isHovering,
                isFocused: isFocused, badge: attention,
                hint: showsShortcutHint && isEnabled ? mode.shortcutDigit : nil)
        )
        .focusEffectDisabled()
        .disabled(!isEnabled)
        .onHover { isHovering = $0 }
        .modifier(
            SidebarPillTipPlace(
                text: Self.tip(
                    NavigatorRailPresentation.tooltip(
                        title: mode.title, isEnabled: isEnabled,
                        isActive: isCurrent && isOpen,
                        disabledReason: session.navigatorModeUnavailableReason(mode)),
                    attention: attention),
                shortcut: isEnabled ? mode.shortcutLabel : nil, isRow: isRow, edge: edge,
                isHovering: isHovering, isFocused: isFocused, isShown: $showsTip)
        )
        .accessibilityHint(mode.shortcutHint)
        .accessibilityAddTraits(isCurrent && isOpen ? .isSelected : [])
        .accessibilityValue(
            NavigatorRailPresentation.accessibilityValue(
                isActive: isCurrent && isOpen, attentionCount: attention) ?? "")
    }
}

extension SidebarPillButton {
    nonisolated static func tip(_ text: String, attention: Int) -> String {
        guard attention > 0 else { return text }
        return "\(text) · \(attention) \(attention == 1 ? "needs" : "need") attention"
    }
}

/// The last place of a row that is too short for all icons: a menu with the
/// other sections. It has their keys in the View menu, not here.
struct SidebarPillMoreButton: View {
    @Bindable var session: WorkspaceSession
    let modes: [WorkspaceNavigatorMode]
    let mark: AppearanceSidebarMark
    let edge: WorkbenchSidebarEdge
    let isFocused: Bool

    @Environment(\.rafuMotionLevel) private var level
    @State private var isHovering = false
    @State private var showsTip = false

    var body: some View {
        let attention =
            modes.contains(.terminals)
            ? TerminalsPanelModel.attentionCount(sessions: session.terminal.sessions) : 0
        Menu {
            ForEach(modes, id: \.self) { mode in
                Button(
                    SidebarPillButton.tip(
                        mode.title, attention: mode == .terminals ? attention : 0),
                    menuGlyph: mode.glyph
                ) {
                    WorkbenchSidebarMotion.perform(level) { session.selectNavigatorRailIcon(mode) }
                }
                .disabled(!session.isNavigatorModeAvailable(mode))
            }
        } label: {
            Label("More sections", systemImage: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(
            SidebarPillButtonStyle(
                isCurrent: false, isOpen: true, mark: mark, isHovering: isHovering,
                isFocused: isFocused, badge: attention, hint: nil)
        )
        .menuIndicator(.hidden)
        .fixedSize()
        .focusEffectDisabled()
        .onHover { isHovering = $0 }
        .modifier(
            SidebarPillTipPlace(
                text: SidebarPillButton.tip("More sections", attention: attention), shortcut: nil,
                isRow: true, edge: edge, isHovering: isHovering, isFocused: isFocused,
                isShown: $showsTip)
        )
        .accessibilityLabel("More sections")
        .accessibilityValue(
            NavigatorRailPresentation.accessibilityValue(
                isActive: false, attentionCount: attention) ?? "")
    }
}

/// Shows the tooltip of an icon: beside a standing pill and below a lying one.
/// Below, it starts at the side of the window edge, so it stays in the window.
private struct SidebarPillTipPlace: ViewModifier {
    let text: String
    let shortcut: String?
    let isRow: Bool
    let edge: WorkbenchSidebarEdge
    let isHovering: Bool
    let isFocused: Bool
    @Binding var isShown: Bool

    @Environment(\.rafuMotionLevel) private var level

    func body(content: Content) -> some View {
        content
            .overlay(alignment: isRow ? edge.seamOverlayAlignment : edge.frameAlignment) {
                if isShown {
                    SidebarPillTip(text: text, shortcut: shortcut)
                        .offset(
                            x: isRow
                                ? 0 : edge.seamOffset(distance: WorkbenchSidebarPill.iconSize + 9),
                            y: isRow ? WorkbenchSidebarPill.iconSize + 6 : 0
                        )
                        .transition(.opacity)
                }
            }
            // The tip waits for the pointer, and shows at once for the keyboard.
            .task(id: isHovering || isFocused) {
                guard isHovering || isFocused else {
                    withAnimation(level.once(.easeOut(duration: 0.12))) { isShown = false }
                    return
                }
                if !isFocused {
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    withAnimation(level.once(.easeOut(duration: 0.12))) { isShown = true }
                } else {
                    isShown = true
                }
            }
    }
}

/// The look of one icon, with each state as a value.
struct SidebarPillButtonStyle: ButtonStyle {
    let isCurrent: Bool
    let isOpen: Bool
    let mark: AppearanceSidebarMark
    let isHovering: Bool
    let isFocused: Bool
    let badge: Int
    let hint: Character?

    func makeBody(configuration: Configuration) -> some View {
        StyleBody(configuration: configuration, style: self)
    }

    private struct StyleBody: View {
        let configuration: Configuration
        let style: SidebarPillButtonStyle
        @Environment(\.rafuTheme) private var theme
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.rafuMotionLevel) private var level

        private var isOnDisc: Bool { style.isCurrent && style.isOpen }

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.rafu(12.5, weight: isOnDisc ? .semibold : .regular))
                .foregroundStyle(foreground)
                // At once: a glyph that fades with its disc is grey on grey.
                .animation(nil, value: isOnDisc)
                .frame(
                    width: WorkbenchSidebarPill.iconSize, height: WorkbenchSidebarPill.iconSize
                )
                .background { if style.isHovering && isEnabled && !isOnDisc { wash } }
                .overlay {
                    if style.isFocused {
                        Circle().stroke(theme.palette.focusRing, lineWidth: 2).padding(-2)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if style.badge > 0 { badge }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let hint = style.hint { shortcut(hint) }
                }
                .contentShape(.circle)
                .scaleEffect(configuration.isPressed && level == .full ? 0.94 : 1)
                .rafuAnimateOnce(
                    .easeOut(duration: 0.1), reduced: nil, value: configuration.isPressed)
        }

        private var foreground: Color {
            guard isEnabled else { return theme.palette.textMuted }
            if isOnDisc, style.mark == .solid { return theme.palette.appBackground }
            return style.isCurrent || style.isHovering
                ? theme.palette.textPrimary : theme.palette.textSecondary
        }

        private var wash: some View {
            Circle().fill(
                theme.palette.hover.mix(with: theme.palette.textPrimary, by: 0.07, in: .device)
                    .opacity(0.86))
        }

        private var badge: some View {
            Text(style.badge > 99 ? "99+" : "\(style.badge)")
                .font(.rafu(9, weight: .bold))
                .foregroundStyle(theme.badgeInk.color)
                .padding(.horizontal, 3)
                .frame(minWidth: 13, minHeight: 13)
                .background(theme.palette.warning, in: .capsule)
                .background(Capsule().fill(theme.palette.elevatedBackground).padding(-1.5))
                .offset(x: 4, y: -3)
        }

        private func shortcut(_ digit: Character) -> some View {
            Text(String(digit))
                .font(.rafu(9, design: .monospaced))
                .foregroundStyle(theme.palette.appBackground)
                .padding(.horizontal, 3)
                .background(theme.palette.textPrimary, in: .rect(cornerRadius: 4))
                .offset(x: 5, y: 4)
                .accessibilityHidden(true)
        }
    }
}

extension RafuTheme {
    /// The number on a warning badge: the frame colour, or the text colour in
    /// a theme where the frame colour is not readable there.
    nonisolated var badgeInk: ChatTone {
        let warning = ChatTone(hex: ui.warning ?? Self.defaultWarningHex)
        let frame = ChatTone(hex: ui.appBackground)
        return frame.contrast(with: warning) >= ChatStyle.textContrast
            ? frame : ChatTone(hex: ui.textPrimary)
    }
}

/// The tooltip of an icon: beside the pill, with the key in a quieter tone.
struct SidebarPillTip: View {
    let text: String
    let shortcut: String?
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Text(text).font(.rafu(11.5, weight: .medium))
            if let shortcut {
                Text(shortcut).font(.rafu(10.5, design: .monospaced)).opacity(0.75)
            }
        }
        .foregroundStyle(theme.palette.appBackground)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(theme.palette.textPrimary, in: .rect(cornerRadius: 6))
        .shadow(color: .black.opacity(0.3), radius: 5, y: 3)
        .fixedSize()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
