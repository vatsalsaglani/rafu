import SwiftUI

/// One board card in the panel, drawn by the same face as on the board.
struct ChatPanelCardBody: View {
    let card: CanvasCard
    let face: ChatPanelFace
    let board: CanvasBoardState
    let session: WorkspaceSession
    let presentationID: UUID
    let width: Double

    var body: some View {
        content
            // A face is made for a card of a fixed size: it must not push the
            // header or the panel's edge.
            .canvasCardFill()
            .clipped()
            .environment(\.canvasPresentationID, presentationID)
            // As in the board's card shell: a face paints over an opaque card.
            .environment(\.rafuWindowSurface, .solid)
    }

    @ViewBuilder private var content: some View {
        switch face {
        case .note: note
        case .file(let path):
            CanvasFileCard(card: card, path: path, board: board, session: session)
        case .image(let path):
            CanvasImageContent(path: path, session: session, pixels: 1_024)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
                .onTapGesture(count: 2) { session.openCanvasFile(path) }
                .help("Double-click to open \(path)")
        case .web: CanvasWebCard(card: card, board: board, session: session)
        case .mermaid:
            CanvasMermaidCard(
                card: card, board: board,
                zoom: EnsembleChatViewStates.shared.state(for: board).frames.state(for: card.id))
        case .generatedView(let view):
            GeneratedViewCard(card: card, content: view, board: board, session: session)
        case .terminal: CanvasTerminalCard(card: card, board: board, session: session)
        case .links, .shared, .openFile, .frame, .boardOnly, .missing: EmptyView()
        }
    }

    private var note: some View {
        var shown = card
        // The format bar sizes itself from the card's width.
        shown.rect.width = width
        return CanvasNoteCard(
            card: shown, board: board, session: session, presentationID: presentationID,
            isCurrentPresentation: session.canvasResources[board.id]?.canPresent(
                owner: presentationID) == true
        )
        // The note binds its model to the board's zoom when it appears. The
        // panel is always at full size: without this, Edit on a board below
        // 50 % would zoom the board. A task runs after that `onAppear`.
        .task {
            session.canvasNoteModel(boardID: board.id, card: card)?.scale = { 1 }
        }
        .onDisappear { restoreBoardScale() }
    }

    private func restoreBoardScale() {
        session.canvasNoteModel(boardID: board.id, card: card)?.scale = { [weak board] in
            board?.viewportScale ?? 1
        }
    }
}

/// Another view presents the board. It waits a moment before it shows: when
/// the user switches from Board to Chat, the board lets go one step after the
/// panel appears.
struct ChatPanelElsewhereNotice: View {
    let presenter: CanvasPresenter
    let takeOver: () -> Void
    @State private var isShown = false

    var body: some View {
        ZStack {
            if isShown {
                ChatPanelNotice(
                    symbol: "rectangle.on.rectangle", title: ChatPanelHandOver.message(presenter)
                ) {
                    Button("Show Here", action: takeOver)
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                        .help("Show the card in this panel. The other view lets go of it.")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            isShown = true
        }
    }
}
