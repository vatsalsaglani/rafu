import SwiftUI

/// A titled group of rows on one raised surface.
struct CustomizeRowGroup<Content: View>: View {
    @Environment(\.rafuTheme) private var theme
    var title: String?
    /// The user clicked the part of the preview that these rows change.
    var isMarked = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title {
                Text(title)
                    .font(.rafu(11, weight: .semibold))
                    .foregroundStyle(theme.palette.textSecondary)
                    .padding(.horizontal, 4)
                    .padding(.top, 1)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id {
                            Rectangle().fill(theme.palette.borderSubtle)
                                .frame(height: RafuMetrics.hairline)
                        }
                        row
                    }
                }
            }
            .background(theme.palette.elevatedBackground, in: shape)
            .overlay {
                shape.strokeBorder(
                    isMarked ? theme.palette.accent : theme.palette.borderSubtle,
                    lineWidth: isMarked ? 1.5 : 1)
            }
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 9, style: .continuous) }
}

/// The frame of one row: the dot of a changed option, the name, the lock and
/// the reason when macOS decides, and the control.
struct CustomizeRowFrame<Control: View>: View {
    @Environment(\.rafuTheme) private var theme
    @RafuScaled(28) private var minimumHeight
    let title: String
    var note: AppearanceNote?
    /// What the dot goes back to, for example "Rafu". `nil`: not changed.
    var changedFrom: String?
    var goBack: () -> Void = {}
    @ViewBuilder let control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                ZStack {
                    Color.clear
                    if let changedFrom {
                        Button(action: goBack) { CustomizeChangedDot() }
                            .buttonStyle(.plain)
                            .help("Changed. Go back to \(changedFrom)")
                            .accessibilityLabel("\(title), changed. Go back to \(changedFrom)")
                    }
                }
                .rafuFrame(width: 14, height: 20)
                Text(title)
                    .font(.rafu(12.5))
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help(title)
                if note?.isFromMacOS == true {
                    Image(systemName: "lock")
                        .font(.rafu(10))
                        .foregroundStyle(theme.palette.textMuted)
                        .help("A macOS setting decides this")
                        .accessibilityHidden(true)
                }
                control.layoutPriority(1)
            }
            .padding(EdgeInsets(top: 3, leading: 4, bottom: 3, trailing: 8))
            .frame(minHeight: minimumHeight)
            if let note {
                Text(note.text)
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(EdgeInsets(top: 0, leading: 18, bottom: 6, trailing: 9))
            }
        }
    }
}

private struct CustomizeChangedDot: View {
    @Environment(\.rafuTheme) private var theme
    @State private var isHovering = false

    var body: some View {
        Circle()
            .fill(isHovering ? theme.palette.textPrimary : theme.palette.accent)
            .frame(width: 6, height: 6)
            .background { Circle().fill(theme.palette.accent.opacity(0.25)).padding(-2) }
            .rafuFrame(width: 14, height: 20)
            // The dot is small; a click near it counts also.
            .contentShape(Rectangle().inset(by: -5))
            .onHover { isHovering = $0 }
    }
}

/// The row of one option of the plan.
struct CustomizeOptionRow: View {
    @Environment(\.rafuTheme) private var theme
    let option: AppearanceOption
    let settings: AppearanceSettings
    /// `nil` goes back to the value of the look.
    let change: (AppearanceRaw?) -> Void

    var body: some View {
        let title = CustomizeRow.option(option).title
        CustomizeRowFrame(
            title: title, note: settings.note(for: option),
            changedFrom: settings.changed.contains(option) ? standardName : nil,
            goBack: { change(nil) },
            control: {
                control(title)
                    .disabled(
                        !AppearanceResolver.isAvailable(option, effective: settings.effective))
            })
    }

    private var standardName: String {
        settings.look == .custom || !option.isSetByLook
            ? "the standard value" : settings.look.title
    }

    /// The motion and the mascot show what is in effect; the other rows keep
    /// the choice, and the note says what macOS changed.
    private var shown: AppearanceRaw? {
        let isEffective = option == .motion || option == .boardMascot
        return option.field.read(isEffective ? settings.effective : settings.chosen)
    }

    @ViewBuilder
    private func control(_ title: String) -> some View {
        switch option.field.kind {
        case .flag:
            Toggle(title, isOn: Binding(get: { shown == .flag(true) }, set: { change(.flag($0)) }))
                .toggleStyle(CustomizeSwitchStyle())
        case .choice(let items):
            let selection = if case .text(let raw) = shown { raw } else { "" }
            if option == .boardUnfocusedTerminals || option == .effortFunControl
                || option == .chatReplyViews
            {
                CustomizeMenu(title: title, items: items, selection: selection) {
                    change(.text($0))
                }
            } else {
                CustomizeSegments(
                    title: title, segments: items.map(segment), selection: selection
                ) { change(.text($0)) }
            }
        case .points:
            let code = settings.chosen.codeFontSize ?? Double(theme.editorFontSize)
            let own: Double? = if case .points(let points) = shown { points } else { nil }
            CustomizeSizeStepper(
                title: title, value: own ?? code,
                followingText: option == .terminalFontSize && own == nil ? "Same" : nil
            ) { change(.points($0)) }
        }
    }

