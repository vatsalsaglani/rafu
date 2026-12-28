import SwiftUI
import Testing

@testable import RafuApp

/// The pure rules of the Float, Grow and Top sidebars.
@Suite("Sidebar layout rules")
struct WorkbenchSidebarLayoutTests {
    private func layout(
        _ style: AppearanceSidebarStyle, open: Bool = true, pinned: Bool = true,
        width: Double = 300, widest: Double = .infinity
    ) -> WorkbenchSidebarLayout {
        WorkbenchSidebarLayout(
            style: style, isOpen: open, isPinned: pinned, sidebarWidth: width,
            widestPinned: widest)
    }

    @Test("With no stored key the sidebar is the docked one")
    func standard() {
        #expect(WorkbenchSidebarAppearance() == WorkbenchSidebarAppearance(AppearanceValues()))
        #expect(WorkbenchSidebarAppearance().style == .dock)
        #expect(WorkbenchSidebarAppearance().chatAgents == .ownRail)
    }

    @Test("Closed, peek and pinned", arguments: [AppearanceSidebarStyle.float, .grow, .header])
    func presentation(style: AppearanceSidebarStyle) {
        #expect(layout(style, open: false).presentation == .closed)
        #expect(layout(style, open: false, pinned: false).presentation == .closed)
        #expect(layout(style, pinned: false).presentation == .peek)
        #expect(layout(style).presentation == .pinned)
        // Too narrow for a pinned sidebar: a peek, and the pin cannot help.
        #expect(layout(style, widest: 299).presentation == .peek)
        #expect(!layout(style, widest: 299).canPin)
        #expect(layout(style, widest: 300).presentation == .pinned)
    }

    @Test("A docked sidebar never lies over the editor")
    func dockNeverPeeks() {
        #expect(layout(.dock, pinned: false, widest: 0).presentation == .pinned)
    }

    @Test("Only a pinned sidebar takes width from the editor")
    func columnWidth() {
        for style in [AppearanceSidebarStyle.float, .grow, .header] {
            #expect(layout(style, open: false).columnWidth == 38)
            #expect(layout(style, pinned: false).columnWidth == 38)
        }
        // The editor starts at 46 + width + 6 for Float, and + 2 for Grow.
        let inset = RafuMetrics.deckInsetLeading
        #expect(layout(.float).columnWidth + inset == 352)
        #expect(layout(.grow).columnWidth + inset == 348)
        // Top has no strip of its own beside the sidebar.
        #expect(layout(.header).columnWidth == 298)
        #expect(layout(.header).columnWidth + inset == 306)
        // A stored width out of the limits is clamped.
        #expect(layout(.float, width: 5000).paneWidth == 560)
        #expect(layout(.float, width: .nan).paneWidth == 300)
    }

    @Test("A pinned sidebar always leaves the editor 472 pt")
    func editorKeepsItsMinimum() {
        let insets = RafuMetrics.deckInsetLeading + RafuMetrics.deckInsetTrailing
        for style in [AppearanceSidebarStyle.float, .grow, .header] {
            for row in stride(from: 700.0, through: 1300, by: 7) {
                let widest = WorkbenchSidebarLayout.widestPinned(rowWidth: row, style: style)
                for width in stride(from: 220.0, through: 560, by: 10) {
                    let layout = layout(style, width: width, widest: widest)
                    let editor = row - layout.columnWidth - insets
                    let ifPinned =
                        row - self.layout(style, width: width).columnWidth - insets
                    #expect((layout.presentation == .pinned) == (ifPinned >= 472))
                    if layout.presentation == .pinned { #expect(editor >= 472) }
                }
            }
        }
    }

    @Test("In the smallest window the standard width is a peek and 236 pt can be pinned")
    func smallestWindow() {
        let widest = WorkbenchSidebarLayout.widestPinned(rowWidth: 774, style: .float)
        #expect(layout(.float, width: 300, widest: widest).presentation == .peek)
        #expect(layout(.float, width: 236, widest: widest).presentation == .pinned)
        #expect(WorkbenchSidebarLayout.widestPinned(rowWidth: 774, style: .header) == 288)
        // A wide window gives one value, thus a resize draws nothing again.
        #expect(
            WorkbenchSidebarLayout.widestPinned(rowWidth: 1400, style: .grow)
                == WorkbenchSidebarLayout.widestPinned(rowWidth: 2000, style: .grow))
    }

