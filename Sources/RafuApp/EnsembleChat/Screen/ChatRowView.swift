import AppKit
import MarkdownUI
import RafuCore
import SwiftUI

/// One row of the conversation, with its space above.
struct ChatRowView: View {
    let row: ChatRow
    let agent: ChatAgentEntry
    let agents: [ChatAgentEntry]
    let model: ChatScreenModel
    let panel: ChatPanelSelection
    let board: CanvasBoardState
    let session: WorkspaceSession
    /// What a view in a reply can do.
    let actions: ChatReplyActions
    let turn: ChatReplyTurn
    var isNew = false
    /// Nil: no button that sends.
    var sender: (any ChatMessageSending)?
    @Environment(\.rafuDensity) private var density
    @Environment(\.rafuSidebar) private var options
    @Environment(\.openURL) private var openURL

    /// Each row can have a link, also a message of the user or of another agent.
    var body: some View {
        content.environment(
            \.openURL,
            OpenURLAction { url in
                MainActor.assumeIsolated {
                    if !openPicture(url), !openFile(url) { openURL(url) }
                    return .handled
                }
            })
    }

    @ViewBuilder private var content: some View {
        switch row.content {
        case .user(let text, let attachments, let author):
            ChatUserRow(
                text: text, attachments: attachments, quotes: row.quotes, author: author,
                agents: agents, date: row.date, delivery: nil, program: agent.cli.displayName
            )
            .padding(.top, density.chatGap(RafuMetrics.space5))
        case .pending(let text, let attachments, let author, let delivery):
            ChatUserRow(
                text: text, attachments: attachments, quotes: row.quotes, author: author,
                agents: agents, date: row.date, delivery: delivery, program: agent.cli.displayName,
                openTerminal: { panel.item = .terminal(agent.id) },
                putBack: { model.takeBack(row, of: agent.id) }
            )
            .padding(.top, density.chatGap(RafuMetrics.space5))
        case .reply(let text, let isMarkdown):
            Group {
                if row.parts.isEmpty || options.replyViews == .off && row.files == nil {
                    ChatReplyRow(text: text, isMarkdown: isMarkdown, name: agent.name)
                } else {
                    views
                }
            }
            .environment(\.chatReplyQuoting, quoting)
            .padding(.top, density.chatGap(RafuMetrics.space4))
        case .thinking(let text):
            ChatThinkingRow(text: text, isOpen: isOpen, toggle: toggle)
                .padding(
                    .top, density.chatGap(row.isInGroup ? RafuMetrics.space1 : RafuMetrics.space4))
        case .activity(let stepCount, let isClosed):
            ChatActivityHeader(stepCount: stepCount, isClosed: isClosed) {
                model.setGroup(row.id, isOpen: isClosed)
            }
            .padding(.top, density.chatGap(RafuMetrics.space4))
        case .step(let step, let result):
            ChatStepRow(step: step, result: result, isOpen: isOpen, toggle: toggle)
                .padding(
                    .top, density.chatGap(row.isInGroup ? RafuMetrics.space1 : RafuMetrics.space4))
        case .subagent(let subagent):
            ChatSubagentRow(row: row, subagent: subagent, agent: agent, model: model)
        case .backgroundTask(let task):
            ChatBackgroundTaskRow(row: row, task: task, model: model)
        case .sharedFiles(let shared):
            ChatSharedFilesRow(source: files(shared), droppedCount: shared.droppedCount)
                .padding(.top, density.chatGap(RafuMetrics.space4))
        case .subagentGroup:
            ChatSubagentGroupHeader(row: row, model: model)
        case .tasks(let tasks, let doneCount):
            ChatTasksRow(tasks: tasks, doneCount: doneCount, isOpen: isOpen, toggle: toggle)
                .padding(.top, density.chatGap(RafuMetrics.space4))
        case .peer(let message):
            ChatPeerRow(
                message: message, date: row.date,
                peer: ChatRouting.peer(of: message, in: agents), agent: agent, model: model,
                panel: panel
            )
            .padding(.top, density.chatGap(RafuMetrics.space4))
        case .boardChange(let change):
            ChatFrameResultRow(change: change, agent: agent, board: board, panel: panel)
                .padding(.top, density.chatGap(RafuMetrics.space4))
        case .separator(let title, let detail):
            ChatSeparatorRow(title: title, detail: detail, isOpen: isOpen, toggle: toggle)
                .padding(.vertical, density.chatGap(RafuMetrics.space4))
        case .notice(let text):
            ChatNoticeRow(text: text)
                .padding(.top, density.chatGap(RafuMetrics.space4))
        }
    }

