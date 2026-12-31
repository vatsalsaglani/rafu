import RafuCore
import SwiftUI

/// The files of one row of the conversation, and what a press on one of them needs.
struct ChatSharedSource {
    let shared: ChatSharedFiles
    let row: ChatRow.ID
    let agent: ChatAgentEntry
    let panel: ChatPanelSelection
    let session: WorkspaceSession
    let actions: ChatReplyActions
    /// Where the agent worked when it wrote the row. Nil when its program does not
    /// record it.
    var folder: String?
    /// Puts "Number 3 (cedar.wav)" in the message field: the number, the name of the
    /// file and the title of the block. Nil where there is no message field.
    var answer: ((Int, String, String) -> Void)?

    var sessionID: String {
        if case .event(let id) = row { id.sessionID } else { "" }
    }

    /// The session ID, when the program of the agent keeps a folder for each
    /// conversation. It never comes from a path.
    var conversation: String? { Self.conversation(sessionID, of: agent) }

    static func conversation(_ sessionID: String, of agent: ChatAgentEntry) -> String? {
        agent.cli == .antigravity ? sessionID : nil
    }

    /// - Parameter plays: The press was on a video, so it starts.
    func open(_ index: Int, plays: Bool = false) {
        panel.openShared(
            .init(
                shared: shared, index: index, card: agent.id, row: row, sessionID: sessionID,
                conversation: conversation), plays: plays)
        findInWorktree(shared.files[index], plays: plays)
    }

    /// Shows a file beside the chat. A press on "Show" counts for the conversation of
    /// this row.
    @discardableResult
    func preview(_ link: ChatFileLink) -> Task<Void, Never> {
        actions.previewFile(
            link, from: startFolder, in: session, panel: panel, sessionID: sessionID,
            conversation: conversation)
    }

    private var startFolder: String? { folder ?? agent.folder(in: session) }

    /// A row shows a relative path in the open folder, because Rafu looks into no other
    /// folder before a click. When it is not there, the click looks in the others.
    @discardableResult
    func findInWorktree(_ file: ChatSharedFile, plays: Bool = false) -> Task<Void, Never>? {
        let root = session.roots.first { ChatFileLink(path: file.path).isBelow($0.path) }
        guard let root else { return nil }
        let link = ChatFileLink(
            path: ChatFileLink(path: file.path).path(
                in: URL(filePath: root.path, directoryHint: .isDirectory)))
        let projects = session.roots.map(\.path)
        let folder = startFolder
        return Task {
            guard await !ChatFileOpening.exists(file.path),
                let found = await ChatFileFinder.find(link, folder: folder, projects: projects),
                found.isThere, found.path != file.path,
                // The user did not go to another file in the meantime.
                panel.item == .shared, panel.shared?.row == row, panel.shared?.file == file,
                let open = ChatOpenFile(
                    path: found.path, sessionID: sessionID, conversation: conversation,
                    worktree: found.worktree)
            else { return }
            panel.openFile(open)
            if plays { panel.startMedia(found.path) }
        }
    }

    /// Opens the picture that a link in the text names beside the chat, when it is one
    /// of the reply. A picture that only the link names opens as each other file.
    ///
    /// - Parameter isOutside: The user wants the program of macOS for this file.
    /// - Returns: False for each other link.
    func openPicture(
        _ url: URL, root: String?, home: String = NSHomeDirectory(), isOutside: Bool = false
    ) -> Bool {
        if let index = ChatReplyPictures.range(of: url)?.lowerBound {
            guard shared.files.indices.contains(index) else { return false }
            open(index)
            return true
        }
        guard !isOutside,
            let path = ChatReplyPictures.path(
                ofPicture: url.absoluteString, root: root, home: home)
        else { return false }
        guard let index = shared.files.firstIndex(where: { $0.path == path }) else { return false }
        open(index)
        return true
    }
}

extension ChatAgentEntry {
    /// The folder of the shell that the agent runs in, for a program that records none.
    /// Only for a click: it asks the process.
    @MainActor
    func folder(in session: WorkspaceSession) -> String? {
        guard
            let terminal = controllerID.flatMap({
                session.terminal.terminalController(sessionID: $0)
            })
        else { return nil }
        terminal.refreshCurrentDirectoryFromProcess()
        return terminal.currentDirectoryPath
    }
}

/// The files that an agent gave to the user, in the conversation: the count or the
/// title, the pictures in rows that keep their shape, the other files as cards, and
/// the caption.
struct ChatSharedFilesRow: View {
    let source: ChatSharedSource
    /// The files of this row. Nil for all of them.
    var range: Range<Int>?
    /// Text of the agent.
    var title: String?
    /// The files that Rafu does not name.
    let droppedCount: Int