    @Test("The split handle starts at the open edge, also at the closed pill")
    func splitHandle() {
        #expect(layout(.float, open: false).openEdge == 41)
        #expect(layout(.float).openEdge == 346)
        #expect(layout(.grow, pinned: false).openEdge == 343)
        #expect(layout(.float).handleWidth == 9)
        // Closed: the gap to the editor and 3 pt of its card, not an icon.
        #expect(layout(.float, open: false).handleWidth == 8)
        #expect(layout(.header, open: false).openEdge == 41)
        #expect(layout(.header).openEdge == 300)
        #expect(layout(.header, pinned: false).openEdge == 300)
        #expect(layout(.header).handleWidth == 9)
        #expect(layout(.header, open: false).handleWidth == 8)
    }

    @Test("Only an open Top sidebar has its icons in a row")
    func iconRow() {
        #expect(layout(.header).isIconRow && layout(.header, pinned: false).isIconRow)
        #expect(!layout(.header, open: false).isIconRow)
        for style in [AppearanceSidebarStyle.float, .grow, .dock] {
            #expect(!layout(style).isIconRow)
        }
    }

    @Test(
        "A narrow row shows the icons that fit, and a menu",
        arguments: [
            (560.0, 8), (300, 8), (297, 8), (296, 6), (270, 6), (240, 5), (236, 4), (220, 4),
            (100, 2),
        ])
    func iconFit(width: Double, count: Int) {
        let modes = WorkspaceNavigatorMode.allCases
        let fit = WorkbenchSidebarIconFit(modes, paneWidth: width, current: .files)
        #expect(fit.visible == Array(modes.prefix(count)))
        #expect(fit.hidden == Array(modes.dropFirst(count)))
        // The row and the menu stay in the panel.
        let places = count + (fit.hidden.isEmpty ? 0 : 1)
        if width >= 220 {
            #expect(8 + WorkbenchSidebarPill.length(buttons: places) <= width - 4)
        }
    }

    @Test("The open section is always in a narrow row", arguments: WorkspaceNavigatorMode.allCases)
    func openSectionIsVisible(mode: WorkspaceNavigatorMode) {
        let modes = WorkspaceNavigatorMode.allCases
        let fit = WorkbenchSidebarIconFit(modes, paneWidth: 220, current: mode)
        #expect(fit.visible.count == 4 && fit.visible.contains(mode))
        #expect(Set(fit.visible + fit.hidden) == Set(modes) && fit.hidden.count == 4)
        // The icons before it do not move, and the one it replaces comes first.
        #expect(Array(fit.visible.prefix(3)) == Array(modes.prefix(3)))
        if !modes.prefix(4).contains(mode) {
            #expect(fit.visible.last == mode && fit.hidden.first == modes[3])
        }
    }

    @Test("The title bar toggle says what it does")
    func toggleTitle() {
        #expect(layout(.float, open: false).toggleTitle == "Show Sidebar")
        #expect(layout(.float, pinned: false).toggleTitle == "Keep Sidebar Open")
        #expect(layout(.float, widest: 200).toggleTitle == "Hide Sidebar")
        #expect(layout(.float).toggleTitle == "Hide Sidebar")
    }