    private var views: some View {
        ChatReplyPartsView(
            parts: row.parts, views: options.replyViews, agentName: agent.name, program: agent.cli,
            choice: { turn.choice($0, in: row.id, draft: model.answer) },
            isWriting: agent.status?.isInTurn == true && turn.unfinished.contains(row.id),
            isNew: isNew,
            openLink: { openURL($0) },
            openFile: { preview(ChatFileLink(row: $0)) },
            choose: { answer, question in
                actions.answer {
                    () throws(ChatAnswerDraftError) in
                    try model.putAnswer(answer, to: question, in: row.id, of: agent.id)
                }
            },
            rich: rich, files: row.files.map { files($0.shared) },
            blocks: row.files?.blocks ?? [:], shownAbove: row.shownAbove,
            viewCheck: row.viewCheck, isWritingAgain: isWritingAgain, askToFix: askToFix)
    }

    private var quoting: ChatReplyQuoting {
        ChatReplyQuoting(model: model, spot: ChatReplySpot(card: agent.id, row: row.id))
    }

    /// The agent has the note and its turn goes on, or it gets the note now.
    private var isWritingAgain: Bool {
        guard !row.isFixAsked else { return true }
        guard case .asked? = row.viewCheck else { return false }
        return agent.status?.isInTurn == true
    }

    /// Only for the last reply: the agent corrects a block of its last reply, and a
    /// message of the user after it has other work for the agent.
    private var askToFix: (() -> Void)? {
        guard let note = row.fixNote, let sender, turn.openReply == row.id, !isWritingAgain,
            agent.status?.isInTurn != true
        else { return nil }
        return {
            if let reason = model.askToFix(
                note, agent: agent.id, board: board, session: session, sender: sender)
            {
                actions.show(reason)
            }
        }
    }

    private func files(_ shared: ChatSharedFiles) -> ChatSharedSource {
        ChatSharedSource(
            shared: shared, row: row.id, agent: agent, panel: panel, session: session,
            actions: actions, folder: row.folder,
            answer: { number, name, title in
                actions.answer {
                    () throws(ChatAnswerDraftError) in
                    try model.putAnswer(
                        ChatAnswer(
                            text: ChatAnswerDraft.soundText(number: number, name: name),
                            title: title, source: .sound, card: agent.id))
                }
            })
    }

    /// With Command or Shift, Finder shows a picture, as each other file.
    private func openPicture(_ url: URL) -> Bool {
        files(row.files?.shared ?? ChatSharedFiles(callID: nil, caption: nil, files: []))
            .openPicture(
                url, root: session.rootURL?.path(percentEncoded: false),
                isOutside: ChatFileOpening.isFinderClick)
    }

    private func openFile(_ url: URL) -> Bool {
        guard let link = ChatFileLink(url) else { return false }
        preview(link)
        return true
    }

    /// Shows a file beside the chat. A press on "Show" counts for the conversation of
    /// this row.
    private func preview(_ link: ChatFileLink) {
        files(ChatSharedFiles(callID: nil, caption: nil, files: [])).preview(link)
    }

    /// The place comes from the card of this chat and the session from the file of
    /// the conversation. The reply gives only the name.
    private func rich(_ block: ChatViewBlock, _ source: String, _ look: ChatViewLook, _ part: Int)
        -> ChatRichViewRow?
    {
        guard case .view(let name) = block.content, case .event(let event) = row.id else {
            return nil
        }
        return ChatRichViewRow(
            reference: .init(
                place: .init(board: board.id.rawValue, card: agent.id.rawValue),
                session: event.sessionID, name: name),
            title: block.title, source: source, look: look, agentName: agent.name,
            program: agent.cli, row: row.id, part: part, board: board,
            turn: .init(
                isEarlier: !turn.current.contains(row.id),
                isWorking: agent.status?.isInTurn == true, date: row.date),
            isNew: isNew,
            openLink: { openURL($0) },
            openFile: { preview(ChatFileLink(row: $0)) },
            draft: { draft in
                actions.answer {
                    () throws(ChatAnswerDraftError) in
                    try model.putAnswer(
                        ChatAnswer(
                            text: try draft.text.get(), title: block.title ?? "",
                            source: .view(name), card: agent.id))
                }
            }, isAnswered: turn.answeredViews.contains(name), notify: actions.show)
    }

