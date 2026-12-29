import SwiftUI

/// Settings ▸ Appearance: looks at the top, the options in a column that
/// scrolls alone, and one large preview that stays in view. The full theme
/// settings (gallery, theme files, AI, light and dark pair) are behind a
/// button, because they need the full width. With no built option they are the page.
struct CustomizePage<Preview: CustomizePreview>: View {
    let settings: AppearanceSettings
    private let content: CustomizeContent

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var typeScale
    @Environment(\.undoManager) private var undoManager
    @State private var state: CustomizePreviewState
    @State private var arrangement = CustomizeArrangement.sideBySide
    @State private var showsMore: Bool
    @State private var showsThemeSettings: Bool

    /// The group of the option that the search of Settings opened.
    @State private var foundGroup: CustomizePick?

    /// False while another Settings pane shows.
    private let isShown: Bool
    private let reveal: SettingsWindowModel.AppearanceReveal?

    init(
        settings: AppearanceSettings, preview: Preview.Type, isShown: Bool = true,
        state: CustomizePreviewState = .init(), showsMore: Bool = false,
        showsThemeSettings: Bool = false, reveal: SettingsWindowModel.AppearanceReveal? = nil
    ) {
        self.settings = settings
        self.isShown = isShown
        self.reveal = reveal
        content = CustomizeContent(built: settings.built)
        _state = State(initialValue: state)
        _showsMore = State(initialValue: showsMore)
        _showsThemeSettings = State(initialValue: showsThemeSettings)
    }

    var body: some View {
        Group {
            if !content.hasOptions {
                themeSettings
            } else if showsThemeSettings {
                VStack(alignment: .leading, spacing: 0) {
                    Button("Appearance", systemImage: "chevron.left") { showsThemeSettings = false }
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                        .keyboardShortcut(.cancelAction)
                        .padding([.horizontal, .top], CustomizeArrangement.inset)
                    themeSettings
                }
            } else {
                page
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.palette.appBackground)
    }

    // MARK: The page

    private var page: some View {
        VStack(spacing: 8) {
            CustomizeLooksRow(
                settings: settings, showsLooks: content.showsLooks, arrangement: arrangement,
                choose: { look in
                    perform({ $0.showWhole(.chosen(look)) }) { settings.choose(look) }
                },
                undo: undo,
                reset: {
                    perform({ $0.showWhole(.reset(settings.look)) }) { settings.reset() }
                })
            split
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 8, trailing: 12))
        .onGeometryChange(for: CustomizeArrangement.self) { [typeScale] in
            CustomizeArrangement(width: $0.size.width, scale: typeScale)
        } action: {
            arrangement = $0
        }
    }

    private var split: some View {
        let isBeside = arrangement == .sideBySide
        let layout =
            isBeside
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            : AnyLayout(VStackLayout(spacing: 8))
        return layout {
            ScrollViewReader { proxy in
                ScrollView { options }
                    .onChange(of: state.picked) { _, picked in
                        guard let picked, has(picked) else { return }
                        guard picked == .more else { return proxy.scrollTo(picked) }
                        showsMore = true
                        // After the group is there.
                        Task { proxy.scrollTo(picked, anchor: .top) }
                    }
                    .onChange(of: reveal, initial: true) { _, reveal in
                        guard let reveal, let pick = content.pick(of: reveal.row) else { return }
                        if pick == .more { showsMore = true }
                        state.show(reveal.row)
                        foundGroup = pick
                        Task { proxy.scrollTo(pick) }
                    }
            }
            .frame(width: isBeside ? CustomizeArrangement.optionsWidth(scale: typeScale) : nil)
            .frame(minHeight: 0, maxHeight: .infinity)
            CustomizeStage(
                settings: settings, state: $state, isShown: isShown, preview: Preview.self
            )
            .frame(height: isBeside ? nil : CustomizeArrangement.stackedPreviewHeight)
        }
        .frame(minHeight: 0, maxHeight: .infinity)
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(content.groups) { group in
                let pick = CustomizePick.group(group.group)
                CustomizeRowGroup(
                    title: group.group.title,
                    isMarked: state.picked == pick || foundGroup == pick
                ) {
                    ForEach(group.rows, id: \.self, content: row)
                }
                .id(pick)
            }
            HStack {
                CustomizeLineButton(title: "More", isOpen: showsMore) { showsMore.toggle() }
                    .accessibilityValue(showsMore ? "Open" : "Closed")
                Spacer(minLength: 0)
                CustomizeLineButton(title: "All theme settings", isOpen: false) {
                    showsThemeSettings = true
                }
                .help(
                    "Theme gallery, light and dark pair, theme files, frost, and Design a Theme with AI"
                )
            }
            if showsMore {
                CustomizeRowGroup(isMarked: state.picked == .more || foundGroup == .more) {
                    ForEach(content.more, id: \.self, content: row)
                }
                .id(CustomizePick.more)
            }
            Text(
                "The notch mascot has its own switch in Notch & Island. A look does not change your theme, text sizes or density."
            )
            .font(.rafu(11))
            .foregroundStyle(theme.palette.textMuted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
        }
        .padding(.trailing, 2)
        .padding(.bottom, 4)
    }

