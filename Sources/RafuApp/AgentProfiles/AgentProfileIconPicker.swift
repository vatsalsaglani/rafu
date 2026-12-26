import RafuCore
import SwiftUI

/// A Notion-style icon picker: SF Symbols and emoji, search, categories, a
/// "Recent" row, an optional colour row, and full keyboard movement.
///
/// Standalone component. Put it in a popover or a sheet; the host draws the
/// surface and decides when to close. Every choice, a random pick, a colour
/// change and Remove write to `selection`; the picker never closes itself
/// except through `close` on Escape, so a user can pick a symbol and then a
/// colour.
struct AgentProfileIconPicker: View {
    @Binding var selection: AgentProfileIcon
    let showsColourRow: Bool
    let showsEmojiTab: Bool
    let catalogue: AgentProfileIconCatalogue
    let recents: AgentProfileIconRecents
    let close: () -> Void
    /// Made when the view first appears, not in each parent update.
    @State private var model: AgentProfileIconPickerModel?

    init(
        selection: Binding<AgentProfileIcon>,
        showsColourRow: Bool = false,
        showsEmojiTab: Bool = true,
        catalogue: AgentProfileIconCatalogue = .bundled,
        recents: AgentProfileIconRecents = .standard,
        close: @escaping () -> Void = {}
    ) {
        _selection = selection
        self.showsColourRow = showsColourRow
        self.showsEmojiTab = showsEmojiTab
        self.catalogue = catalogue
        self.recents = recents
        self.close = close
    }

    var body: some View {
        Group {
            if let model {
                AgentProfileIconPickerContent(model: model, close: close)
            } else {
                Color.clear
            }
        }
        .rafuFrame(width: AgentProfileIconPickerMetrics.panelWidth)
        .rafuFrame(minHeight: AgentProfileIconPickerMetrics.minimumHeight, alignment: .top)
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            guard model == nil else { return }
            model = AgentProfileIconPickerModel(
                catalogue: catalogue, recents: recents, selection: catalogue.validated(selection),
                showsColourRow: showsColourRow, showsEmojiTab: showsEmojiTab)
        }
        .onChange(of: model?.selection) { _, chosen in
            guard let chosen, chosen != selection else { return }
            selection = chosen
        }
    }
}

private struct AgentProfileIconPickerContent: View {
    @Environment(\.rafuTheme) private var theme
    let model: AgentProfileIconPickerModel
    let close: () -> Void
    @FocusState private var searchFocused: Bool

    private let columns = Array(
        repeating: GridItem(
            .fixed(AgentProfileIconPickerMetrics.tile),
            spacing: AgentProfileIconPickerMetrics.spacing),
        count: AgentProfileIconPickerMetrics.columns)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RafuPopupHeader(symbol: "face.smiling", title: "Choose Icon") {
                if model.tabs.count > 1 { tabPicker }
            }
            RafuPopupSearchField(
                prompt: "Search icons",
                text: Binding(get: { model.query }, set: { model.setQuery($0) }),
                focus: $searchFocused
            )
            .onSubmit { model.selectHighlighted() }
            .onKeyPress(.downArrow) { move(.down) }
            .onKeyPress(.upArrow) { move(.up) }
            .onKeyPress(.leftArrow) {
                guard model.query.isEmpty else { return .ignored }
                return move(.left)
            }
            .onKeyPress(.rightArrow) {
                guard model.query.isEmpty else { return .ignored }
                return move(.right)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            if model.showsColour {
                AgentProfileIconColourRow(tint: model.tint) { model.setTint($0) }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 10)
            }
            RafuPopupDivider()
            grid
            RafuPopupFooter(hints: [("↑↓←→", "Move"), ("↩", "Select"), ("esc", "Close")]) {
                Button("Random") { model.random() }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .accessibilityHint("Chooses a random icon")
                Button("Remove") { model.remove() }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .accessibilityHint("Goes back to the default icon")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background { tabShortcuts }
        .onAppear { searchFocused = true }
        .onExitCommand(perform: close)
    }

    private var tabPicker: some View {
        RafuSegmentedPicker(
            items: model.tabs,
            selection: Binding(get: { model.tab }, set: { model.setTab($0) })
        ) { $0.title }
        .help("Command-1 for symbols, Command-2 for emoji")
    }

