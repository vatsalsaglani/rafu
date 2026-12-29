import SwiftUI

/// The places that the preview can show.
nonisolated enum CustomizePreviewScene: String, CaseIterable, Sendable {
    case editor, chat, ensemble, note

    var title: String {
        switch self {
        case .editor: "Editor"
        case .chat: "Chat"
        case .ensemble: "Ensemble"
        case .note: "Note"
        }
    }

    var icon: RafuGlyph {
        switch self {
        case .editor: "doc"
        case .chat: "bubble.left"
        case .ensemble: .ensemble
        case .note: "note.text"
        }
    }
}

nonisolated enum CustomizePreviewZoom: CaseIterable, Sendable {
    case wholeWindow, actualSize

    var title: String {
        switch self {
        case .wholeWindow: "Whole window"
        case .actualSize: "Actual size"
        }
    }
}

nonisolated extension CustomizeRow {
    /// The scene and the zoom that show this row best. `nil`: the scene stays.
    fileprivate var aim: (scene: CustomizePreviewScene?, zoom: CustomizePreviewZoom) {
        switch self {
        case .theme, .window, .frost: (nil, .wholeWindow)
        case .sidebarEdge: (.editor, .wholeWindow)
        case .fileIcons: (.editor, .actualSize)
        case .option(let option):
            switch option {
            case .interfaceTextSize, .codeFontSize, .density, .sidebarMark: (.editor, .actualSize)
            case .sidebarStyle, .sidebarPinned: (.editor, .wholeWindow)
            case .readingTextSize, .sidebarChatAgents, .chatRunningWork, .chatReplyViews:
                (.chat, .actualSize)
            case .boardFocus, .boardMessageField, .motion: (.ensemble, .wholeWindow)
            case .boardCards, .boardUnfocusedTerminals, .boardMascot, .boardReplies,
                .boardEmptyState, .effortControl, .funMode, .effortFunControl, .terminalFontSize:
                (.ensemble, .actualSize)
            case .notesLiveMarkdown, .notesFormatBar, .notesCovers: (.note, .actualSize)
            }
        }
    }
}

nonisolated extension CustomizeRow {
    /// The part of the sample window that the preview goes to and marks.
    var previewPart: RafuPreviewPart? {
        switch self {
        case .theme, .window, .frost: nil
        case .sidebarEdge, .fileIcons: .sidebar
        case .option(let option):
            switch option {
            case .interfaceTextSize, .density, .sidebarStyle, .sidebarPinned: .sidebar
            case .sidebarMark: .rail
            case .codeFontSize: .editor
            case .readingTextSize, .chatReplyViews: .chatRows
            case .sidebarChatAgents: .chatAgents
            case .chatRunningWork: .composer
            case .boardCards, .boardFocus, .motion, .terminalFontSize: .terminalCard
            // The mascot is on the card that needs an approval.
            case .boardUnfocusedTerminals, .boardMascot: .otherCard
            case .boardMessageField: .messageField
            case .boardReplies: .replies
            case .funMode, .effortControl, .effortFunControl: .modelPicker
            case .boardEmptyState: .emptyBoard
            case .notesLiveMarkdown, .notesFormatBar, .notesCovers: .noteCard
            }
        }
    }

    /// The mark goes away again: the part has an edge or a light of its own
    /// that the option changes.
    var isMarkedShortly: Bool {
        guard case .option(let option) = self else { return false }
        return switch option {
        case .boardCards, .boardFocus, .boardUnfocusedTerminals, .boardMessageField, .boardMascot,
            .boardReplies, .boardEmptyState, .motion, .funMode, .effortControl, .effortFunControl:
            true
        default: false
        }
    }

    var showsModelPicker: Bool { previewPart == .modelPicker }
    var showsEmptyBoard: Bool { previewPart == .emptyBoard }
    /// The sample replies cover cards, so they show only for their own option.
    var showsReplies: Bool { previewPart == .replies }
    /// The list of running work leaves no place for a complete view in a reply.
    var hidesRunningWork: Bool { self == .option(.chatReplyViews) }
    /// Live Markdown is a look of Edit mode.
    var showsNoteEditing: Bool { self == .option(.notesLiveMarkdown) }
}

/// The rows that a click on the preview goes to.
nonisolated enum CustomizePick: Hashable, Sendable {
    case group(CustomizeGroup)
    case more

    init(part: RafuPreviewPart, scene: CustomizePreviewScene) {
        self =
            switch part {
            case .rail, .sidebar, .titleRow: .group(.sidebar)
            case .editor, .chatRows, .composer: .group(.text)
            case .modelPicker: .group(.feel)
            case .chatAgents, .emptyBoard: .more
            case .noteCard: scene == .note ? .more : .group(.ensemble)
            case .terminalCard, .otherCard, .links, .boardBar, .messageField, .replies:
                .group(.ensemble)
            }
    }
}

/// What the preview shows, and the line below it. The page changes it; the
/// preview only reads it.
nonisolated struct CustomizePreviewState: Equatable, Sendable {
    private(set) var scene = CustomizePreviewScene.editor
    var zoom = CustomizePreviewZoom.wholeWindow
    /// The row that changed last: the preview goes to it and marks it. `nil`
    /// after a look, Undo, Reset, or a scene that the user picked.
    private(set) var target: CustomizeRow?
    /// Differs for each change, so the same row can be marked again.
    private(set) var serial = 0
    private(set) var explanation = CustomizeExplanation.start
    /// The rows of the part that the user clicked last in the preview.
    private(set) var picked: CustomizePick?
    /// How much of the sidebar fits. The preview measures it.
    var fit: PreviewFit?

    mutating func pick(_ part: RafuPreviewPart) {
        picked = CustomizePick(part: part, scene: scene)
    }

    mutating func show(_ row: CustomizeRow) {
        let aim = row.aim
        update(aim.scene ?? scene, zoom: aim.zoom, target: row, explanation: row.explanation)
    }

    /// A look or Reset changes the board most.
    mutating func showWhole(_ explanation: CustomizeExplanation) {
        update(.ensemble, zoom: .wholeWindow, target: nil, explanation: explanation)
    }

    mutating func pick(_ scene: CustomizePreviewScene) {
        update(scene, zoom: zoom, target: nil, explanation: .start)
    }

    mutating func undo() {
        update(scene, zoom: zoom, target: nil, explanation: .undone)
    }

    private mutating func update(
        _ scene: CustomizePreviewScene, zoom: CustomizePreviewZoom, target: CustomizeRow?,
        explanation: CustomizeExplanation
    ) {
        self.scene = scene
        self.zoom = zoom
        self.target = target
        self.explanation = explanation
        picked = nil
        serial += 1
    }
}

/// What the preview draws, besides the theme in the environment. The page makes
/// it from the values in effect.
nonisolated struct CustomizePreviewLook: Equatable, Sendable {
    var values = AppearanceValues()
    var surface = WindowSurfacePreference.Resolved.solid
    var edge = WorkbenchSidebarEdge.standard
    var colouredFileIcons = false
}

/// The one seam between the page and its preview: the sample window that the
/// stage puts on the wallpaper. It draws `state.scene` at `state.zoom` with
/// the values in effect, and marks `state.target`. A preview starts no
/// process, reads no file, and holds no board or workspace of the user.
protocol CustomizePreview: View {
    init(look: CustomizePreviewLook, state: Binding<CustomizePreviewState>)
}