    @State private var isHovering = false
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    private var files: ArraySlice<ChatSharedFile> {
        source.shared.files[range ?? source.shared.files.indices]
    }

    var body: some View {
        let countText = ChatSharedFiles.countText(files)
        VStack(alignment: .leading, spacing: 6) {
            header(countText)
            ChatSharedFileRows(source: source, range: files.indices)
            if droppedCount > 0 {
                Label(droppedText, systemImage: "exclamationmark.triangle")
                    .font(.rafu(11.5))
                    .foregroundStyle(theme.palette.textSecondary)
            }
            if let caption = source.shared.caption { ChatSharedCaption(text: caption) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            [title, "\(countText) from \(source.agent.name)"].compactMap(\.self)
                .joined(separator: ", "))
    }

    private var symbol: String {
        let kinds = Set(files.map { ChatMediaKind(path: $0.path) })
        if kinds == [.sound] { return "waveform" }
        if kinds == [.video] { return "film" }
        return files.count > 1 ? "rectangle.stack" : "photo"
    }

    /// Why no sound of this block can play now. It takes the place of the count, so
    /// that no height changes when Rafu Voice starts.
    private var block: VoiceSampleBlock? {
        guard files.contains(where: { ChatMediaKind(path: $0.path) != nil }) else { return nil }
        return source.panel.media.block
    }

    private func header(_ countText: String) -> some View {
        let block = block
        return HStack(spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(style.tint(source.agent.cli))
                .accessibilityHidden(true)
            Text(verbatim: title ?? countText)
                .fontWeight(.semibold)
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
            if let block {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(style.mark(.warning))
                    .accessibilityHidden(true)
                Text(ChatMediaText.blocked(block))
                    .foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                    .help(ChatMediaText.blocked(block))
            } else if title != nil {
                Text(countText)
                    .foregroundStyle(theme.palette.textSecondary)
                    .fixedSize()
            }
            Spacer(minLength: 4)
            if !files.isEmpty {
                RafuIconButton(
                    "Open beside the chat", icon: "sidebar.right",
                    tooltip: "Open beside the chat", size: 20, iconSize: 11
                ) { source.open(files.startIndex) }
                .opacity(isHovering || style.isFlat ? 1 : 0.55)
            }
        }
        .font(.rafu(12))
        .rafuFrame(minHeight: 20)
    }

    private var droppedText: String {
        droppedCount == 1
            ? "1 file could not be shown." : "\(droppedCount) files could not be shown."
    }
}

/// The tiles and the cards of some files of a reply, with the words of the agent
/// about them. Its height never changes for one width.
struct ChatSharedFileRows: View {
    let source: ChatSharedSource
    let range: Range<Int>

    /// The rows are on the screen. They load nothing before that: the column makes
    /// each of its rows, also those that nobody sees.
    @State private var isVisible = false

    var body: some View {
        let panel = source.panel
        let isOpen = panel.item == .shared && panel.shared?.row == source.row
        let focus = panel.sharedFocus
        VStack(alignment: .leading, spacing: 6) {
            ChatSharedGrid(
                source: source, range: range,
                places: source.session.sharedFilePlaces(
                    allowed: panel.sharedFolders.folders, conversation: source.conversation),
                isVisible: isVisible, selected: isOpen ? panel.shared?.index : nil,
                focusRequest: focus.flatMap {
                    $0.row == source.row && range.contains($0.index) ? $0 : nil
                })
            if !captions.isEmpty { ChatSharedCaption(text: captions) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onScrollVisibilityChange(threshold: 0.01) { isVisible = $0 }
    }

    /// In the order of the tiles. A picture with no caption gives its name, so that
    /// each caption stays at the place of its picture. A sound and a video have their own words.
    private var captions: String {
        let files = source.shared.files[range].filter { ChatMediaKind(path: $0.path) == nil }
        guard files.contains(where: { $0.caption != nil }) else { return "" }
        return files.map { $0.caption ?? $0.name }.joined(separator: " · ")
    }
}

/// Text of an agent below its pictures: never as Markdown.
private struct ChatSharedCaption: View {
    let text: String
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Text(verbatim: text)
            .font(.rafuReading(13))
            .foregroundStyle(theme.palette.textSecondary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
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

    let source: ChatSharedSource
    let range: Range<Int>
    let places: ChatSharedFilePlaces
    let isVisible: Bool
    let selected: Int?
    let focusRequest: ChatSharedFocus?

    @FocusState private var focused: Int?
    @RafuScaled(52) private var cardHeight
    @Environment(\.rafuTypeScale) private var textScale

    private var panel: ChatPanelSelection { source.panel }
    private var actions: ChatReplyActions { source.actions }
    private var sessionID: String { source.sessionID }

    var body: some View {
        let items = range.map { Item(id: $0, file: source.shared.files[$0]) }
        let pictures = items.filter { $0.file.kind == .image }
        let numbers = ChatMediaLayout.numbers(of: items.map(\.file))
        let sounds = zip(items, numbers).compactMap { item, number in
            ChatMediaKind(path: item.file.path) == .sound
                ? ChatMediaSoundList.Entry(id: item.id, file: item.file, number: number) : nil
        }
        let videos = items.filter { ChatMediaKind(path: $0.file.path) == .video }
        let others = items.filter {
            $0.file.kind != .image && ChatMediaKind(path: $0.file.path) == nil
        }
        let space = ChatSharedGridSpace(
            aspects: pictures.map(\.file.aspect),
            pixelWidth: pictures.count == 1 ? pictures[0].file.width : nil,
            soundCount: sounds.count, videoCaptions: videos.map { $0.file.caption != nil },
            textScale: textScale, cardCount: others.count, cardHeight: cardHeight)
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
                    if !sounds.isEmpty {
                        ChatMediaSoundList(
                            source: source, title: soundListTitle(sounds.count),
                            entries: sounds, places: places, width: geometry.size.width,
                            isVisible: isVisible)
                    }
                    ForEach(videos) { video($0, width: geometry.size.width) }
                    if !others.isEmpty { cards(others, width: geometry.size.width) }
                }
                .onChange(of: focusRequest, initial: true) { _, request in
                    guard let request else { return }
                    // A picture behind the "+3" has the tile with the count.
                    let shown =
                        rows.rows.joined().map { pictures[$0.index].id }
                        + (videos + others).map(\.id)
                    focused =
                        shown.contains(request.index)
                        ? request.index : rows.rows.last?.last.map { pictures[$0.index].id }
                    panel.answerSharedFocus()
                }
            }
        }
    }

