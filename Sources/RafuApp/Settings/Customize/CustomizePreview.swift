import SwiftUI

/// The parts of Rafu that the preview can show.
nonisolated enum CustomizePreviewPart: String, CaseIterable, Sendable {
    case window, editor, sidebar, chat, board, emptyBoard, effortPicker, note

    var title: String {
        switch self {
        case .window: "Window"
        case .editor: "Editor"
        case .sidebar: "Sidebar"
        case .chat: "Chat"
        case .board: "Ensemble"
        case .emptyBoard: "Empty Ensemble"
        case .effortPicker: "Effort control"
        case .note: "Note"
        }
    }
}

/// The last change on the page. `serial` differs for each change, so the
/// preview can go to the same part again.
nonisolated struct CustomizePreviewChange: Equatable, Sendable {
    /// `nil` for a look, Undo and Reset, which can change each part.
    let option: AppearanceOption?
    let serial: Int

    var part: CustomizePreviewPart { option?.previewPart ?? .window }
}

/// The one seam between the page and its preview. The page gives the values
/// in effect and the last change; the preview goes to `change.part` and marks
/// it. A preview starts no process, reads no file, and holds no board or
/// workspace of the user.
protocol CustomizePreview: View {
    init(values: AppearanceValues, change: CustomizePreviewChange?)
}

/// The host until the real preview is built: it only names the part.
struct CustomizePreviewPlaceholder: CustomizePreview {
    @Environment(\.rafuTheme) private var theme
    let values: AppearanceValues
    let change: CustomizePreviewChange?

    var body: some View {
        VStack(spacing: RafuMetrics.space2) {
            Image(systemName: "macwindow")
                .font(.rafu(28))
                .accessibilityHidden(true)
            Text((change?.part ?? .window).title)
                .font(.rafu(12, weight: .medium))
        }
        .foregroundStyle(theme.palette.textSecondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preview: \((change?.part ?? .window).title)")
    }
}
