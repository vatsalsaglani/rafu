import RafuCore
import SwiftUI

/// Who the conversation is with, and the buttons for the panel.
struct ChatAgentHeader: View {
    let agent: ChatAgentEntry
    /// The model and effort. Nil when they are not known.
    let settings: String?
    var speed: CodexSpeed?
    let usage: String?
    let usageHelp: String?
    let workingSubagents: Int
    let panel: ChatPanelSelection
    let board: CanvasBoardState
    let session: WorkspaceSession

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var typeScale
    @Environment(\.chatStyle) private var style

    var body: some View {
        HStack(alignment: .center, spacing: RafuMetrics.space3) {
            ChatAgentMark(cli: agent.cli, size: 20)
                .rafuFrame(width: 38, height: 38)
                .background(Circle().fill(style.fill(style.tint(agent.cli), ChatStyle.markFill)))
                .overlay(
                    Circle().strokeBorder(
                        style.tint(agent.cli).opacity(style.isFlat ? 1 : 0.45),
                        lineWidth: style.lineWidth))
            VStack(alignment: .leading, spacing: 2) {
                if typeScale > 1 {
                    // Larger text needs more room than a narrow chat has.
                    ViewThatFits(in: .horizontal) {
                        titleLine
                        VStack(alignment: .leading, spacing: 2) {
                            name
                            tags
                        }
                    }
                } else {
                    titleLine
                }
                subtitle
                    .font(.rafu(12))
                    .foregroundStyle(theme.palette.textMuted)
                    .rafuLineLimit(1)
                if let usage {
                    Text(usage)
                        .font(.rafu(12))
                        .foregroundStyle(theme.palette.textMuted)
                        .lineLimit(1)
                        .help(usageHelp ?? usage)
                        .accessibilityLabel(
                            [usage, usageHelp].compactMap(\.self).joined(separator: ". "))
                }
            }
            Spacer(minLength: RafuMetrics.space2)
            ChatAgentButtons(agent: agent, board: board, session: session)
            ChatPanelButtons(agent: agent, panel: panel, board: board)
        }
        // The messages must not take the second line of a larger subtitle.
        .rafuKeepsHeight()
        .chatColumnWidth()
        .padding(.top, RafuMetrics.space4)
        .padding(.bottom, RafuMetrics.space2)
    }

    private var titleLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: RafuMetrics.space3) {
            name
            tags
        }
    }

    private var name: some View {
        Text(agent.name)
            .font(.rafu(22, design: .serif))
            .foregroundStyle(theme.palette.textPrimary)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var tags: some View {
        ChatAgentState(agent: agent)
        if workingSubagents > 0 { ChatSubagentCountTag(count: workingSubagents) }
    }

    @ViewBuilder
    private var subtitle: some View {
        if let speed, speed != .normal {
            let parts = ChatAgentText.subtitleParts(agent, settings: settings)
            HStack(spacing: 6) {
                Text(parts.0)
                ChatTag(text: speed.displayName, symbol: "bolt.fill")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(speed.displayName) speed")
                    .help("Codex runs at \(speed.displayName) speed")
                if let starter = parts.1 { Text(starter) }
            }
        } else {
            Text(ChatAgentText.subtitle(agent, settings: settings))
        }
    }
}

private struct ChatSubagentCountTag: View {
    let count: Int

    var body: some View {
        let words = ChatAgentText.workingSubagents(count)
        ChatTag(text: "\(count)", symbol: "person.2")
            .help(words)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(words)
    }
}

/// The state as a glyph and a word.
private struct ChatAgentState: View {
    let agent: ChatAgentEntry
    @Environment(\.chatStyle) private var style

