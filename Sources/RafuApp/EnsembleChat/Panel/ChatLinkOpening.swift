import AppKit
import SwiftUI

/// What a click on a link in an agent's reply does. A web address opens in
/// Rafu: in the side panel of the chat, or as a card on the board. With Command
/// or Shift it opens in the default browser of the Mac. A path opens as a file: beside
/// the chat, or in the editor from the board.
@MainActor
enum ChatLinkOpening {
    /// The address for a web card. Nil: macOS opens the link.
    nonisolated static func destination(
        for url: URL, modifiers: NSEvent.ModifierFlags
    ) -> CanvasWebDestination? {
        guard modifiers.isDisjoint(with: [.command, .shift]),
            CanvasWebDestination.isWebAddress(url)
        else { return nil }
        return try? CanvasWebDestination(typed: url.absoluteString)
    }

    /// Shows the web card that has this address, or adds one. The click is the
    /// user action that permits the load.
    static func open(
        _ destination: CanvasWebDestination, on board: CanvasBoardState,
        session: WorkspaceSession, view: CanvasViewMode
    ) {
        let known = board.cards.first {
            if case .web(let other) = $0.content {
                other.address == destination.address
            } else {
                false
            }
        }
        if let known { return show(known, on: board, session: session, view: view) }
        guard board.cards.count < CanvasLimits.cards else {
            board.showNotice(CanvasFrameEditError.boardFull.localizedDescription)
            return
        }
        session.performCanvasEdit(board) {
            let id = try board.add(
                title: String(destination.siteLabel.prefix(120)),
                content: .web(destination: destination))
            guard let card = board.cards.first(where: { $0.id == id }) else { return }
            show(card, on: board, session: session, view: view)
        }
    }

    private static func show(
        _ card: CanvasCard, on board: CanvasBoardState, session: WorkspaceSession,
        view: CanvasViewMode
    ) {
        switch view {
        case .chat:
            EnsembleChatViewStates.shared.state(for: board).panel.item = .card(card.id)
        case .board:
            board.revealCard(card.id)
            board.select([card.id])
        }
        // Not `connectCanvasWeb`: a closed panel presents the board one step later.
        // The page can have gone to another address since the last click.
        guard let web = session.canvasResources[board.id]?.web(for: card),
            web.phase != .live || web.location != web.destination.url
        else { return }
        web.open(web.destination)
        session.canvasWebSleeper.pageLoaded(web)
    }
}

extension View {
    /// The links in the replies below this view open in Rafu.
    func opensChatLinks(
        on board: CanvasBoardState, session: WorkspaceSession, view: CanvasViewMode
    ) -> some View {
        environment(
            \.openURL,
            OpenURLAction { url in
                MainActor.assumeIsolated {
                    if let link = ChatFileLink(url) {
                        let showsInFinder = ChatFileOpening.isFinderClick
                        if view == .chat {
                            let panel = EnsembleChatViewStates.shared.state(for: board).panel
                            ChatFileOpening.openInPanel(
                                link, in: session, showsInFinder: showsInFinder,
                                refuse: { board.showNotice($0) },
                                preview: { path, line in
                                    if let file = ChatOpenFile(path: path, line: line) {
                                        panel.openFile(file)
                                    }
                                })
                        } else {
                            ChatFileOpening.open(link, in: session, showsInFinder: showsInFinder) {
                                board.showNotice($0)
                            }
                        }
                        return .handled
                    }
                    guard
                        let destination = ChatLinkOpening.destination(
                            for: url, modifiers: NSEvent.modifierFlags)
                    else { return .systemAction }
                    ChatLinkOpening.open(destination, on: board, session: session, view: view)
                    return .handled
                }
            })
    }
}
