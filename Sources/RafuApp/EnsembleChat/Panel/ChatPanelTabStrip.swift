import SwiftUI

/// What one tab of the panel shows.
struct ChatPanelTabLabel: Equatable {
    let title: String
    let symbol: String
    /// Set for a web card: the mark of its site takes the place of the symbol.
    var site: CanvasWebSiteMark?
    /// "127.0.0.1:8777", for the tooltip, when the title does not say it.
    var detail: String?
    var isAsleep = false

    var hasSiteMark: Bool { site.map { $0 != .none } ?? false }

    /// The tooltip and the VoiceOver name.
    var spoken: String {
        [title, detail, isAsleep ? "Sleeping" : nil].compactMap(\.self).joined(separator: ", ")
    }
}

/// The top row of the panel: the tabs, then Add, full size and Close. The open
/// tab always shows its name. The others do while there is space; the web tabs
/// lose theirs first, because a site has its own mark. In a narrow panel the
/// tabs scroll, and a menu lists all of them by name.
struct ChatPanelTabStrip: View {
    /// More tabs than this never fit with their names.
    private static let namedTabs = 12

    private enum Names { case all, unmarked, openOnly }

    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    let board: CanvasBoardState
    let selection: ChatPanelSelection
    let item: ChatPanelItem
    let items: [ChatPanelItem]
    /// The closed tabs, for the menu.
    var closedItems: [ChatPanelItem] = []
    let label: (ChatPanelItem) -> ChatPanelTabLabel
    var isFocused: FocusState<Bool>.Binding
    let choose: (ChatPanelItem) -> Void
    /// Closes tabs; the cards stay on the board.
    let close: (Set<ChatPanelItem>) -> Void
    /// Removes the card from the board.
    let remove: (ChatPanelItem) -> Void
    let add: (ChatPanelAddChoice) -> Void
    /// Return on the focused strip gives the keyboard to the open card.
    let enterContent: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            tabs
            addButton
            if !isFrame {
                iconButton(
                    selection.isFullSize ? "Side Panel Size" : "Full Size",
                    symbol: selection.isFullSize
                        ? "arrow.down.right.and.arrow.up.left"
                        : "arrow.up.left.and.arrow.down.right"
                ) { selection.isFullSize.toggle() }
            }
            iconButton("Close Side Panel", symbol: "xmark") {
                selection.isFullSize = false
                selection.item = nil
            }
        }
        .padding(.horizontal, 6)
        .rafuFrame(height: 38)
        .background(
            LinearGradient(
                colors: [
                    theme.palette.accent.opacity(style.isFlat ? 0 : ChatStyle.washFill),
                    theme.palette.accent.opacity(0),
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(
                    style.line(
                        style.isFlat
                            ? theme.palette.borderStrong : theme.palette.accent.opacity(0.5),
                        theme.palette.borderSubtle)
                )
                .frame(height: style.lineWidth)
                .accessibilityHidden(true)
        }
    }

    private var tabs: some View {
        let labels = items.map { (item: $0, label: label($0)) }
        return ViewThatFits(in: .horizontal) {
            if items.count <= Self.namedTabs {
                fittingRow(labels, names: .all)
                fittingRow(labels, names: .unmarked)
            }
            HStack(spacing: 2) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) { row(labels, names: .openOnly) }
                        .scrollIndicators(.never)
                        .onChange(of: item, initial: true) { _, item in proxy.scrollTo(item) }
                }
                .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
                allTabsMenu(labels)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusable()
        .focusEffectDisabled()
        .focused(isFocused)
        .onKeyPress(.leftArrow) { move(forward: false) }
        .onKeyPress(.rightArrow) { move(forward: true) }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            guard item != .links else { return .ignored }
            close([item])
            return .handled
        }
        .onKeyPress(.return) {
            enterContent()
            return .handled
        }
        .overlay {
            if isFocused.wrappedValue {
                RoundedRectangle(cornerRadius: RafuMetrics.radiusControl, style: .continuous)
                    .strokeBorder(theme.palette.focusRing, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Side panel tabs")
    }

    /// The tabs with their names, and the menu when it has a closed tab.
    private func fittingRow(
        _ labels: [(item: ChatPanelItem, label: ChatPanelTabLabel)], names: Names
    ) -> some View {
        HStack(spacing: 2) {
            row(labels, names: names)
            if !closedItems.isEmpty { allTabsMenu(labels) }
        }
    }

    private func row(
        _ labels: [(item: ChatPanelItem, label: ChatPanelTabLabel)], names: Names
    ) -> some View {
        HStack(spacing: 3) {
            ForEach(labels, id: \.item) { tab in
                ChatPanelTab(
                    label: tab.label, isOpen: tab.item == item,
                    // The links have an icon that no other tab has.
                    showsName: tab.item != .links
                        && (names == .all || names == .unmarked && !tab.label.hasSiteMark),
                    close: tab.item == .links ? nil : { close([tab.item]) },
                    closeHelp: tab.item.cardID == nil
                        ? "Close Tab" : "Close Tab. The card stays on the board."
                ) { choose(tab.item) }
                .contextMenu { if tab.item != .links { tabMenu(tab.item) } }
                .id(tab.item)
            }
        }
        .padding(.vertical, 5)
    }

    @ViewBuilder
    private func tabMenu(_ tab: ChatPanelItem) -> some View {
        let others = Set(items.filter { $0 != tab && $0 != .links })
        Button("Close Tab", systemImage: "xmark") { close([tab]) }
        Button("Close Other Tabs") {
            choose(tab)
            close(others)
        }
        .disabled(others.isEmpty)
        if tab.cardID != nil {
            Divider()
            Button("Remove from the Board…", systemImage: "trash", role: .destructive) {
                remove(tab)
            }
        }
    }

    private func allTabsMenu(_ labels: [(item: ChatPanelItem, label: ChatPanelTabLabel)])
        -> some View
    {
        Menu {
            ForEach(labels, id: \.item) { tab in
                Toggle(
                    isOn: Binding(get: { tab.item == item }, set: { _ in choose(tab.item) })
                ) {
                    Label(
                        tab.label.spoken,
                        systemImage: tab.label.isAsleep ? "moon.zzz" : tab.label.symbol)
                }
            }
            if !closedItems.isEmpty {
                Section("Closed Tabs") {
                    ForEach(closedItems, id: \.self) { closed in
                        let label = label(closed)
                        Button(label.spoken, systemImage: label.symbol) { choose(closed) }
                    }
                }
            }
        } label: {
            Image(systemName: "chevron.down")
                .font(.rafu(11, weight: .medium))
                .foregroundStyle(theme.palette.textSecondary)
                .rafuFrame(width: 24, height: 26)
                .contentShape(.rect)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        // `RafuIconButtonStyle` would draw a second focus ring here: inside a
        // focused `.focusable()` container each button reads as focused.
        .buttonStyle(.plain)
        .fixedSize()
        .help("All Tabs")
        .accessibilityLabel("All tabs")
    }

    /// The arrow keys change the tab at once and wake no page.
    private func move(forward: Bool) -> KeyPress.Result {
        if let next = ChatPanelTabs.neighbour(of: item, in: items, forward: forward) {
            selection.item = next
        }
        return .handled
    }

    /// The bar of a frame has the two sizes.
    private var isFrame: Bool {
        if case .frame = item { return true }
        return false
    }

    /// On a full board the list says why it adds nothing.
    private var addButton: some View {
        @Bindable var selection = selection
        return iconButton(
            "Add a Card (\(RafuKeyHint.text(for: CanvasNavigationShortcuts.addList)))",
            symbol: "plus", label: "Add a card"
        ) { selection.isAdding = true }
        .popover(isPresented: $selection.isAdding, arrowEdge: .bottom) {
            ChatPanelAddList(
                isFull: board.cards.count >= CanvasLimits.cards,
                choose: { choice in
                    selection.isAdding = false
                    add(choice)
                }, dismiss: { selection.isAdding = false })
        }
    }

    private func iconButton(
        _ title: String, symbol: String, label: String? = nil, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(RafuIconButtonStyle(size: 26, iconSize: 12))
            .help(title)
            .accessibilityLabel(label ?? title)
    }
}

private struct ChatPanelTab: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    let label: ChatPanelTabLabel
    let isOpen: Bool
    let showsName: Bool
    /// Nil for the message links, which stay.
    let close: (() -> Void)?
    let closeHelp: String
    let open: () -> Void
    @State private var isHovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: RafuMetrics.radiusControl, style: .continuous)
        Button(action: open) {
            HStack(spacing: 6) {
                if let site = label.site, label.hasSiteMark {
                    CanvasWebSiteTile(mark: site)
                } else {
                    Image(systemName: label.symbol).font(.rafu(12))
                }
                if label.isAsleep {
                    Image(systemName: "moon.zzz").font(.rafu(9))
                        .foregroundStyle(theme.palette.textSecondary)
                }
                if isOpen || showsName {
                    Text(label.title)
                        .font(.rafu(12, weight: isOpen ? .semibold : .regular))
                        .lineLimit(1)
                        .rafuFrame(maxWidth: isOpen ? 150 : 96, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .foregroundStyle(isOpen ? theme.palette.textPrimary : theme.palette.textSecondary)
            .padding(.leading, 7)
            .padding(.trailing, isOpen && close != nil ? 25 : 7)
            .rafuFrame(minWidth: 28)
            .rafuFrame(height: 28)
            .background(shape.fill(fill))
            .overlay {
                if isOpen {
                    shape.strokeBorder(
                        style.line(theme.palette.accent, theme.palette.borderStrong),
                        lineWidth: style.lineWidth)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            // An icon alone has no space for it: open the tab, or use the menu.
            if let close, isOpen || isHovering && showsName { closeButton(close) }
        }
        .onHover { isHovering = $0 }
        .chatMotion(isHovering ? RafuMotion.hoverIn : RafuMotion.hoverOut, on: isHovering)
        .help(label.spoken)
        .accessibilityLabel(label.spoken)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .accessibilityActions { if let close { Button("Close Tab", action: close) } }
    }

    private func closeButton(_ close: @escaping () -> Void) -> some View {
        Button(action: close) {
            Image(systemName: "xmark")
                .font(.rafu(9, weight: .semibold))
                .foregroundStyle(isOpen ? theme.palette.textPrimary : theme.palette.textSecondary)
                .rafuFrame(width: 18, height: 18)
                // Over the name of a tab that is not open, the name must not show through.
                .background(
                    isOpen ? .clear : theme.palette.editorBackground,
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.trailing, 4)
        .help(closeHelp)
        .accessibilityHidden(true)
    }

    private var fill: Color {
        if isOpen { return style.fill(theme.palette.accent, ChatStyle.markFill) }
        return isHovering ? theme.palette.hover : .clear
    }
}