    /// Command-1 and Command-2 change the tab while the search field has
    /// the focus. Hidden from the pointer and from VoiceOver; the segmented
    /// control is the visible path.
    private var tabShortcuts: some View {
        HStack {
            Button("Symbols") { model.setTab(.symbols) }
                .keyboardShortcut("1", modifiers: .command)
            Button("Emoji") { model.setTab(.emoji) }
                .keyboardShortcut("2", modifiers: .command)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func move(_ direction: AgentProfileIconGridNavigation.Direction) -> KeyPress.Result {
        model.move(direction)
        return .handled
    }

    @ViewBuilder private var grid: some View {
        if model.sections.isEmpty {
            RafuEmptyState(
                symbol: "face.smiling",
                message: model.query.isEmpty
                    ? "No icons available." : "No icons match “\(model.query)”.")
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(model.sections) { section in
                            sectionView(section)
                        }
                    }
                    .padding(AgentProfileIconPickerMetrics.padding)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("Icons")
                }
                .onChange(of: model.highlighted) { scroll(proxy) }
                .onChange(of: model.tab) { scroll(proxy) }
                .onChange(of: model.query) { scroll(proxy) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func sectionView(_ section: AgentProfileIconPickerModel.Section) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(section.title)
                .font(.rafu(11, weight: .semibold))
                .foregroundStyle(theme.palette.textSecondary)
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(
                columns: columns, alignment: .leading,
                spacing: AgentProfileIconPickerMetrics.spacing
            ) {
                ForEach(section.tiles) { tile in
                    AgentProfileIconTile(
                        tile: tile, category: tile.entry.category, kind: model.tab.kind,
                        tint: model.tab == .symbols ? model.tint : nil,
                        isHighlighted: tile.index == model.highlighted,
                        isSelected: model.isSelected(tile)
                    ) { model.select(tile.entry) }
                    .id(tile.id)
                }
            }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy) {
        guard let tile = model.highlightedTile else { return }
        proxy.scrollTo(tile.id, anchor: nil)
    }
}

/// One tile: a real button, so Full Keyboard Access reaches it.
private struct AgentProfileIconTile: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    let tile: AgentProfileIconPickerModel.Tile
    let category: String
    let kind: AgentProfileIcon.Kind
    let tint: TerminalSessionColor?
    let isHighlighted: Bool
    let isSelected: Bool
    let choose: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: choose) {
            AgentProfileIconView(icon, size: AgentProfileIconPickerMetrics.icon)
                .frame(
                    width: AgentProfileIconPickerMetrics.tile,
                    height: AgentProfileIconPickerMetrics.tile
                )
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(
                            isHighlighted ? ring : .clear,
                            lineWidth: contrast == .increased ? 2 : 1)
                )
                .overlay(alignment: .bottomTrailing) {
                    // The selected mark is a shape, so it never relies on colour.
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.rafu(10))
                            .foregroundStyle(
                                theme.palette.textPrimary, theme.palette.cardBackground
                            )
                            .padding(1)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(tile.entry.name)
        .accessibilityLabel("\(tile.entry.name), \(category)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var icon: AgentProfileIcon {
        AgentProfileIcon(kind: kind, value: tile.entry.value, tint: tint?.storageValue)
            ?? .fallback
    }

    private var fill: Color {
        if isHighlighted { return theme.palette.selection }
        return isHovering ? theme.palette.hover : .clear
    }

    private var ring: Color {
        contrast == .increased ? theme.palette.borderStrong : theme.palette.focusRing
    }
}

/// "No colour", the six theme swatches and a custom colour. Behind one
/// parameter of the picker, so the colour choice can be removed with this one
/// view.
private struct AgentProfileIconColourRow: View {
    @Environment(\.rafuTheme) private var theme
    let tint: TerminalSessionColor?
    let set: (TerminalSessionColor?) -> Void
    @State private var customColor: Color?

    var body: some View {
        HStack(spacing: 8) {
            Button {
                set(nil)
            } label: {
                HStack(spacing: 4) {
                    if tint == nil {
                        Image(systemName: "checkmark").font(.rafu(9, weight: .bold))
                    }
                    Text("No colour")
                }
            }
            .buttonStyle(RafuSecondaryButtonStyle(compact: true))
            .accessibilityAddTraits(tint == nil ? .isSelected : [])
            ForEach(TerminalSessionColor.presets, id: \.self) { preset in
                swatch(preset)
            }
            Spacer(minLength: 4)
            ColorPicker(
                "Custom colour",
                selection: Binding(
                    get: { currentCustom ?? customColor ?? theme.palette.accent },
                    set: { customColor = $0 }),
                supportsOpacity: false
            )
            .labelsHidden()
            .help("Custom colour")
            .accessibilityLabel("Custom colour")
            .onChange(of: customColor) { _, picked in
                guard let picked, let hex = picked.rafuHexString,
                    let custom = TerminalSessionColor.custom(fromHex: hex)
                else { return }
                set(custom)
            }
        }
    }

    private var currentCustom: Color? {
        if case .custom(let hex)? = tint { return Color(rafuHex: hex) }
        return nil
    }

    private func swatch(_ preset: TerminalSessionColor) -> some View {
        let isSelected = tint == preset
        return Button {
            set(preset)
        } label: {
            Circle()
                .fill(theme.palette.color(for: preset))
                .rafuFrame(width: 18, height: 18)
                .overlay {
                    if isSelected {
                        Image(systemName: "checkmark")
                            .font(.rafu(9, weight: .bold))
                            .foregroundStyle(theme.palette.cardBackground)
                    }
                }
                .overlay(
                    Circle().strokeBorder(
                        theme.palette.textPrimary, lineWidth: isSelected ? 2 : 0)
                )
        }
        .buttonStyle(.plain)
        .help(preset.displayName)
        .accessibilityLabel(preset.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