    private var isOpen: Bool { model.openRows.contains(row.id) }

    private func toggle() { model.toggleRow(row.id) }
}

extension ChatDelivery {
    var symbol: String {
        switch self {
        case .held(.question), .held(.approval): "questionmark.circle"
        case .held: "pause.circle"
        case .waiting: "terminal"
        case .notConfirmed: "questionmark.circle"
        case .notSent: "exclamationmark.triangle"
        }
    }

    /// The words of a message that waits, else the word in the tag. No time, so
    /// that VoiceOver does not say each second.
    func words(program: String) -> String {
        switch self {
        case .held(.starting): "Starting \(program)…"
        case .held(.stopped): "Starting \(program) again…"
        case .held(.question): "\(program) asks something in its terminal."
        case .held(.approval): "Answer \(program) first, then Rafu sends this."
        case .held(.otherLine): "Rafu types another line first, then sends this."
        case .held(.notResumed):
            "Rafu could not resume the last conversation. Select Start New Conversation, and Rafu sends it."
        case .waiting: "Sent to the terminal"
        case .notConfirmed: "Not confirmed"
        case .notSent: "Not sent"
        }
    }

    /// The reason beside the tag.
    var reason: String? {
        if case .notSent(let reason) = self { reason } else { nil }
    }

    var isHeld: Bool {
        if case .held = self { true } else { false }
    }

    /// Rafu or the program works, so the mark moves and the seconds count. In
    /// the other states the message waits for the user.
    var isMoving: Bool {
        switch self {
        case .held(.starting), .held(.stopped), .held(.otherLine): true
        case .held(.question), .held(.approval), .held(.notResumed): false
        case .waiting, .notConfirmed, .notSent: false
        }
    }

    /// Only the terminal can answer. An approval has its own card in the chat.
    var offersTerminal: Bool { self == .held(.question) }

    var tone: ChatStyle.Tone {
        switch self {
        case .held, .notConfirmed: .warning
        case .waiting: .muted
        case .notSent: .error
        }
    }

    func help(program: String) -> String {
        switch self {
        case .held: words(program: program)
        case .waiting: "The message is in the terminal. The agent did not record it yet."
        case .notConfirmed:
            "The agent did not record this message. Look at the terminal before you send it again."
        case .notSent: "Rafu did not type this message."
        }
    }

    /// The user can take the message back and send it again. Rafu never sends one
    /// again by itself.
    var offersPutBack: Bool {
        switch self {
        case .notConfirmed, .notSent: true
        case .held, .waiting: false
        }
    }
}