    var body: some View {
        let mark = style.statusMark(agent.status)
        if let word = ChatAgentText.state(agent) {
            HStack(spacing: 5) {
                if let status = agent.status {
                    AgentActivityGlyph(status: status, tint: mark)
                } else if agent.isStarting {
                    Image(systemName: "circle.dotted").foregroundStyle(mark)
                }
                Text(word)
            }
            .font(.rafu(12, weight: .medium))
            .foregroundStyle(style.statusText(agent.status))
            .padding(.horizontal, RafuMetrics.space2)
            .padding(.vertical, 2)
            .background(Capsule(style: .circular).fill(style.fill(mark, ChatStyle.markFill)))
            .overlay(
                Capsule(style: .circular).strokeBorder(
                    mark.opacity(style.isFlat ? 1 : 0.4), lineWidth: style.lineWidth)
            )
            .fixedSize()
            .chatFade(on: word)
        }
    }
}

/// Start or stop the agent, and remove it.
private struct ChatAgentButtons: View {
    let agent: ChatAgentEntry
    let board: CanvasBoardState
    let session: WorkspaceSession

    var body: some View {
        HStack(spacing: RafuMetrics.space1) {
            if ChatAgentActions.offersStart(agent) {
                button("Start \(agent.name)", symbol: "play.fill") {
                    ChatAgentActions.start(agent, on: board, session: session)
                }
                .disabled(!ChatAgentActions.canStart(agent))
                .help(ChatAgentActions.startHelp(agent, on: board))
            } else if agent.runState == .running {
                button("Stop \(agent.name)", symbol: "stop.fill") {
                    ChatAgentActions.stop(agent, on: board, session: session)
                }
                .help("Stop \(agent.name). Its card stays on the board.")
            }
            if showsNewConversation {
                ChatNewConversationButton(agent: agent, board: board, session: session)
                    .buttonStyle(RafuIconButtonStyle(size: 28, iconSize: 13))
                    .accessibilityLabel(ChatAgentActions.newConversationTitle)
            }
            button("Remove \(agent.name)", symbol: "rectangle.badge.minus") {
                ChatAgentActions.requestRemoval(agent, on: board, session: session)
            }
            .help("Remove \(agent.name) from the Ensemble…")
        }
    }

    /// Only when it is not the same as Start.
    private var showsNewConversation: Bool {
        ChatAgentActions.canStartNew(agent, on: board, session: session)
            && (ChatAgentActions.resumesLast(agent, on: board) || agent.runState == .running)
    }

    private func button(_ title: String, symbol: String, action: @escaping () -> Void) -> some View
    {
        Button(title, systemImage: symbol, action: action)
            .buttonStyle(RafuIconButtonStyle(size: 28, iconSize: 13))
            .accessibilityLabel(title)
    }
}

private struct ChatPanelButtons: View {
    let agent: ChatAgentEntry
    let panel: ChatPanelSelection
    let board: CanvasBoardState

    var body: some View {
        HStack(spacing: RafuMetrics.space1) {
            button("Terminal of \(agent.name)", symbol: "terminal", item: .terminal(agent.id))
            button("Messages between agents", symbol: "arrow.left.arrow.right", item: .links)
            if let card = ChatPanelCards.newest(in: panel.cardsWithTab(board.cards)) {
                button("Cards of this Ensemble", symbol: "square.on.square", item: .card(card))
            }
        }
    }

    private func button(_ title: String, symbol: String, item: ChatPanelItem) -> some View {
        let isShown = panel.item.map { ChatPanelCards.isSameKind($0, item) } ?? false
        return Button(title, systemImage: symbol) {
            panel.item = isShown ? nil : item
        }
        .buttonStyle(RafuIconButtonStyle(isActive: isShown, size: 28, iconSize: 13))
        .help(isShown ? "Close the panel" : title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }
}

nonisolated enum ChatPanelCards {
    /// The card that the Cards button opens. The panel has the list of the others.
    static func newest(in cards: [CanvasCard]) -> CanvasCardID? {
        cards.last { card in
            switch card.content {
            case .file, .image, .note, .web, .mermaid, .generatedView: true
            case .terminal, .shape, .stroke, .text, .frame, .serviceIcon: false
            }
        }?.id
    }

    /// The Cards button stands for each card. The Terminal button stands for
    /// the open agent only.
    static func isSameKind(_ shown: ChatPanelItem, _ item: ChatPanelItem) -> Bool {
        if case .card = shown, case .card = item { return true }
        return shown == item
    }
}
