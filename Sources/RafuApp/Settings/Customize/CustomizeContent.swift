import CoreGraphics

/// One row of the page: an option of the plan, or a setting that Rafu had
/// before and that keeps its own key.
nonisolated enum CustomizeRow: Hashable, Sendable {
    case option(AppearanceOption)
    case theme, window, sidebarEdge, frost, fileIcons

    /// The rows under "More", for the small choices.
    static let more: [CustomizeRow] =
        [
            .option(.effortControl), .option(.effortFunControl), .option(.sidebarPinned),
            .option(.sidebarMark), .option(.sidebarChatAgents), .option(.chatRunningWork),
            .option(.boardEmptyState),
            .option(.notesLiveMarkdown), .option(.notesFormatBar), .option(.notesCovers),
            .option(.terminalFontSize), .frost, .fileIcons,
        ]

    /// An older setting is always built.
    func isBuilt(_ built: Set<AppearanceOption>) -> Bool {
        if case .option(let option) = self { built.contains(option) } else { true }
    }
}

/// The groups of rows above "More", in the order of the page.
nonisolated enum CustomizeGroup: String, CaseIterable, Identifiable, Sendable {
    case theme, text, sidebar, ensemble, feel

    var id: String { rawValue }

    var title: String {
        switch self {
        case .theme: "Theme"
        case .text: "Text and space"
        case .sidebar: "Sidebar"
        case .ensemble: "Ensemble"
        case .feel: "Feel"
        }
    }

    var rows: [CustomizeRow] {
        switch self {
        case .theme: [.theme, .window]
        case .text:
            [
                .option(.interfaceTextSize), .option(.codeFontSize), .option(.readingTextSize),
                .option(.density),
            ]
        case .sidebar: [.option(.sidebarStyle), .sidebarEdge]
        case .ensemble:
            [
                .option(.boardCards), .option(.boardFocus), .option(.boardUnfocusedTerminals),
                .option(.boardMessageField), .option(.boardMascot), .option(.boardReplies),
                .option(.chatReplyViews),
            ]
        case .feel: [.option(.motion), .option(.funMode)]
        }
    }
}

/// What the page shows for one list of built options.
nonisolated struct CustomizeContent: Equatable, Sendable {
    struct Group: Equatable, Identifiable, Sendable {
        let group: CustomizeGroup
        let rows: [CustomizeRow]
        var id: String { group.id }
    }

    /// Empty with no built option: the page is then the theme and window
    /// settings only, with no looks, no Undo and no preview.
    let groups: [Group]
    let more: [CustomizeRow]
    /// The look cards: only when a look changes something.
    let showsLooks: Bool

    init(built: Set<AppearanceOption>) {
        showsLooks = built.contains(where: \.isSetByLook)
        guard !built.isEmpty else {
            groups = []
            more = []
            return
        }
        groups = CustomizeGroup.allCases.compactMap { group in
            let rows = group.rows.filter { $0.isBuilt(built) }
            return rows.isEmpty ? nil : Group(group: group, rows: rows)
        }
        more = CustomizeRow.more.filter { $0.isBuilt(built) }
    }

    var hasOptions: Bool { !groups.isEmpty }
}

/// Where the preview is. The options need their width first.
nonisolated enum CustomizeArrangement: Equatable, Sendable {
    case sideBySide, stacked

    static let inset: CGFloat = 12
    static let stackedPreviewHeight: CGFloat = 200

    /// The options column grows with the interface text.
    static func optionsWidth(scale: CGFloat) -> CGFloat { 274 * scale }

    init(width: CGFloat, scale: CGFloat) {
        let needed = Self.optionsWidth(scale: scale) + 3 * Self.inset + 300
        self = width >= needed ? .sideBySide : .stacked
    }
}