/// A line that the user or another agent wrote to this agent, also while the
/// session file does not show it. A line of another agent has the mark, the
/// colour and the name of that agent.
private struct ChatUserRow: View {
    let text: String
    let attachments: [ChatAttachmentRef]
    let quotes: [ChatQuote]
    let author: ChatPendingMessage.Author
    let agents: [ChatAgentEntry]
    let date: Date?
    /// Nil when the agent recorded the message.
    let delivery: ChatDelivery?
    /// The name of the agent's program.
    let program: String
    var openTerminal: () -> Void = {}
    /// Puts the message in the composer again.
    var putBack: (() -> Void)?

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTextSizes) private var sizes
    @Environment(\.chatStyle) private var style

    var body: some View {
        let sender = ChatRowAuthor(author, agents: agents)
        // A line of an older Rafu has no numbers.
        let hasTags = !attachments.isEmpty && attachments.allSatisfy { $0.number != nil }
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: RafuMetrics.radiusPanel,
            bottomLeadingRadius: RafuMetrics.radiusPanel, bottomTrailingRadius: 4,
            topTrailingRadius: RafuMetrics.radiusPanel, style: .continuous)
        VStack(alignment: .trailing, spacing: RafuMetrics.space1) {
            VStack(alignment: .trailing, spacing: RafuMetrics.space1) {
                HStack(spacing: 5) {
                    if let cli = sender.cli { ChatAgentMark(cli: cli, size: 12) }
                    Text(sender.label)
                        .fontWeight(.medium)
                        .foregroundStyle(theme.palette.textSecondary)
                    if let date { ChatTime(date: date) }
                }
                .foregroundStyle(theme.palette.textMuted)
                VStack(alignment: .leading, spacing: RafuMetrics.space2) {
                    // A message can have only files.
                    if !text.isEmpty {
                        ChatTaggedText(
                            text: text, tags: tags(hasFiles: hasTags), agents: agents
                        )
                        .font(.rafuReading(14))
                        .lineSpacing(sizes.reading.size(3))
                        .foregroundStyle(theme.palette.textPrimary)
                        .textSelection(.enabled)
                    }
                    if !attachments.isEmpty, !hasTags {
                        ChatAttachmentStrip(attachments: attachments)
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, RafuMetrics.space2)
                .background(shape.fill(fill(sender)))
                .overlay(
                    shape.strokeBorder(border(sender), lineWidth: style.lineWidth)
                        .allowsHitTesting(false)
                )
            }
            .accessibilityElement(children: .combine)
            if hasTags {
                ChatAttachmentThumbs(attachments: attachments).padding(.top, 2)
            }
            if !quotes.isEmpty { ChatSentQuotes(quotes: quotes).padding(.top, 2) }
            if let delivery {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Group {
                        if delivery.isHeld {
                            ChatWaitingLine(delivery: delivery, program: program, since: date)
                        } else {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                ChatTag(
                                    text: delivery.words(program: program),
                                    symbol: delivery.symbol, tone: delivery.tone)
                                if let reason = delivery.reason {
                                    Text(reason)
                                        .foregroundStyle(theme.palette.textSecondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    .help(delivery.help(program: program))
                    if delivery.offersTerminal {
                        Button("Open terminal", systemImage: "terminal", action: openTerminal)
                            .buttonStyle(RafuIconButtonStyle(size: 20, iconSize: 10))
                            .help("Open terminal")
                    }
                    if let putBack, delivery.offersPutBack, author == .user {
                        Button(
                            "Put back in the message field", systemImage: "arrow.uturn.backward",
                            action: putBack
                        )
                        .buttonStyle(RafuIconButtonStyle(size: 20, iconSize: 10))
                        .help("Put back in the message field")
                    }
                }
                .chatFade(on: delivery)
            }
        }
        .onChange(of: delivery) { old, new in
            guard old?.isHeld == true, let new else { return }
            AccessibilityNotification.Announcement(new.words(program: program)).post()
        }
        .font(.rafu(11.5))
        .padding(.leading, 120)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .contain)
    }

    /// The tags of the files and of the quotes in the text.
    private func tags(hasFiles: Bool) -> [NSRange] {
        let files = ChatAttachmentToken.places(in: text, of: hasFiles ? attachments.tokens : [])
        let quotes = ChatQuote.places(in: text, of: Set(quotes.map(\.number)))
        return (files.map(\.range) + quotes.map(\.range)).sorted { $0.location < $1.location }
    }

    private func fill(_ sender: ChatRowAuthor) -> Color {
        guard sender.isAgent else { return style.userBubble }
        return style.fill(style.tint(sender.cli), ChatStyle.bubbleFill)
    }

    private func border(_ sender: ChatRowAuthor) -> Color {
        guard sender.isAgent else { return style.userBubbleBorder }
        return style.tint(sender.cli).opacity(style.isFlat ? 1 : 0.45)
    }
}

/// Who wrote a line, by the name that the agent has now.
struct ChatRowAuthor {
    let label: String
    let isAgent: Bool
    /// Nil for the user, and for an agent that is gone.
    let cli: ConductorCLIID?

    init(_ author: ChatPendingMessage.Author, agents: [ChatAgentEntry]) {
        switch author {
        case .user:
            label = "You"
            isAgent = false
            cli = nil
        case .agent(let card, let name):
            let agent = agents.first { $0.id.rawValue == card }
            label = "From \(ChatAgentText.peerName(name, peer: agent))"
            isAgent = true
            cli = agent?.cli
        }
    }
}

/// The text of a message, with a box behind each tag.
private struct ChatTaggedText: View {
    let text: String
    let tags: [NSRange]
    let agents: [ChatAgentEntry]
    @Environment(\.chatStyle) private var style
    @Environment(\.rafuTypeScale) private var scale
    @Environment(\.rafuTextSizes) private var sizes

    var body: some View {
        if tags.isEmpty {
            plain(text)
        } else {
            styled()
                .textRenderer(ChatTagRenderer(fill: style.tagFill, border: style.tagBorder))
        }
    }

    private func plain(_ text: String) -> Text {
        Text(ChatMentionText.styled(text, agents: agents, color: style.mentionText))
    }

    private func styled() -> Text {
        let source = text as NSString
        let font = RafuFont.rafuReading(12.5, weight: .medium, design: .monospaced)
            .resolved(scale: scale, reading: sizes.reading)
        var result = Text(verbatim: "")
        var end = 0
        for tag in tags {
            let before = source.substring(
                with: NSRange(location: end, length: tag.location - end))
            // The kerning is the room for the sides of the box.
            let start = plain(String(before.dropLast()))
            let edge = plain(String(before.suffix(1))).kerning(ChatTagRenderer.side)
            // With a space that does not break, so a tag stays in one line.
            let words = source.substring(with: tag).dropLast().replacing(" ", with: "\u{A0}")
            let name = Text(verbatim: String(words)).font(font)
                .customAttribute(ChatTagMark())
            let close = Text(verbatim: "]").font(font).kerning(ChatTagRenderer.side + 1)
                .customAttribute(ChatTagMark(isEnd: true))
            result = Text("\(result)\(start)\(edge)\(name)\(close)")
            end = NSMaxRange(tag)
        }
        return Text("\(result)\(plain(source.substring(from: end)))")
    }
}

private nonisolated struct ChatTagMark: TextAttribute {
    /// The last part of a tag.
    var isEnd = false
}

private nonisolated struct ChatTagRenderer: TextRenderer {
    static let side: CGFloat = 2.5
    let fill: Color
    let border: Color

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            var tag: CGRect?
            for run in line {
                guard let mark = run[ChatTagMark.self] else { continue }
                var part = run.typographicBounds.rect
                if mark.isEnd { part.size.width -= Self.side + 1 }
                tag = tag?.union(part) ?? part
                if mark.isEnd, let done = tag {
                    drawBox(done, in: &context)
                    tag = nil
                }
            }
            // A tag that breaks in two lines.
            if let tag { drawBox(tag, in: &context) }
            context.draw(line)
        }
    }

    private func drawBox(_ tag: CGRect, in context: inout GraphicsContext) {
        let shape = Path(
            roundedRect: tag.insetBy(dx: -Self.side, dy: -1), cornerRadius: 5, style: .continuous)
        context.fill(shape, with: .color(fill))
        context.stroke(shape, with: .color(border), lineWidth: 1)
    }
}