    private func has(_ pick: CustomizePick) -> Bool {
        switch pick {
        case .group(let group): content.groups.contains { $0.group == group }
        case .more: !content.more.isEmpty
        }
    }

    @ViewBuilder
    private func row(_ row: CustomizeRow) -> some View {
        if case .option(let option) = row {
            CustomizeOptionRow(option: option, settings: settings) { raw in
                perform({ $0.show(row) }) { settings.set(option, to: raw) }
            }
        } else {
            CustomizeOtherRow(row: row, settings: settings) { value, key in
                perform({ $0.show(row) }) { settings.changeOther { $0.set(value, forKey: key) } }
            }
        }
    }

    // MARK: The full theme settings

    private var themeSettings: some View {
        Form {
            ThemeSettingsSection()
            AIThemeGeneratorSection()
        }
        .formStyle(CustomizeFormStyle())
    }

    // MARK: Changes

    /// Does one change, tells the preview, and puts the change in Edit ▸ Undo.
    private func perform(
        _ show: (inout CustomizePreviewState) -> Void, _ action: () -> Bool
    ) {
        guard action() else { return }
        foundGroup = nil
        show(&state)
        if let undoManager { settings.registerUndo(in: undoManager) { state.undo() } }
    }

    private func undo() {
        undoManager?.removeAllActions(withTarget: settings)
        if settings.undo() { state.undo() }
    }
}

extension CustomizeContent {
    /// The group with `row`. `nil`: the page does not show the row.
    fileprivate func pick(of row: CustomizeRow) -> CustomizePick? {
        if more.contains(row) { return .more }
        return groups.first { $0.rows.contains(row) }.map { .group($0.group) }
    }
}

/// A quiet line of text with a chevron, below the groups.
private struct CustomizeLineButton: View {
    @Environment(\.rafuTheme) private var theme
    @State private var isHovering = false
    let title: String
    let isOpen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.right")
                    .font(.rafu(9, weight: .semibold))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 12)
                Text(title).font(.rafu(11.5))
            }
            .foregroundStyle(isHovering ? theme.palette.textPrimary : theme.palette.textSecondary)
            .padding(.horizontal, 4)
            .rafuFrame(minHeight: 24)
            .background(isHovering ? theme.palette.hover : .clear, in: .rect(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

extension AppearanceSettings {
    /// Puts the last change in Edit ▸ Undo. There is one level of Undo, thus
    /// an older entry goes away.
    func registerUndo(in manager: UndoManager, undone: @escaping @MainActor () -> Void = {}) {
        manager.removeAllActions(withTarget: self)
        manager.registerUndo(withTarget: self) { settings in
            MainActor.assumeIsolated { if settings.undo() { undone() } }
        }
        manager.setActionName("Appearance Change")
    }
}