    /// "5 sounds" for VoiceOver, before it reaches one row of the list.
    private func soundListTitle(_ count: Int) -> String {
        count == 1 ? "1 sound" : "\(count) sounds"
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
            isFocused: focused == item.id, open: { source.open(item.id) },
            show: { panel.sharedGrants.add(item.file.path, in: sessionID) },
            always: { folder in
                if let problem = panel.sharedFolders.allowByClick(folder) { actions.show(problem) }
            }, notify: actions.show
        )
        .focused($focused, equals: item.id)
        .onKeyPress(.leftArrow) { move(-1, from: item.id, in: line) }
        .onKeyPress(.rightArrow) { move(1, from: item.id, in: line) }
    }

    private func video(_ item: Item, width: Double) -> some View {
        let tile = ChatMediaLayout.videoTile(width: width)
        return ChatMediaVideoTile(
            request: ChatSharedFileRequest(
                file: item.file, places: places,
                isGranted: panel.sharedGrants.contains(item.file.path, in: sessionID)),
            size: CGSize(width: max(tile.width, 1), height: tile.height),
            textHeight: ChatMediaLayout.videoTextHeight(
                hasCaption: item.file.caption != nil, scale: textScale),
            isVisible: isVisible, isSelected: selected == item.id,
            isFocused: focused == item.id, media: panel.media,
            open: { source.open(item.id, plays: true) },
            show: { panel.sharedGrants.add(item.file.path, in: sessionID) },
            notify: actions.show
        )
        .focused($focused, equals: item.id)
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
                            isFocused: focused == item.id, open: { source.open(item.id) },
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
    let soundCount: Int
    /// For each video, whether it has a caption.
    let videoCaptions: [Bool]
    let textScale: Double
    let cardCount: Int
    let cardHeight: CGFloat

    func rows(width: CGFloat) -> ChatSharedFileLayout.Rows {
        ChatSharedFileLayout.rows(aspects, width: Double(width), pixelWidth: pixelWidth)
    }

    func height(width: CGFloat) -> CGFloat {
        let gap = CGFloat(ChatSharedFileLayout.gap)
        let pictures = CGFloat(rows(width: width).height)
        let sounds = CGFloat(
            ChatMediaLayout.soundListHeight(count: soundCount, width: Double(width)))
        let lines = ChatSharedFileLayout.cards(count: cardCount, width: Double(width)).rows
        let cards = CGFloat(lines) * (cardHeight + gap) - (lines > 0 ? gap : 0)
        var total = pictures
        if sounds > 0 { total += (total > 0 ? gap : 0) + sounds }
        let videos = CGFloat(
            ChatMediaLayout.videoListHeight(
                captions: videoCaptions, width: Double(width), scale: textScale))
        if videos > 0 { total += (total > 0 ? gap : 0) + videos }
        if cards > 0 { total += (total > 0 ? gap : 0) + cards }
        return total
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