enum ChatMentionText {
    /// A longer text is a paste. The look-up would be slow there.
    static let byteLimit = 8_000

    /// The text with the names of agents in bold, and in `color` when that
    /// colour is readable there.
    static func styled(_ text: String, agents: [ChatAgentEntry], color: Color?)
        -> AttributedString
    {
        var styled = AttributedString(text)
        guard text.utf8.count <= byteLimit, text.contains("@") else { return styled }
        for range in ChatRouting.mentions(in: text, agents: agents) {
            guard let part = Range(range, in: styled) else { continue }
            styled[part].inlinePresentationIntent = .stronglyEmphasized
            if let color { styled[part].foregroundColor = color }
        }
        return styled
    }
}

/// The text of a reply, in the chat and above the message field of the board.
struct ChatReplyRow: View {
    let text: String
    let isMarkdown: Bool
    let name: String
    /// On the board a click never takes the keyboard, so no text can be selected.
    /// The size there is the larger one of the interface size and the reading size.
    var isOnBoard = false
    /// The parts of a reply on the board that has a `rafu` block.
    var parts: [ChatReplyPart] = []
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var scale
    @Environment(\.rafuTextSizes) private var sizes

    var body: some View {
        Group {
            if !parts.isEmpty {
                ChatBoardReplyParts(parts: parts)
            } else if isMarkdown {
                ChatReplyText(text: text, isOnBoard: isOnBoard)
            } else {
                let reading = sizes.reading.size(13, body: 13)
                let font = RafuFont.rafuReading(13, body: 13)
                Text(text)
                    .font((isOnBoard && 13 * scale > reading ? .rafu(13) : font).monospaced())
                    .foregroundStyle(theme.palette.textPrimary)
            }
        }
        .modifier(ChatTextSelection(isOn: !isOnBoard))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reply of \(name)")
    }
}

/// The Markdown of a reply, or of the text between two views.
struct ChatReplyText: View {
    let text: String
    var isOnBoard = false
    /// The files of the reply. Nil shows only the names of its pictures.
    var files: ChatSharedSource?
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var scale
    @Environment(\.rafuTextSizes) private var sizes
    @Environment(\.chatSelectableReplies) private var isSelectable

