import SwiftUI

/// The panel at the right of the chat. It shows one card of the board, one
/// agent's live terminal, or the message links. Closed (`item` is nil) it
/// takes no space and holds nothing.
///
/// The host puts it beside the conversation in one `HStack`, at one stable
/// place in the view tree, and hides the conversation while
/// `selection.isFullSize` is true and an item is open.
struct EnsembleChatPanel: View {
    let board: CanvasBoardState
    let session: WorkspaceSession
    let selection: ChatPanelSelection
    /// Kept while the panel is closed, so a fast close and open is one owner.
    @State private var presentationID = UUID()

    var body: some View {
        if let item = selection.item {
            ChatPanelContainer(
                board: board, session: session, selection: selection,
                item: ChatPanelTabs.normalized(item, cards: board.cards),
                presentationID: presentationID
            )
            .frame(
                minWidth: ChatPanelWidth.minimum,
                maxWidth: selection.isFullSize
                    ? .infinity : ChatPanelWidth.clamped(selection.width),
                minHeight: 0, maxHeight: .infinity, alignment: .top
            )
            // The conversation gives way first, down to its own minimum.
            .layoutPriority(1)
            .chatStyled()
        }
    }
}

private struct ChatPanelContainer: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatShowOnBoard) private var showOnBoard
    let board: CanvasBoardState
    let session: WorkspaceSession
    let selection: ChatPanelSelection
    let item: ChatPanelItem
    let presentationID: UUID
    @State private var interaction = CanvasInteractionState()
    @State private var shownWidth = ChatPanelWidth.standard
    @State private var lastTerminal: CanvasCardID?
    @FocusState private var tabsFocused: Bool

    private var resources: CanvasBoardResources? { session.canvasResources[board.id] }

    var body: some View {
        let card = item.cardID.flatMap { id in board.cards.first { $0.id == id } }
        let face = ChatPanelFace.resolve(item, card: card)
        let items = ChatPanelTabs.items(
            cards: board.cards, terminal: shownTerminal, closed: selection.closed,
            hasShared: selection.shared != nil, hasFile: selection.files.current != nil)
        let handOver = ChatPanelHandOver.decide(
            resources?.standing(of: presentationID) ?? .free)
        HStack(spacing: 0) {
            if !selection.isFullSize {
                ChatPanelResizeHandle(selection: selection, shownWidth: shownWidth)
            }
            VStack(spacing: 0) {
                ChatPanelTabStrip(
                    board: board, selection: selection, item: item,
                    items: items, closedItems: closedItems, label: label,
                    isFocused: $tabsFocused, choose: choose,
                    close: { selection.closeTabs($0, in: items) }, remove: remove, add: add,
                    enterContent: enterContent)
                // The address bar of a web card already names it.
                if let card, face != .missing, face != .web || handOver != .show { header(card) }
                content(face, card: card, handOver: handOver)
                    .canvasCardFill(alignment: .top)
            }
        }
        .canvasCardFill()
        .rafuDeckFill(theme.palette.editorBackground, .deck)
        .environment(interaction)
        .onGeometryChange(for: Double.self) {
            $0.size.width
        } action: {
            shownWidth = $0
        }
        .background(
            // Only for its window events: hidden window, screen lock.
            CanvasScrollBridge(
                isEnabled: false, pan: { _, _ in }, zoom: { _, _ in },
                hidden: { resources?.pause() },
                visible: { resources?.windowBecameAvailable() })
        )
        .background(
            CanvasReturnKeyMonitor(isActive: board.contentIsActive && handOver == .show) {
                board.leaveContent()
                tabsFocused = true
            }
        )
        .background(
            ChatPanelFocusWatcher {
                guard board.contentIsActive, resources?.canPresent(owner: presentationID) == true
                else { return }
                board.leaveContent()
            }
        )
        // Level-triggered: the board view lets go one step after this panel
        // appears, and a reload installs new resources with no presenter.
        .onChange(of: handOver, initial: true) { _, handOver in
            if handOver == .take { present() }
        }
        .onChange(of: ObjectIdentifier(board)) { _, _ in present() }
        .onChange(of: board.changeStamp) { _, _ in
            resources?.prune()
            EnsembleChatViewStates.shared.state(for: board).frames.prune(
                keeping: Set(board.cards.map(\.id)))
        }
        .onChange(of: item, initial: true) { _, item in
            if case .terminal(let id) = item { lastTerminal = id }
            // Another card is open now: the keyboard no longer belongs to the old one.
            if board.contentIsActive, board.focusedCardID != item.cardID,
                resources?.canPresent(owner: presentationID) == true
            {
                board.leaveContent()
            }
        }
        .onAppear { selection.width = ChatPanelWidth.stored(in: .standard) }
        // The container goes only when the panel closes or the chat goes; an
        // item change keeps it. So this is no release on a branch swap.
        .onDisappear { resources?.hide(owner: presentationID) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Side panel")
    }

    private var shownTerminal: CanvasCardID? {
        if case .terminal(let id) = item { return id }
        return lastTerminal
    }

    /// The tabs that the user closed and can open again.
    private var closedItems: [ChatPanelItem] {
        ChatPanelTabs.items(cards: board.cards, terminal: nil)
            .filter { $0.cardID.map(selection.closed.contains) ?? false }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ face: ChatPanelFace, card: CanvasCard?, handOver: ChatPanelHandOver)
        -> some View
    {
        if face == .links {
            ChatPanelLinksView(board: board, session: session)
        } else if face == .shared {
            // The shared files of a reply. They are on no board.
            ChatSharedViewer(selection: selection, session: session)
                .opensChatLinks(on: board, session: session, view: .chat)
        } else if face == .openFile {
            ChatFileViewer(selection: selection, session: session) { tabsFocused = true }
                .opensChatLinks(on: board, session: session, view: .chat)
        } else if let card, face == .frame {
            // It shows no live terminal or web page, so it needs no turn to
            // present the board.
            ChatFramePane(
                card: card, board: board, session: session, panel: selection,
                state: EnsembleChatViewStates.shared.state(for: board).frames.state(for: card.id),
                open: { choose(ChatPanelTabs.normalized(.card($0.id), cards: board.cards)) }
            )
            .id(card.id)
        } else if let card, face == .boardOnly {
            ChatPanelNotice(
                symbol: card.content.symbol, title: "Open on the board",
                message: "The board shows this \(card.content.kindName.lowercased())."
            ) {
                if let showOnBoard {
                    Button("Show on the Board") { showOnBoard(card.id) }
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                }
            }
        } else if let card {
            switch handOver {
            case .take: Color.clear
            case .notice(let presenter):
                ChatPanelElsewhereNotice(presenter: presenter, takeOver: present)
            case .show:
                ChatPanelCardBody(
                    card: card, face: face, board: board, session: session,
                    presentationID: presentationID, width: shownWidth
                )
                // Face state (an open editor, a loaded excerpt) is per card.
                .id(card.id)
            }
        } else {
            ChatPanelNotice(
                symbol: "rectangle.dashed", title: "This card is not on the board",
                message: "Choose another tab.")
        }
    }

    private func header(_ card: CanvasCard) -> some View {
        HStack(spacing: 8) {
            Text(label(item).title)
                .font(.rafu(13, weight: .semibold))
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
                .layoutPriority(1)
            Text(ChatPanelText.byline(for: card))
                .font(.rafu(11))
                .foregroundStyle(theme.palette.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let showOnBoard {
                Button {
                    showOnBoard(card.id)
                } label: {
                    Image(systemName: "square.on.square.dashed")
                }
                .buttonStyle(RafuIconButtonStyle(size: 24, iconSize: 12))
                .help("Show on the Board")
                .accessibilityLabel("Show on the board")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .rafuFrame(height: 32)
    }

    private func label(_ item: ChatPanelItem) -> ChatPanelTabLabel {
        if item == .shared {
            return ChatPanelTabLabel(title: "Shared Files", symbol: "rectangle.stack")
        }
        if item == .file {
            let name = selection.files.current?.file.name ?? "File"
            return ChatPanelTabLabel(title: name, symbol: ChatSharedFileKind.symbol(name))
        }
        guard let id = item.cardID else {
            return ChatPanelTabLabel(title: "Message Links", symbol: "arrow.left.arrow.right")
        }
        guard let card = board.cards.first(where: { $0.id == id }) else {
            return ChatPanelTabLabel(title: "Card", symbol: "rectangle.dashed")
        }
        if case .web(let destination) = card.content {
            return ChatPanelTabLabel.web(
                cardTitle: card.title, destination: destination, page: resources?.web(for: card))
        }
        if case .terminal = card.content,
            let agent = EnsembleChatServices.shared.directory?
                .agents(on: board, session: session).first(where: { $0.cardID == id })
        {
            return ChatPanelTabLabel(
                title: "\(agent.name)’s Terminal", symbol: card.content.symbol)
        }
        return ChatPanelTabLabel(title: card.title, symbol: card.content.symbol)
    }

    // MARK: Actions

    private func present() { resources?.present(owner: presentationID, as: .chatPanel) }

    /// A click on a tab, or a choice in the tab menu. It also wakes a page that
    /// sleeps, as in a browser. A page that never loaded stays inert.
    private func choose(_ item: ChatPanelItem) {
        selection.item = item
        guard let id = item.cardID, resources?.webs[id]?.phase == .sleeping else { return }
        session.connectCanvasWeb(id, board: board.id)
    }

    /// It asks first for a terminal and for a note with text, as on the board.
    private func remove(_ item: ChatPanelItem) {
        guard let id = item.cardID else { return }
        session.closeCanvasCards([id], on: board)
    }

    private func enterContent() {
        if item == .shared { return selection.focusSharedKeys() }
        if item == .file { return selection.focusFileKeys() }
        guard let id = item.cardID, resources?.canPresent(owner: presentationID) == true else {
            return
        }
        // With no page there is only the address to work in.
        if let web = resources?.webs[id], web.phase == .unloaded { web.wantsAddressFocus = true }
        board.focus(id)
    }

    private func add(_ choice: ChatPanelAddChoice) {
        ChatPanelAdding.perform(choice, on: board, session: session, view: .chat)
    }
}

extension ChatPanelTabLabel {
    static func web(
        cardTitle: String, destination: CanvasWebDestination, page: CanvasWebPreviewController?
    ) -> ChatPanelTabLabel {
        let title = CanvasCardPresentation.webTitle(
            cardTitle: cardTitle, destination: destination, pageTitle: page?.pageTitle)
        let location = page?.location ?? destination.url
        let site = location.flatMap(CanvasWebDestination.siteLabel)
        return ChatPanelTabLabel(
            title: title, symbol: "globe", site: CanvasWebSiteMark(location),
            detail: site == title ? nil : site, isAsleep: page?.phase == .sleeping)
    }
}
