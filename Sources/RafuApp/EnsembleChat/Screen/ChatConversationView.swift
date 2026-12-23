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

    /// Nil until the first events are mapped, so that "no messages" does not
    /// show for a moment.
    @State private var content: ChatConversationContent?

    private var mapper: ChatRowMapper {
        ChatRowMapper(
            events: conversation?.events ?? [], pending: conversation?.pending ?? [],
            capabilities: conversation?.capabilities, closedGroups: model.closedGroups)
    }

    var body: some View {
        VStack(spacing: 0) {
            ChatAgentHeader(agent: agent, usage: content?.usage, panel: panel, board: board)
            if let notice = ChatProblemText.notice(
                problem: conversation?.problem, program: agent.program, name: agent.name)
            {
                ChatProblemNotice(notice: notice, agent: agent, panel: panel, session: session)
            }
            if let content {
                if content.rows.isEmpty {
                    RafuEmptyState(
                        symbol: "bubble.left", message: "No messages with \(agent.name) yet.")
                } else {
                    ChatColumn(
                        rows: content.rows, droppedCount: conversation?.droppedCount ?? 0,
                        eventCount: conversation?.events.count ?? 0,
                        agent: agent, agents: agents, model: model, panel: panel)
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onChange(of: mapper, initial: true) { _, mapper in content = mapper.content() }
        .onChange(of: conversation?.unreadCount ?? 0, initial: true) { _, count in
            if count > 0 { conversation?.markRead() }
        }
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

    @State private var position = ScrollPosition(edge: .bottom)
    @State private var isAtEnd = true

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if droppedCount > 0 { ChatNewestOnlyLine(count: eventCount) }
                ForEach(rows) { row in
                    ChatRowView(row: row, agent: agent, agents: agents, model: model, panel: panel)
                }
                if agent.status == .working { ChatWorkingLine(name: agent.name) }
            }
            .chatColumnWidth()
            .padding(.bottom, RafuMetrics.space4)
        }
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .scrollPosition($position)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.visibleRect.maxY >= geometry.contentSize.height - 40
        } action: { _, isAtEnd in
            self.isAtEnd = isAtEnd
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
            .font(.system(size: 12))
            .foregroundStyle(theme.palette.textMuted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, RafuMetrics.space3)
    }
}

private struct ChatWorkingLine: View {
    let name: String
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(spacing: RafuMetrics.space2) {
            AgentActivityGlyph(status: .working)
            Text("\(name) is working…")
        }
        .font(.system(size: 12.5))
        .foregroundStyle(theme.palette.textSecondary)
        .padding(.top, RafuMetrics.space3)
        .accessibilityElement(children: .combine)
    }
}