    var body: some View {
        if isSelectable, !isOnBoard {
            ChatReplySelectableText(text: text, files: files)
        } else if isOnBoard {
            let reading = sizes.reading.size(13, body: 13)
            markdown.rafuMarkdownStyling(
                baseSize: max(13 * scale, reading), hasBlockStyles: true)
        } else {
            markdown.rafuMarkdownStyling(followsReadingSize: true)
        }
    }

    /// The link style is the inner one, so that the basic theme of
    /// `rafuMarkdownStyling` does not replace it.
    private var markdown: some View {
        Markdown(text).markdownTextStyle(\.link) {
            ForegroundColor(theme.palette.info)
            UnderlineStyle(.single)
        }
        .markdownImageProvider(ChatReplyImageProvider(files: files, isPressable: !isOnBoard))
        .markdownInlineImageProvider(MeetingNoInlineImageProvider())
    }
}

private struct ChatTextSelection: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        if isOn { content.textSelection(.enabled) } else { content }
    }
}

private struct ChatThinkingRow: View {
    let text: String
    let isOpen: Bool
    let toggle: () -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space1) {
            ChatDisclosureButton(isOpen: isOpen, label: "Thinking", toggle: toggle) {
                Text("Thinking").foregroundStyle(theme.palette.textMuted)
            }
            if isOpen {
                Text(text)
                    .lineSpacing(3)
                    .foregroundStyle(theme.palette.textSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, RafuMetrics.space3)
                    .overlay(alignment: .leading) {
                        theme.palette.borderSubtle.frame(width: 2)
                    }
                    .padding(.leading, 5)
            }
        }
        .font(.rafu(12.5))
    }
}

private struct ChatTasksRow: View {
    let tasks: [ChatTask]
    let doneCount: Int
    let isOpen: Bool
    let toggle: () -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let title = "\(doneCount) of \(tasks.count) tasks done"
        VStack(alignment: .leading, spacing: 6) {
            ChatDisclosureButton(isOpen: isOpen, label: title, toggle: toggle) {
                Text(title).foregroundStyle(theme.palette.textSecondary)
            }
            if isOpen {
                // The list has no ids, and one list never changes: a new list is a new event.
                ForEach(tasks.indices, id: \.self) { index in
                    ChatTaskLine(task: tasks[index])
                }
                .padding(.leading, ChatDisclosureMetrics.indent)
            }
        }
        .font(.rafu(12.5))
    }
}

private struct ChatTaskLine: View {
    let task: ChatTask
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Label(task.title, systemImage: symbol)
            .foregroundStyle(
                task.state == .completed ? theme.palette.textMuted : theme.palette.textPrimary
            )
            .accessibilityLabel("\(task.title), \(word)")
    }

    private var symbol: String {
        switch task.state {
        case .pending: "circle"
        case .inProgress: "circle.lefthalf.filled"
        case .completed: "checkmark.circle"
        case .other: "questionmark.circle"
        }
    }

    private var word: String {
        switch task.state {
        case .pending: "not started"
        case .inProgress: "in progress"
        case .completed: "done"
        case .other: "state not known"
        }
    }
}

/// A line across the column, for a change of the session.
private struct ChatSeparatorRow: View {
    let title: String
    /// The text that the agent keeps in the place of the older conversation.
    let detail: String?
    let isOpen: Bool
    let toggle: () -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            HStack(spacing: RafuMetrics.space3) {
                line
                if let detail, !detail.isEmpty {
                    ChatDisclosureButton(isOpen: isOpen, label: title, toggle: toggle) {
                        Text(title)
                    }
                    .fixedSize()
                    .help(isOpen ? "Hide the summary" : "Show the summary")
                } else {
                    Text(title).fixedSize()
                }
                line
            }
            if isOpen, let detail {
                Text(detail)
                    .foregroundStyle(theme.palette.textSecondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.rafu(12))
        .foregroundStyle(theme.palette.textMuted)
    }

    private var line: some View {
        theme.palette.borderSubtle
            .frame(maxWidth: .infinity)
            .frame(height: RafuMetrics.hairline)
            .accessibilityHidden(true)
    }
}

private struct ChatNoticeRow: View {
    let text: String
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Label(text, systemImage: "info.circle")
            .font(.rafu(12.5))
            .foregroundStyle(theme.palette.textSecondary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ChatTime: View {
    let date: Date

    var body: some View {
        Text(date, format: .dateTime.hour().minute()).monospacedDigit().rafuKeepsWidth()
    }
}
