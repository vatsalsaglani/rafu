import RafuCore
import SwiftUI

/// The files that an agent gave to the user, in the conversation: the count, the
/// pictures in rows that keep their shape, the other files as cards, and the
/// caption.
struct ChatSharedFilesRow: View {
    let shared: ChatSharedFiles
    let row: ChatRow.ID
    let agent: ChatAgentEntry
    let panel: ChatPanelSelection
    let session: WorkspaceSession
    let actions: ChatReplyActions

    /// The row is on the screen. It loads nothing before that: the column makes
    /// each of its rows, also those that nobody sees.
    @State private var isVisible = false
    @State private var isHovering = false
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            ChatSharedGrid(
                shared: shared,
                places: session.sharedFilePlaces(
                    allowed: panel.sharedFolders.folders), isVisible: isVisible,
                selected: panel.item == .shared && panel.shared?.row == row
                    ? panel.shared?.index : nil,
                focusRequest: panel.sharedFocus?.row == row ? panel.sharedFocus : nil,
                sessionID: sessionID, panel: panel, actions: actions, open: open)
            if shared.droppedCount > 0 {
                Label(droppedText, systemImage: "exclamationmark.triangle")
                    .font(.rafu(11.5))
                    .foregroundStyle(theme.palette.textSecondary)
            }
            if let caption = shared.caption {
                // Text of an agent: never as Markdown.
                Text(verbatim: caption)
                    .font(.rafuReading(13))
                    .foregroundStyle(theme.palette.textSecondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onHover { isHovering = $0 }
        .onScrollVisibilityChange(threshold: 0.01) { isVisible = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(shared.countText) from \(agent.name)")
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: shared.files.count > 1 ? "square.on.square" : "photo")
                .foregroundStyle(style.tint(agent.cli))
                .accessibilityHidden(true)
            Text(shared.countText)
                .fontWeight(.semibold)
                .foregroundStyle(theme.palette.textPrimary)
            Spacer(minLength: 4)
            RafuIconButton(
                "Open beside the chat", icon: "sidebar.right", tooltip: "Open beside the chat",
                size: 20, iconSize: 11
            ) { open(0) }
            .opacity(isHovering || style.isFlat ? 1 : 0.55)
        }
        .font(.rafu(12))
        .rafuFrame(minHeight: 20)
    }

    private var droppedText: String {
        shared.droppedCount == 1
            ? "1 file could not be shown." : "\(shared.droppedCount) files could not be shown."
    }

    private var sessionID: String {
        if case .event(let id) = row { id.sessionID } else { "" }
    }

    private func open(_ index: Int) {
        panel.openShared(
            .init(
                shared: shared, index: index, card: agent.id, row: row, sessionID: sessionID))
    }
}

/// The rows of pictures and the cards. Its height comes from the recorded sizes
/// and the width, in the same layout step, so it never changes when a picture
/// comes.
private struct ChatSharedGrid: View {
    private struct Item: Identifiable {
        /// The place in `shared.files`.
        let id: Int
        let file: ChatSharedFile
    }

    let shared: ChatSharedFiles
    let places: ChatSharedFilePlaces
    let isVisible: Bool
    let selected: Int?
    let focusRequest: ChatSharedFocus?
    let sessionID: String
    let panel: ChatPanelSelection
    let actions: ChatReplyActions
    let open: (Int) -> Void

    @FocusState private var focused: Int?
    @RafuScaled(52) private var cardHeight

    var body: some View {
        let items = shared.files.enumerated().map { Item(id: $0.offset, file: $0.element) }
        let pictures = items.filter { $0.file.kind == .image }
        let others = items.filter { $0.file.kind != .image }
        let space = ChatSharedGridSpace(
            aspects: pictures.map(\.file.aspect),
            pixelWidth: pictures.count == 1 ? pictures[0].file.width : nil,
            cardCount: others.count, cardHeight: cardHeight)
        space {
            GeometryReader { geometry in
                let rows = space.rows(width: geometry.size.width)
                VStack(alignment: .leading, spacing: ChatSharedFileLayout.gap) {
                    ForEach(rows.rows.indices, id: \.self) { line in
                        HStack(spacing: ChatSharedFileLayout.gap) {
                            ForEach(rows.rows[line], id: \.index) { tile in
                                let isLast =
                                    line == rows.rows.count - 1
                                    && tile.index == rows.rows[line].last?.index
                                picture(
                                    pictures[tile.index], tile, count: pictures.count,
                                    hidden: isLast ? rows.hiddenCount : 0,
                                    line: rows.rows[line].map { pictures[$0.index].id })
                            }
                        }
                    }
                    if !others.isEmpty { cards(others, width: geometry.size.width) }
                }
                .onChange(of: focusRequest, initial: true) { _, request in
                    guard let request else { return }
                    // A picture behind the "+3" has the tile with the count.
                    let shown =
                        rows.rows.joined().map { pictures[$0.index].id } + others.map(\.id)
                    focused =
                        shown.contains(request.index)
                        ? request.index : rows.rows.last?.last.map { pictures[$0.index].id }
                    panel.answerSharedFocus()
                }
            }
        }
    }

