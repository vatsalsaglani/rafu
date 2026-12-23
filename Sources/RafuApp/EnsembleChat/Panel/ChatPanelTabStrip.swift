import SwiftUI

/// The top row of the panel: the tabs, then Add, full size and Close. A tab is
/// an icon with a tooltip; only the open tab also shows its name.
struct ChatPanelTabStrip: View {
    @Environment(\.rafuTheme) private var theme
    let board: CanvasBoardState
    let selection: ChatPanelSelection
    let item: ChatPanelItem
    let items: [ChatPanelItem]
    let title: (ChatPanelItem) -> String
    var isFocused: FocusState<Bool>.Binding
    let add: (CanvasAddKind) -> Void
    /// Return on the focused strip gives the keyboard to the open card.
    let enterContent: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            tabs
            addMenu
            iconButton(
                selection.isFullSize ? "Side Panel Size" : "Full Size",
                symbol: selection.isFullSize
                    ? "arrow.down.right.and.arrow.up.left"
                    : "arrow.up.left.and.arrow.down.right"
            ) { selection.isFullSize.toggle() }
            iconButton("Close Side Panel", symbol: "xmark") {
                selection.isFullSize = false
                selection.item = nil
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 36)
    }

    private var tabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(items, id: \.self) { tab($0) }
                }
                .padding(.vertical, 4)
            }
            .scrollIndicators(.never)
            .onChange(of: item, initial: true) { _, item in proxy.scrollTo(item) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .focusable()
        .focusEffectDisabled()
        .focused(isFocused)
        .onKeyPress(.leftArrow) { move(forward: false) }
        .onKeyPress(.rightArrow) { move(forward: true) }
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

    private func move(forward: Bool) -> KeyPress.Result {
        if let next = ChatPanelTabs.neighbour(of: item, in: items, forward: forward) {
            selection.item = next
        }
        return .handled
    }

    private func tab(_ tab: ChatPanelItem) -> some View {
        let isOpen = tab == item
        let name = title(tab)
        return Button {
            selection.item = tab
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol(tab)).font(.system(size: 12))
                if isOpen {
                    Text(name).font(.system(size: 12)).lineLimit(1).frame(maxWidth: 150)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .foregroundStyle(isOpen ? theme.palette.textPrimary : theme.palette.textSecondary)
            .padding(.horizontal, 8)
            .frame(height: 26)
            .background(
                isOpen ? theme.palette.selection : Color.clear,
                in: RoundedRectangle(cornerRadius: RafuMetrics.radiusControl, style: .continuous)
            )
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .id(tab)
    }

    private func symbol(_ tab: ChatPanelItem) -> String {
        guard let id = tab.cardID, let card = board.cards.first(where: { $0.id == id }) else {
            return "arrow.left.arrow.right"
        }
        return card.content.symbol
    }

    private var addMenu: some View {
        Menu {
            ForEach(ChatPanelAddWatch.kinds) { kind in
                Button(kind.title, systemImage: kind.symbol) { add(kind) }
            }
        } label: {
            Image(systemName: "plus")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(RafuIconButtonStyle(size: 26, iconSize: 12))
        .fixedSize()
        .disabled(board.cards.count >= CanvasLimits.cards)
        .help("Add a Card")
        .accessibilityLabel("Add a card")
    }

    private func iconButton(_ title: String, symbol: String, action: @escaping () -> Void)
        -> some View
    {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(RafuIconButtonStyle(size: 26, iconSize: 12))
            .help(title)
            .accessibilityLabel(title)
    }
}