    @Test("The tip of an icon tells the attention count")
    func tip() {
        #expect(SidebarPillButton.tip("Terminals", attention: 0) == "Terminals")
        #expect(
            SidebarPillButton.tip("Terminals", attention: 1) == "Terminals · 1 needs attention")
        #expect(
            SidebarPillButton.tip("Terminals", attention: 2) == "Terminals · 2 need attention")
    }

    @Test("The pin says why it cannot work")
    func pinTooltip() {
        #expect(
            RafuSidebarPinButton.tooltip(.init(isPinned: false, canPin: true))
                == "Keep open beside the editor")
        #expect(
            RafuSidebarPinButton.tooltip(.init(isPinned: true, canPin: true))
                == "Unpin: the sidebar floats over the editor")
        #expect(
            RafuSidebarPinButton.tooltip(.init(isPinned: false, canPin: false))
                == "Make the window wider to keep the sidebar open")
    }

    @Test("Only a click in the editor closes a peek, on each side")
    func clickOutside() {
        // A window of 1000 x 600 with y up; the panel is 300 pt wide.
        let left = CGRect(x: 46, y: 36, width: 300, height: 530)
        let right = CGRect(x: 654, y: 36, width: 300, height: 530)
        func closes(_ x: CGFloat, _ y: CGFloat, _ edge: WorkbenchSidebarEdge) -> Bool {
            WorkbenchSidebarPeek.isClickInEditor(
                CGPoint(x: x, y: y), panel: edge == .leading ? left : right, edge: edge)
        }
        #expect(closes(600, 300, .leading) && closes(300, 300, .trailing))
        // The panel, the pill and the split handle.
        for x in [20.0, 200, 350] { #expect(!closes(x, 300, .leading)) }
        for x in [980.0, 700, 650] { #expect(!closes(x, 300, .trailing)) }
        // The tabs, the title bar and the status bar.
        for y in [550.0, 590, 10] { #expect(!closes(600, y, .leading)) }
        #expect(
            !WorkbenchSidebarPeek.isClickInEditor(
                CGPoint(x: 600, y: 300), panel: .null, edge: .leading))
    }

    @Test("The arrow keys go round, over the icons that work")
    func arrowKeys() {
        let modes = WorkspaceNavigatorMode.allCases
        func next(_ mode: WorkspaceNavigatorMode, _ key: KeyEquivalent) -> WorkspaceNavigatorMode {
            WorkbenchSidebarPill.item(after: mode, key: key, in: modes)
        }
        #expect(next(.files, .downArrow) == .search)
        #expect(next(.files, .upArrow) == .meetings)
        #expect(next(.meetings, .downArrow) == .files)
        // In a row the reading order is the order, on both sides of the window.
        #expect(next(.files, .rightArrow) == .search)
        #expect(next(.files, .leftArrow) == .meetings)
        #expect(next(.history, .home) == .files)
        #expect(next(.files, .end) == .meetings)
        #expect(
            WorkbenchSidebarPill.item(
                after: WorkspaceNavigatorMode.files, key: .downArrow, in: [.files, .agents])
                == .agents)
        #expect(
            WorkbenchSidebarPill.item(after: WorkspaceNavigatorMode.files, key: .end, in: [])
                == .files)
    }

    @Test("The pill has room for each icon and fits in the smallest window")
    func pillLength() {
        #expect(WorkbenchSidebarPill.length == 285)
        let row = 480 - WindowTitlebarRow.height - RafuMetrics.statusBarHeight
        #expect(WorkbenchSidebarPill.length <= row - 12)
    }

    @Test("The number in a badge is readable in each theme")
    @MainActor func badgeContrast() {
        for choice in RafuThemeChoice.allCases where choice != .system {
            let theme = RafuThemeCatalog.resolved(choice: choice, systemScheme: .dark)
            let warning = ChatTone(hex: theme.ui.warning ?? RafuTheme.defaultWarningHex)
            #expect(
                theme.badgeInk.contrast(with: warning) >= 4.5, "\(choice)")
        }
    }

    @Test("The border runs from corner to corner at each size")
    func threadEnds() {
        for size in [CGSize(width: 36, height: 285), .init(width: 300, height: 600)] {
            let (start, end) = WorkbenchSidebarThread.ends(in: size)
            #expect(abs(start.x + end.x - 1) < 1e-9 && abs(start.y + end.y - 1) < 1e-9)
            #expect(start.x < 0.5 && start.y < 0.5)
            // The top left and bottom right corners are at the ends.
            let from = CGPoint(x: start.x * size.width, y: start.y * size.height)
            let to = CGPoint(x: end.x * size.width, y: end.y * size.height)
            #expect(abs(from.x * (to.x - from.x) + from.y * (to.y - from.y)) < 1e-6)
        }
    }
}
