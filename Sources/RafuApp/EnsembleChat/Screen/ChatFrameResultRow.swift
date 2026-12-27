import RafuCore
import SwiftUI

/// What Rafu did with a diagram that the agent asked for. It comes from the
/// board and not from the transcript of the agent.
struct ChatFrameResultRow: View {
    let change: ChatBoardChange
    let agent: ChatAgentEntry
    let board: CanvasBoardState
    let panel: ChatPanelSelection
    var log: ChatBoardChangeLog = .shared

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            if case .built(let nodeIDs, let links) = change.outcome {
                let frame = change.frameID.flatMap {
                    ChatScreenModel.frame(CanvasCardID(rawValue: $0), on: board)
                }
                ChatFrameResultHeader(
                    title: frame?.title ?? change.title ?? "Diagram",
                    kind: ChatFrameResultText.kind(change.place), name: agent.name)
                theme.palette.borderSubtle.frame(height: RafuMetrics.hairline)
                VStack(alignment: .leading, spacing: RafuMetrics.space3) {
                    if let frame {
                        ChatFramePicture(frame: frame, board: board) { open(frame.id) }
                    }
                    ChatFrameResultFooter(
                        counts: ChatFrameResultText.counts(nodes: nodeIDs.count, links: links),
                        note: ChatFrameResultText.note(change, on: board),
                        canUndo: log.canUndo(change.id, on: board),
                        undo: { log.undo(change.id, on: board) },
                        open: frame.map { frame in { open(frame.id) } },
                        hasOpen: change.frameID != nil)
                }
                .padding(RafuMetrics.space3)
            } else {
                ChatFrameRefusal(outcome: change.outcome).padding(RafuMetrics.space3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(theme.palette.elevatedBackground)
        .clipShape(shape)
        .overlay(shape.strokeBorder(theme.palette.borderSubtle).allowsHitTesting(false))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(ChatFrameResultText.spoken(change, name: agent.name))
    }

    private func open(_ frame: CanvasCardID) { panel.item = .frame(frame) }
}

/// The words of a result card.
@MainActor
enum ChatFrameResultText {
    static func kind(_ place: ChatBoardChange.Place) -> String {
        switch place {
        case .filledFrame: "Frame · filled by"
        case .changedFrame: "Frame · changed by"
        case .newFrame: "Frame · made by"
        case .board: "Diagram on the board · made by"
        }
    }

    /// "4 nodes, 4 arrows"
    static func counts(nodes: Int, links: Int, joined: String = ", ") -> String {
        "\(nodes) \(nodes == 1 ? "node" : "nodes")\(joined)\(links) \(links == 1 ? "arrow" : "arrows")"
    }

    /// What the diagram is now. "Undone" only while its nodes are gone: a Redo on
    /// the board brings them back.
    static func note(_ change: ChatBoardChange, on board: CanvasBoardState) -> String {
        guard case .built(let nodeIDs, _) = change.outcome else { return "" }
        let isThere = board.cards.contains { nodeIDs.contains($0.id.rawValue) }
        if isThere { return "You can edit it." }
        guard change.isUndone else { return "It is not in the Ensemble now." }
        return switch change.place {
        case .filledFrame, .changedFrame: "Undone. The frame is as before."
        case .newFrame, .board: "Undone. The Ensemble is as before."
        }
    }

    /// The word in colour, and the reason.
    static func refusal(_ outcome: ChatBoardChange.Outcome) -> (word: String, reason: String) {
        switch outcome {
        case .built: ("", "")
        case .denied: ("Denied.", "Nothing changed.")
        case .expired: ("No answer.", "Nobody approved it in time, so nothing changed.")
        case .blocked:
            ("Blocked.", "Agent control is Off, so an agent cannot change the board.")
        case .failed(let reason): ("Not built.", reason)
        }
    }

    static func spoken(_ change: ChatBoardChange, name: String) -> String {
        let title = change.title.map { " \($0)" } ?? ""
        switch change.outcome {
        case .built(let nodeIDs, let links):
            return "Diagram\(title) by \(name), \(counts(nodes: nodeIDs.count, links: links))"
        case .denied, .expired, .blocked, .failed:
            return "Diagram\(title) of \(name): \(refusal(change.outcome).word)"
        }
    }
}

private struct ChatFrameResultHeader: View {
    let title: String
    let kind: String
    let name: String
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: RafuMetrics.space2) {
            Image(systemName: "pencil")
                .foregroundStyle(theme.palette.textSecondary)
                .accessibilityHidden(true)
            // A title can come from an agent: never as Markdown.
            Text(verbatim: title)
                .fontWeight(.semibold)
                .foregroundStyle(theme.palette.textPrimary)
                .truncationMode(.middle)
            Text(verbatim: "· \(kind) \(name)")
                .foregroundStyle(theme.palette.textMuted)
                .layoutPriority(1)
            Spacer(minLength: 0)
        }
        .font(.rafu(13.5))
        .lineLimit(1)
        .padding(.horizontal, RafuMetrics.space3)
        .padding(.vertical, RafuMetrics.space2)
    }
}

