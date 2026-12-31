import RafuCore
import SwiftUI

/// The conversation of one agent: its header and the column of rows.
struct ChatConversationView: View {
    let agent: ChatAgentEntry
    let agents: [ChatAgentEntry]
    let conversation: (any ChatConversationViewing)?
    let model: ChatScreenModel
    let panel: ChatPanelSelection
    let board: CanvasBoardState
    let session: WorkspaceSession
    var records: ChatStartRecords = .shared
    /// The replies with views that this window read last.
    var replyCache = ChatReadReplyCache()
    /// Nil: no button of a reply sends a message.
    var sender: (any ChatMessageSending)?

    /// Moves on when the time for a start ends, so that the view looks again.
    @State private var now = Date()
    /// Nil until the first events are mapped, so that "no messages" does not
    /// show for a moment.
    @State private var content: ChatConversationContent?
    @State private var viewer = UUID()
    /// The rows that came while the user looks, until their fade is over.
    @State private var arrivals: Set<ChatRow.ID> = []
    @State private var reader = ChatReplyReader()
    @State private var actions = ChatReplyActions()

    private var mapper: ChatRowMapper {
        ChatRowMapper(
            events: conversation?.events ?? [], pending: conversation?.pending ?? [],
            capabilities: conversation?.capabilities,
            program: conversation?.settings?.program ?? agent.program,
            groupChoices: model.groupChoices, revealed: model.reveal?.row,
            sessionUsage: conversation?.sessionUsage)
    }

    /// What the conversation needs to know to read the files of subagents.
    private struct SubagentView: Equatable {
        let conversation: ObjectIdentifier?
        let open: Set<ChatSubagentKey>
    }

    private var subagentView: SubagentView {
        let rows = model.openRows.isEmpty ? [] : content?.rows ?? []
        return SubagentView(
            conversation: conversation.map(ObjectIdentifier.init),
            open: Set(rows.filter { model.openRows.contains($0.id) }.compactMap(\.subagentKey)))
    }

    /// The conversation has no line but the first instruction, which the start
    /// problem shows itself. Rafu typed it, and the agent did not record it.
    private var hasOnlyFirstInstruction: Bool {
        let instruction = records[agent.id]?.instruction
        return (conversation?.pending ?? []).allSatisfy { message in
            guard message.state == .waiting || message.state == .unconfirmed, let instruction
            else { return false }
            return message.text.hasPrefix(instruction)
        }
    }

    /// The conversation can have rows then: they are the ones to continue.
    private var isResumeFailure: Bool {
        records[agent.id]?.isResumeFailure == true
            && !(agent.runState == .running && agent.isAgentSeen)
    }

    /// Why the last start did not work. Nil when the conversation has any other
    /// item: then the agent did start, or a message of the user must show.
    private var startProblem: String? {
        if isResumeFailure { return records[agent.id]?.giveUpReason }
        guard conversation?.events.isEmpty != false, hasOnlyFirstInstruction,
            (conversation?.droppedCount ?? 0) == 0
        else { return nil }
        let health = ChatStartHealth.resolve(
            record: records[agent.id], runState: agent.runState,
            isStarting: records.isStarting(agent.id),
            isAgentSeen: agent.isAgentSeen || agent.program == nil
                || conversation?.capabilities != nil,
            hasPendingLines: board.pendingTerminalLineCount(for: agent.id) > 0, now: now)
        if case .notStarted(let message) = health { return message }
        return nil
    }

