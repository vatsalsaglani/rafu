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
            case .readingTextSize, .sidebarChatAgents: (.chat, .actualSize)
            case .boardFocus, .boardMessageField, .motion: (.ensemble, .wholeWindow)
            case .boardCards, .boardUnfocusedTerminals, .boardMascot, .boardEmptyState,
                .effortControl, .funMode, .effortFunControl, .terminalFontSize:
                (.ensemble, .actualSize)
            case .notesLiveMarkdown, .notesFormatBar, .notesCovers: (.note, .actualSize)
            }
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
        serial += 1
    }
}

/// The one seam between the page and its preview: the sample window that the
/// stage puts on the wallpaper. It draws `state.scene` at `state.zoom` with
/// the values in effect, and marks `state.target`. A preview starts no
/// process, reads no file, and holds no board or workspace of the user.
protocol CustomizePreview: View {
    init(values: AppearanceValues, state: CustomizePreviewState)
}

/// An empty window, until the real sample window is built.
struct CustomizePreviewPlaceholder: CustomizePreview {
    @Environment(\.rafuTheme) private var theme
    let values: AppearanceValues
    let state: CustomizePreviewState

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                ForEach(
                    [theme.palette.error, theme.palette.warning, theme.palette.success], id: \.self
                ) { Circle().fill($0).frame(width: 7, height: 7) }
                Spacer()
            }
            .padding(6)
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.palette.editorBackground)
                .overlay {
                    Text(state.scene.title)
                        .font(.rafu(12))
                        .foregroundStyle(theme.palette.textMuted)
                }
                .padding([.horizontal, .bottom], 6)
        }
        .background(theme.palette.appBackground)
        .clipShape(.rect(cornerRadius: 8, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
        // The smallest Rafu window.
        .aspectRatio(774 / 480, contentMode: .fit)
        .padding(8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview: \(state.scene.title)")
    }
}