    private func segment(_ item: AppearanceChoiceItem) -> CustomizeSegment {
        var segment = CustomizeSegment(id: item.raw, title: item.title)
        switch option {
        case .interfaceTextSize:
            let points = ["standard": 13, "large": 15, "larger": 17][item.raw] ?? 13
            segment.help = "\(item.title), \(points) pt"
            segment.face = .letter([13: 10.5, 15: 12.5, 17: 15][points] ?? 12.5)
        case .readingTextSize:
            let points = Int(AppearanceReadingTextSize(rawValue: item.raw)?.points ?? 14)
            segment.help = "\(item.title), \(points) pt"
            segment.face = .letter([13: 10.5, 14: 12.5, 17: 15][points] ?? 12.5)
        case .density:
            segment.help = item.title
            segment.face = .lines(CustomizeLinesIcon(isDense: item.raw == "compact"))
        case .sidebarStyle:
            segment.help =
                [
                    "float": "Floating card beside the pill",
                    "grow": "The pill grows into the panel",
                    "header": "Flat sidebar, with the icons in a row at its top",
                    "dock": "Flat, with the rail at the edge of the window",
                ][item.raw]
        case .motion:
            segment.isDisabled = item.raw == "full" && settings.system.reduceMotion
        default:
            break
        }
        return segment
    }
}

/// The rows of the settings that Rafu had before. They keep their keys.
struct CustomizeOtherRow: View {
    let row: CustomizeRow
    let settings: AppearanceSettings
    /// Tells the page to write one stored value.
    let change: (_ value: Any, _ key: String) -> Void

    @AppStorage private var themeChoice: String
    @AppStorage private var windowStyle: String
    @AppStorage private var frostLevel: String
    @AppStorage private var edge: String
    @AppStorage private var colouredIcons: Bool
    @State private var userThemes: [AppearanceChoiceItem] = []

    init(
        row: CustomizeRow, settings: AppearanceSettings,
        change: @escaping (_ value: Any, _ key: String) -> Void
    ) {
        self.row = row
        self.settings = settings
        self.change = change
        let store = settings.defaults
        _themeChoice = AppStorage(
            wrappedValue: ThemeAppearancePreference.systemIdentifier, "themeChoice", store: store)
        _windowStyle = AppStorage(
            wrappedValue: "", WindowSurfacePreference.styleKey, store: store)
        _frostLevel = AppStorage(
            wrappedValue: "", WindowSurfacePreference.frostLevelKey, store: store)
        _edge = AppStorage(
            wrappedValue: "", WorkbenchLayoutPreferences.sidebarEdgeKey, store: store)
        _colouredIcons = AppStorage(
            wrappedValue: false, FileIconProvider.colouredFileIconsKey, store: store)
    }

    var body: some View {
        switch row {
        case .theme:
            CustomizeRowFrame(title: row.title) {
                CustomizeMenu(
                    title: row.title, items: Self.builtInThemes + userThemes,
                    selection: themeChoice
                ) { change($0, "themeChoice") }
            }
            .task { await loadUserThemes() }
        case .window:
            CustomizeRowFrame(
                title: row.title,
                note: forcedSolid.map { AppearanceNote(text: $0.explanation, isFromMacOS: true) }
            ) {
                CustomizeSegments(
                    title: row.title,
                    segments: WindowSurfacePreference.Style.allCases.map {
                        CustomizeSegment(
                            id: $0.rawValue, title: $0.title,
                            isDisabled: $0 == .frosted && forcedSolid != nil)
                    }, selection: isFrosted ? "frosted" : "solid"
                ) { change($0, WindowSurfacePreference.styleKey) }
            }
        case .frost:
            CustomizeRowFrame(title: row.title) {
                CustomizeSegments(
                    title: row.title,
                    segments: WindowSurfacePreference.FrostLevel.allCases.map {
                        CustomizeSegment(
                            id: $0.rawValue, title: $0.title, isDisabled: !isFrosted)
                    },
                    selection: (WindowSurfacePreference.FrostLevel(rawValue: frostLevel)
                        ?? .balanced).rawValue
                ) { change($0, WindowSurfacePreference.frostLevelKey) }
            }
        case .sidebarEdge:
            CustomizeRowFrame(title: row.title) {
                CustomizeSegments(
                    title: row.title,
                    segments: [
                        CustomizeSegment(
                            id: WorkbenchSidebarEdge.leading.rawValue, title: "Left"),
                        CustomizeSegment(
                            id: WorkbenchSidebarEdge.trailing.rawValue, title: "Right"),
                    ], selection: WorkbenchSidebarEdge.resolve(raw: edge).rawValue
                ) { change($0, WorkbenchLayoutPreferences.sidebarEdgeKey) }
            }
        case .fileIcons:
            CustomizeRowFrame(title: row.title) {
                Toggle(
                    row.title,
                    isOn: Binding(
                        get: { colouredIcons },
                        set: { change($0, FileIconProvider.colouredFileIconsKey) })
                )
                .toggleStyle(CustomizeSwitchStyle())
            }
        case .option:
            EmptyView()
        }
    }

    private var forcedSolid: WindowSurfacePreference.ForcedSolidReason? {
        WindowSurfacePreference.forcedSolidReason(
            reduceTransparency: settings.system.reduceTransparency,
            increaseContrast: settings.system.increaseContrast)
    }

    private var isFrosted: Bool {
        WindowSurfacePreference.Style(rawValue: windowStyle) == .frosted && forcedSolid == nil
    }

    private static let builtInThemes = RafuThemeChoice.allCases.map {
        AppearanceChoiceItem(raw: $0.rawValue, title: $0 == .system ? "Follow System" : $0.title)
    }

    private func loadUserThemes() async {
        guard let themes = try? await ThemeFileService().installedThemes() else { return }
        userThemes = themes.map { AppearanceChoiceItem(raw: $0.id, title: $0.name) }
    }
}
