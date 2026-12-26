import CoreGraphics

/// The groups of option rows, in the order of the page.
nonisolated enum CustomizeGroup: String, CaseIterable, Identifiable, Sendable {
    case text, sidebar, ensemble, feel, notes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .text: "Text and space"
        case .sidebar: "Sidebar"
        case .ensemble: "Ensemble"
        case .feel: "Feel"
        case .notes: "Notes"
        }
    }

    /// The rows of the group, in the order of the page.
    var options: [AppearanceOption] {
        switch self {
        case .text:
            [.interfaceTextSize, .codeFontSize, .terminalFontSize, .readingTextSize, .density]
        case .sidebar: [.sidebarStyle, .sidebarPinned, .sidebarMark, .sidebarChatAgents]
        case .ensemble:
            [
                .boardCards, .boardFocus, .boardUnfocusedTerminals, .boardMessageField,
                .boardMascot, .boardEmptyState,
            ]
        case .feel: [.motion, .effortControl, .funMode, .effortFunControl]
        case .notes: [.notesLiveMarkdown, .notesFormatBar, .notesCovers]
        }
    }
}

nonisolated extension AppearanceOption {
    var title: String {
        switch self {
        case .interfaceTextSize: "Interface text"
        case .codeFontSize: "Code text"
        case .terminalFontSize: "Terminal text"
        case .readingTextSize: "Chat and notes"
        case .density: "Density"
        case .motion: "Motion"
        case .sidebarStyle: "Sidebar"
        case .sidebarPinned: "Keep the sidebar open"
        case .sidebarMark: "Sidebar mark"
        case .sidebarChatAgents: "Agents in a chat"
        case .boardCards: "Cards"
        case .boardFocus: "Focus"
        case .boardUnfocusedTerminals: "Unfocused terminals"
        case .boardMessageField: "Show message field"
        case .boardMascot: "Show mascot on the board"
        case .boardEmptyState: "Empty board drawing"
        case .effortControl: "Effort control"
        case .funMode: "Fun mode"
        case .effortFunControl: "Effort in Fun mode"
        case .notesLiveMarkdown: "Live Markdown"
        case .notesFormatBar: "Format bar on selected text"
        case .notesCovers: "Covers and icons on notes"
        }
    }

    /// The part of the preview that shows this option.
    var previewPart: CustomizePreviewPart {
        switch self {
        case .codeFontSize: .editor
        case .interfaceTextSize, .density, .sidebarStyle, .sidebarPinned, .sidebarMark: .sidebar
        case .readingTextSize, .sidebarChatAgents: .chat
        case .terminalFontSize, .motion, .boardCards, .boardFocus, .boardUnfocusedTerminals,
            .boardMessageField, .boardMascot:
            .board
        case .boardEmptyState: .emptyBoard
        case .effortControl, .funMode, .effortFunControl: .effortPicker
        case .notesLiveMarkdown, .notesFormatBar, .notesCovers: .note
        }
    }
}

/// What the page shows for one list of built options.
nonisolated struct CustomizeContent: Equatable, Sendable {
    struct Group: Equatable, Identifiable, Sendable {
        let group: CustomizeGroup
        let options: [AppearanceOption]
        var id: String { group.id }
    }

    let groups: [Group]
    /// The looks row: only when a look changes something.
    let showsLooks: Bool

    init(built: Set<AppearanceOption>) {
        groups = CustomizeGroup.allCases.compactMap { group in
            let options = group.options.filter(built.contains)
            return options.isEmpty ? nil : Group(group: group, options: options)
        }
        showsLooks = built.contains(where: \.isSetByLook)
    }

    /// With no built option the page is the theme and window settings only:
    /// no looks, no Undo and no preview.
    var hasOptions: Bool { !groups.isEmpty }
}

/// Where the preview is. The options need their width first.
nonisolated enum CustomizeArrangement: Equatable, Sendable {
    case sideBySide, stacked

    static let optionsWidth: CGFloat = 372
    static let stackedPreviewHeight: CGFloat = 150

    init(width: CGFloat) {
        self = width >= Self.optionsWidth + 260 ? .sideBySide : .stacked
    }
}
