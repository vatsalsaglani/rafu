import SwiftUI

/// The icon strip of the Float and Grow styles: a pill in the vertical centre
/// of its window edge. It has the modes, badges and keys of
/// `WorkspaceActivityRail`, which the Dock style keeps.
struct WorkbenchSidebarPill: View {
    @Bindable var session: WorkspaceSession
    let edge: WorkbenchSidebarEdge
    let layout: WorkbenchSidebarLayout
    let mark: AppearanceSidebarMark
    var showsShortcutHints = false

    @Environment(\.rafuTheme) private var theme
    @FocusState private var focusedMode: WorkspaceNavigatorMode?

    nonisolated static let iconSize: CGFloat = 28
    nonisolated static let height = iconTop(WorkspaceNavigatorMode.allCases.count) + 2

    /// The top of an icon in the pill: the border and the padding, the app
    /// mark, the line, and the icons before it, each with a gap of 2 pt.
    nonisolated static func iconTop(_ index: Int) -> CGFloat {
        4 + iconSize + 2 + 7 + 2 + CGFloat(index) * (iconSize + 2)
    }

    var body: some View {
        let modes = WorkspaceNavigatorMode.allCases
        VStack(spacing: 2) {
            SidebarPillAppMark()
            Rectangle()
                .fill(theme.palette.borderSubtle)
                .frame(width: 14, height: 1)
                .padding(.vertical, 3)
                .accessibilityHidden(true)
            ForEach(modes, id: \.self) { mode in
                SidebarPillButton(
                    session: session, mode: mode, isOpen: layout.isOpen, mark: mark, edge: edge,
                    isFocused: focusedMode == mode, showsShortcutHint: showsShortcutHints
                )
                .focused($focusedMode, equals: mode)
            }
        }
        .padding(4)
        .frame(width: WorkbenchSidebarLayout.pillWidth, height: Self.height)
        .background(alignment: .top) {
            if session.isNavigatorModeAvailable(session.navigatorMode),
                let index = modes.firstIndex(of: session.navigatorMode)
            {
                SidebarPillMark(
                    isOpen: layout.isOpen, isPinned: layout.presentation == .pinned, mark: mark,
                    edge: edge, top: Self.iconTop(index))
            }
        }
        .onKeyPress(keys: [.upArrow, .downArrow, .home, .end]) { press in
            guard let focusedMode else { return .ignored }
            self.focusedMode = Self.mode(
                after: focusedMode, key: press.key,
                in: modes.filter(session.isNavigatorModeAvailable))
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Navigator")
    }

    /// The icon that an arrow key goes to. The ends are joined.
    nonisolated static func mode(
        after mode: WorkspaceNavigatorMode, key: KeyEquivalent, in modes: [WorkspaceNavigatorMode]
    ) -> WorkspaceNavigatorMode {
        guard let index = modes.firstIndex(of: mode) else { return modes.first ?? mode }
        switch key {
        case .downArrow: return modes[(index + 1) % modes.count]
        case .upArrow: return modes[(index + modes.count - 1) % modes.count]
        case .home: return modes[0]
        case .end: return modes[modes.count - 1]
        default: return mode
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
/// toward the panel: the sidebar is pinned.
struct SidebarPillMark: View {
    let isOpen: Bool
    let isPinned: Bool
    let mark: AppearanceSidebarMark
    let edge: WorkbenchSidebarEdge
    let top: CGFloat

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
        .overlay(alignment: edge == .leading ? .trailing : .leading) {
            Capsule()
                .fill(palette.textPrimary)
                .frame(width: 7, height: 3)
                .offset(x: edge.seamOffset(distance: 8))
                .opacity(isPinned ? 1 : 0)
        }
        .transaction { transaction in
            WorkbenchSidebarMotion.replace(
                in: &transaction, with: WorkbenchSidebarMotion.markFill, level: level)
        }
        .offset(y: top)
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
        .overlay(alignment: edge.frameAlignment) {
            if showsTip {
                SidebarPillTip(
                    text: Self.tip(
                        NavigatorRailPresentation.tooltip(
                            title: mode.title, isEnabled: isEnabled,
                            isActive: isCurrent && isOpen,
                            disabledReason: session.navigatorModeUnavailableReason(mode)),
                        attention: attention),
                    shortcut: isEnabled ? mode.shortcutLabel : nil
                )
                .offset(x: edge.seamOffset(distance: WorkbenchSidebarPill.iconSize + 9))
                .transition(.opacity)
            }
        }
        // The tip waits for the pointer, and shows at once for the keyboard.
        .task(id: isHovering || isFocused) {
            guard isHovering || isFocused else {
                withAnimation(level.once(.easeOut(duration: 0.12))) { showsTip = false }
                return
            }
            if !isFocused {
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                withAnimation(level.once(.easeOut(duration: 0.12))) { showsTip = true }
            } else {
                showsTip = true
            }
        }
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