/// The frame as it is now, in the size of the card. A click opens it.
private struct ChatFramePicture: View {
    let frame: CanvasCard
    let board: CanvasBoardState
    let open: () -> Void
    @State private var scene: CanvasDiagramExportScene?
    @State private var isHovering = false
    @Environment(\.rafuTheme) private var theme

    private static let height: CGFloat = 190
    /// An image card shows its glyph: the picture reads no file.
    private static let noFolder = URL(filePath: "/dev/null", directoryHint: .isDirectory)

    /// The part of the board that the picture shows.
    private struct Content: Equatable {
        let cards: [CanvasCard]
        let connections: [CanvasConnection]
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: open) {
            GeometryReader { geometry in
                if let scene {
                    let scale = Self.scale(of: scene.bounds.size, in: geometry.size)
                    CanvasDiagramExportView(scene: scene, board: board)
                        // The board has its own zoom, and not the text size.
                        .environment(\.rafuTypeScale, 1)
                        .scaleEffect(scale)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .accessibilityHidden(true)
                }
            }
            .frame(height: Self.height)
            .background(theme.palette.editorBackground)
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(
                    isHovering ? theme.palette.borderStrong : theme.palette.borderSubtle)
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("Open the frame")
        .accessibilityLabel("Open the frame \(frame.title)")
        .onChange(
            of: Content(cards: board.cards, connections: board.connections), initial: true
        ) { _, content in
            var document = CanvasDocument(title: "")
            document.cards = content.cards
            document.connections = content.connections
            scene = CanvasDiagramExportScene(
                document: document,
                ids: CanvasFrameLayout.closure(
                    of: [frame.id], in: CanvasFrameLayout.nodes(content.cards)),
                rootURL: Self.noFolder)
        }
    }

    /// The whole frame with 4 points round it, never larger than on the board.
    /// - Parameter size: The size of an export, which has its own wide margin.
    private static func scale(of size: CGSize, in room: CGSize) -> CGFloat {
        let margin = 2 * CanvasDiagramExportPlan.padding
        let (width, height) = (size.width - margin, size.height - margin)
        guard width > 0, height > 0 else { return 1 }
        return max(0.01, min(1, (room.width - 8) / width, (room.height - 8) / height))
    }
}

private struct ChatFrameResultFooter: View {
    let counts: String
    let note: String
    let canUndo: Bool
    let undo: () -> Void
    /// Nil while the frame is not on the board.
    let open: (() -> Void)?
    let hasOpen: Bool
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        RafuRowOrTwoLines {
            HStack(spacing: RafuMetrics.space2) {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark").foregroundStyle(style.goodText)
                    Text("\(counts).").foregroundStyle(style.goodText).rafuKeepsWidth()
                }
                Text(note)
                    .foregroundStyle(theme.palette.textSecondary)
                    .rafuLineLimit(1)
            }
            .accessibilityElement(children: .combine)
        } trailing: {
            HStack(spacing: RafuMetrics.space2) {
                Button("Undo", action: undo)
                    .disabled(!canUndo)
                    .help(
                        canUndo
                            ? "Take the diagram back, in one step"
                            : "Undo is here only until the next change of the Ensemble")
                if hasOpen {
                    Button("Open") { open?() }
                        .disabled(open == nil)
                        .help(open == nil ? "The frame is not in the Ensemble" : "Open the frame")
                }
            }
            .buttonStyle(RafuSecondaryButtonStyle())
            .rafuKeepsWidth()
        }
        .font(.rafu(13.5))
    }
}

/// "Denied. Nothing changed."
private struct ChatFrameRefusal: View {
    let outcome: ChatBoardChange.Outcome
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        let words = ChatFrameResultText.refusal(outcome)
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: "xmark").foregroundStyle(style.badText).accessibilityHidden(true)
            Text(words.word).foregroundStyle(style.badText)
            Text(verbatim: words.reason)
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.rafu(13.5))
        .accessibilityElement(children: .combine)
    }
}