    var body: some View {
        let startProblem = startProblem
        VStack(spacing: 0) {
            ChatAgentHeader(
                agent: agent, settings: ChatAgentSettingsText.shown(conversation?.settings, agent),
                speed: ChatAgentSettingsText.current(conversation?.settings, agent)?.speed,
                usage: content?.usage, usageHelp: content?.usageHelp,
                work: conversation?.runningWork ?? AgentBackgroundWork(), panel: panel,
                board: board, session: session)
            if let notice = ChatProblemText.notice(
                problem: visibleProblem(startProblem: startProblem), program: agent.program,
                name: agent.name)
            {
                ChatProblemNotice(notice: notice, agent: agent, panel: panel, session: session)
            }
            if let content {
                if let startProblem {
                    ChatStartProblemView(
                        message: startProblem, instruction: records[agent.id]?.instruction,
                        agent: agent, panel: panel, board: board, session: session)
                }
                if startProblem != nil, !isResumeFailure || content.rows.isEmpty {
                    Spacer(minLength: 0)
                } else if content.rows.isEmpty, conversation?.isCatchingUp == true {
                    Spacer(minLength: 0)
                } else if content.rows.isEmpty {
                    RafuEmptyState(
                        symbol: "bubble.left", message: "No messages with \(agent.name) yet.")
                } else {
                    ChatColumn(
                        rows: content.rows, droppedCount: conversation?.droppedCount ?? 0,
                        eventCount: conversation?.events.count ?? 0,
                        agent: agent, agents: agents, model: model, panel: panel, board: board,
                        work: conversation?.runningWork ?? AgentBackgroundWork(),
                        session: session, actions: actions, turn: content.turn,
                        arrivals: arrivals, sender: sender
                    )
                    .previewPart(.chatRows)
                    .overlay(alignment: .bottom) { ChatReplyNoticeView(actions: actions) }
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: mapper, initial: true) { _, mapper in
            // The blocks are read away from the main actor. A reply with no block
            // waits for nothing.
            let folders = panel.sharedFolders.folders
            reader.read(
                mapper.events, program: mapper.program, cache: replyCache,
                place: { sessionID in
                    ChatReplyPlace(
                        root: session.rootURL?.path(percentEncoded: false),
                        places: session.sharedFilePlaces(
                            allowed: folders,
                            conversation: ChatSharedSource.conversation(sessionID, of: agent)))
                }
            ) { replies in
                let new = mapper.content(replies: replies)
                arrivals = ChatArrivals.ids(from: content?.rows, to: new.rows, now: Date())
                content = new
                panel.checkShared(of: agent.id, in: new.rows)
            }
        }
        .task(id: arrivals) {
            guard !arrivals.isEmpty else { return }
            try? await Task.sleep(for: ChatMotion.arrivalTime)
            if !Task.isCancelled { arrivals = [] }
        }
        .onChange(of: conversation?.unreadCount ?? 0, initial: true) { _, count in
            if count > 0 { conversation?.markRead() }
        }
        .onChange(of: subagentView, initial: true) { _, view in
            conversation?.followSubagents(open: view.open, viewer: viewer)
        }
        .onAppear { conversation?.followSubagents(open: subagentView.open, viewer: viewer) }
        .onDisappear { conversation?.followSubagents(open: nil, viewer: viewer) }
        .task(id: records[agent.id]?.startedAt) {
            now = Date()
            guard let end = records[agent.id]?.startedAt.addingTimeInterval(ChatStartHealth.grace),
                end > now
            else { return }
            try? await Task.sleep(for: .seconds(end.timeIntervalSince(now)))
            guard !Task.isCancelled else { return }
            now = max(Date(), end)
        }
    }

    /// The start problem says the same as "session not found", and more.
    private func visibleProblem(startProblem: String?) -> ChatSourceProblem? {
        let problem = conversation?.problem
        return startProblem != nil && problem == .sessionNotFound ? nil : problem
    }
}

private struct ChatColumn: View {
    let rows: [ChatRow]
    let droppedCount: Int
    let eventCount: Int
    let agent: ChatAgentEntry
    let agents: [ChatAgentEntry]
    let model: ChatScreenModel
    let panel: ChatPanelSelection
    let board: CanvasBoardState
    let work: AgentBackgroundWork
    let session: WorkspaceSession
    let actions: ChatReplyActions
    let turn: ChatReplyTurn
    let arrivals: Set<ChatRow.ID>
    let sender: (any ChatMessageSending)?

    @State private var position = ScrollPosition(edge: .bottom)
    @State private var isAtEnd = true
    @State private var window = ChatRowWindow()
    /// Set while earlier rows come in and get their height.
    @State private var adding: Adding?
    @State private var inView = RafuRowsInView<ChatRow.ID>()
    @Environment(\.rafuTextSizes) private var sizes

    /// A request to show a row, and whether the row is there yet: its group can
    /// open one step later.
    private struct Reveal: Equatable {
        let request: ChatRowReveal
        let isThere: Bool
    }

    /// The part of the scroll position that matters near the top.
    private struct Top: Equatable {
        /// Earlier rows come in before the user is at the first one.
        static let reach: CGFloat = 400
        let offset: CGFloat
        let height: CGFloat
        /// The user reads above the end, or the rows do not fill the page. At the
        /// end, the scroll view would go back to the end when rows come in.
        let canAdd: Bool
    }

    private struct Adding {
        var offset: CGFloat
        var height: CGFloat
        /// Where the view scrolls to, until it is there.
        var target: CGFloat?
    }

    private var reveal: Reveal? {
        model.reveal.map { request in
            Reveal(request: request, isThere: shownRows.contains { $0.id == request.row })
        }
    }

    /// The scroll view keeps the distance to the top when rows come in above, or
    /// goes to the end after a jump. This brings the text back that was in view.
    private func keepPlace(_ old: Adding, _ new: Top) {
        if new.height != old.height {
            let target = (old.target ?? old.offset) + new.height - old.height
            adding = Adding(offset: target, height: new.height, target: target)
            position.scrollTo(y: target)
        } else {
            // Of two calls in one frame, only the first one counts.
            if let target = old.target, abs(target - new.offset) > 0.5 {
                position.scrollTo(y: target)
                adding = Adding(offset: target, height: new.height)
            } else {
                adding = Adding(offset: new.offset, height: new.height)
            }
        }
    }

    private var shownRows: ArraySlice<ChatRow> { rows[window.start(in: rows)...] }

    var body: some View {
        let shownRows = shownRows
        ScrollView {
            // Not a LazyVStack: see `ChatRowWindow`.
            VStack(alignment: .leading, spacing: 0) {
                if droppedCount > 0, shownRows.startIndex == 0 {
                    ChatNewestOnlyLine(count: eventCount)
                }
                ForEach(shownRows) { row in
                    ChatRowView(
                        row: row, agent: agent, agents: agents, model: model, panel: panel,
                        board: board, session: session, actions: actions, turn: turn,
                        isNew: arrivals.contains(row.id), sender: sender
                    )
                    .chatRise(isNew: arrivals.contains(row.id))
                }
                switch agent.status {
                case .working:
                    ChatStatusLine(status: .working, text: "\(agent.name) is working…")
                case .background(let count):
                    ChatStatusLine(
                        status: .background(count),
                        text: ChatRunningWork.turnIsOver(
                            name: agent.name, work: work, count: count))
                default: EmptyView()
                }
            }
            .scrollTargetLayout()
            // Over all rows. It changes no height.
            .overlayPreferenceValue(ChatReplyFloatKey.self) { floats in
                if !floats.isEmpty { ChatReplyFloatLayer(floats: floats, model: model) }
            }
            .chatColumnWidth()
            .padding(.bottom, RafuMetrics.space4)
        }
        .onScrollTargetVisibilityChange(idType: ChatRow.ID.self, threshold: 0.01) {
            inView.ids = Set($0)
        }
        .onChange(of: sizes.reading) {
            // At the end, the scroll anchor keeps the end.
            guard !isAtEnd, let top = rows.first(where: { inView.ids.contains($0.id) }) else {
                return
            }
            position.scrollTo(id: top.id, anchor: .top)
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        // The end stays in view when a row or the part below the column grows.
        .defaultScrollAnchor(isAtEnd ? .bottom : .top, for: .sizeChanges)
        .scrollPosition($position)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.visibleRect.maxY >= geometry.contentSize.height - 40
        } action: { _, isAtEnd in
            self.isAtEnd = isAtEnd
        }
        .onScrollGeometryChange(for: Top.self) {
            [isAdding = adding != nil, isAtEnd] geometry in
            let offset = geometry.visibleRect.minY
            return Top(
                offset: isAdding ? offset : min(offset, Top.reach),
                height: geometry.contentSize.height,
                canAdd: !isAtEnd || geometry.contentSize.height < geometry.containerSize.height)
        } action: { _, new in
            if let adding {
                keepPlace(adding, new)
            } else if new.offset < Top.reach, new.canAdd, window.start(in: rows) > 0 {
                adding = Adding(offset: new.offset, height: new.height)
                window.showEarlier(in: rows)
            }
        }
        .task(id: window) {
            // The height of the rows settles in the first frames.
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { adding = nil }
        }
        .onChange(of: rows.map(\.id), initial: true) {
            window.update(rows: rows, isAtEnd: isAtEnd)
        }
        .onChange(of: model.reveal, initial: true) { _, reveal in
            if let reveal { window.show(reveal.row, in: rows) }
        }
        .onChange(of: reveal) { _, reveal in
            guard let reveal, reveal.isThere else { return }
            position.scrollTo(id: reveal.request.row, anchor: .center)
        }
        .onChange(of: rows.last?.id) { _, last in
            // A message the user sends always shows. Other new rows do not move
            // the text that the user reads.
            var isSentNow = false
            if case .pending = last { isSentNow = true }
            if isAtEnd || isSentNow { position.scrollTo(edge: .bottom) }
        }
        .overlay(alignment: .bottomTrailing) {
            if !isAtEnd {
                ChatGoToNewestButton { position.scrollTo(edge: .bottom) }
                    .padding(RafuMetrics.space3)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Conversation with \(agent.name)")
    }
}

private struct ChatGoToNewestButton: View {
    let action: () -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Button("Go to the newest message", systemImage: "arrow.down", action: action)
            .buttonStyle(RafuIconButtonStyle(size: 28))
            .background(Circle().fill(theme.palette.elevatedBackground))
            .overlay(Circle().strokeBorder(theme.palette.borderSubtle).allowsHitTesting(false))
            .help("Go to the newest message")
    }
}

/// Tells that the memory limit removed older items.
private struct ChatNewestOnlyLine: View {
    let count: Int
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Text("This chat shows the newest \(count) items.")
            .font(.rafu(12))
            .foregroundStyle(theme.palette.textMuted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, RafuMetrics.space3)
    }
}

/// What goes on now, below the last row.
private struct ChatStatusLine: View {
    let status: AgentCardStatus
    let text: String
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        HStack(spacing: RafuMetrics.space2) {
            AgentActivityGlyph(
                status: status, size: status == .working ? 9 : 12, tint: style.statusMark(status))
            Text(text)
        }
        .font(.rafu(12.5))
        .foregroundStyle(theme.palette.textSecondary)
        .padding(.top, RafuMetrics.space3)
        .accessibilityElement(children: .combine)
    }
}