    private func picture(
        _ item: Item, _ tile: ChatSharedFileLayout.Tile, count: Int, hidden: Int, line: [Int]
    ) -> some View {
        ChatSharedTile(
            request: ChatSharedFileRequest(
                file: item.file, places: places,
                isGranted: panel.sharedGrants.contains(item.file.path, in: sessionID)),
            number: tile.index + 1, count: count,
            size: CGSize(width: tile.width, height: tile.height),
            hiddenCount: hidden, isVisible: isVisible, isSelected: selected == item.id,
            isFocused: focused == item.id, open: { open(item.id) },
            show: { panel.sharedGrants.add(item.file.path, in: sessionID) },
            always: { folder in
                if let problem = panel.sharedFolders.allowByClick(folder) { actions.show(problem) }
            }, notify: actions.show
        )
        .focused($focused, equals: item.id)
        .onKeyPress(.leftArrow) { move(-1, from: item.id, in: line) }
        .onKeyPress(.rightArrow) { move(1, from: item.id, in: line) }
    }

    private func cards(_ others: [Item], width: CGFloat) -> some View {
        let columns = ChatSharedFileLayout.cards(count: others.count, width: width).columns
        let gap = ChatSharedFileLayout.gap
        let side = (width - gap * CGFloat(columns - 1)) / CGFloat(columns)
        return VStack(alignment: .leading, spacing: gap) {
            ForEach(Array(stride(from: 0, to: others.count, by: columns)), id: \.self) { start in
                let line = others[start..<min(start + columns, others.count)]
                HStack(spacing: gap) {
                    ForEach(line) { item in
                        ChatSharedFileCard(
                            file: item.file, places: places, isSelected: selected == item.id,
                            isFocused: focused == item.id, open: { open(item.id) },
                            notify: actions.show
                        )
                        .frame(width: max(1, side), height: cardHeight)
                        .focused($focused, equals: item.id)
                        .onKeyPress(.leftArrow) { move(-1, from: item.id, in: line.map(\.id)) }
                        .onKeyPress(.rightArrow) { move(1, from: item.id, in: line.map(\.id)) }
                    }
                }
            }
        }
    }

    private func move(_ step: Int, from id: Int, in line: [Int]) -> KeyPress.Result {
        guard let index = line.firstIndex(of: id), line.indices.contains(index + step) else {
            return .handled
        }
        focused = line[index + step]
        return .handled
    }
}

/// Gives its one child the size of the rows for the width that it gets.
nonisolated struct ChatSharedGridSpace: Layout {
    let aspects: [Double?]
    let pixelWidth: Int?
    let cardCount: Int
    let cardHeight: CGFloat

    func rows(width: CGFloat) -> ChatSharedFileLayout.Rows {
        ChatSharedFileLayout.rows(aspects, width: Double(width), pixelWidth: pixelWidth)
    }

    func height(width: CGFloat) -> CGFloat {
        let gap = CGFloat(ChatSharedFileLayout.gap)
        let pictures = CGFloat(rows(width: width).height)
        let lines = ChatSharedFileLayout.cards(count: cardCount, width: Double(width)).rows
        let cards = CGFloat(lines) * (cardHeight + gap) - (lines > 0 ? gap : 0)
        return pictures + cards + (pictures > 0 && lines > 0 ? gap : 0)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.map { $0.isFinite ? max($0, 1) : 660 } ?? 660
        return CGSize(width: width, height: height(width: width))
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}
