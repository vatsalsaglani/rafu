import RafuCore
import SwiftUI

/// The message links of the board: each pair, its state, how many messages
/// wait, and Pause or Resume. It never shows message text.
struct ChatPanelLinksView: View {
    @Environment(\.rafuTheme) private var theme
    let board: CanvasBoardState
    let session: WorkspaceSession
    private let bridge = CanvasLiveBridge.shared

    var body: some View {
        let links = board.connections.filter(\.isMessageLink)
        if links.isEmpty {
            ChatPanelNotice(
                symbol: "arrow.left.arrow.right", title: "No message links",
                message: "Agents that are linked can send messages to each other.")
        } else {
            let states = bridge.linkStates(in: board)
            let names = agentNames
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(
                        ChatPanelText.linkSummary(
                            total: links.count,
                            paused: links.count { (states[$0.id] ?? .paused).kind == .paused })
                    )
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.textSecondary)
                    ForEach(links) { link in
                        row(link, state: states[link.id] ?? .paused, names: names)
                    }
                    if let notice = bridge.notice {
                        Text(notice).font(.system(size: 11))
                            .foregroundStyle(theme.palette.textSecondary)
                            .textSelection(.enabled)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// The names the chat's agent rail shows, else the card titles.
    private var agentNames: [CanvasCardID: String] {
        var names = Dictionary(
            board.cards.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        for agent in EnsembleChatServices.shared.directory?.agents(on: board, session: session)
            ?? []
        {
            names[agent.cardID] = agent.name
        }
        return names
    }

    private func row(
        _ link: CanvasConnection, state: CanvasLinkState, names: [CanvasCardID: String]
    ) -> some View {
        let isPaused = state.kind == .paused
        let pair = "\(names[link.from] ?? "Card") ⇄ \(names[link.to] ?? "Card")"
        let status = [state.badgeText, ChatPanelText.held(heldCount(link))].compactMap(\.self)
            .joined(separator: " · ")
        let action = isPaused ? "Resume" : "Pause"
        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(pair)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(2)
                Text(status)
                    .font(.system(size: 11))
                    .foregroundStyle(
                        state.kind == .live ? theme.palette.success : theme.palette.textSecondary)
                if let reason = state.reason {
                    Text(reason).font(.system(size: 11))
                        .foregroundStyle(theme.palette.textSecondary)
                }
            }
            Spacer(minLength: 8)
            Button {
                if isPaused {
                    bridge.resume(link.id, in: board, cause: .userResume)
                } else {
                    bridge.pause(link.id, in: board, cause: .userPause)
                }
            } label: {
                Image(systemName: isPaused ? "play.fill" : "pause.fill")
            }
            .buttonStyle(RafuIconButtonStyle(size: 24, iconSize: 11))
            .help("\(action) this link")
            .accessibilityLabel("\(action) link \(pair)")
        }
        .padding(10)
        .rafuDeckFill(
            theme.palette.elevatedBackground, .boardCard,
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(theme.palette.borderSubtle, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
    }

    /// The message log knows each pair. Without it, the bridge knows only how
    /// many messages wait for each agent, over all of its links.
    private func heldCount(_ link: CanvasConnection) -> Int {
        let from = controllerID(link.from)
        let to = controllerID(link.to)
        if let log = EnsembleChatServices.shared.peerLog {
            _ = log.revision
            if let from {
                return Self.heldCount(in: log.entries(controllerID: from), with: link.to)
            }
            return to.map { Self.heldCount(in: log.entries(controllerID: $0), with: link.from) }
                ?? 0
        }
        return [from, to].compactMap(\.self).reduce(0) { $0 + bridge.heldMessageCount(for: $1) }
    }

    static func heldCount(in entries: [ChatPeerLogEntry], with peer: CanvasCardID) -> Int {
        entries.count { $0.peerCardID == peer && $0.message.state == .held }
    }

    private func controllerID(_ id: CanvasCardID) -> UUID? {
        guard let card = board.cards.first(where: { $0.id == id }),
            case .terminal(let groupID) = card.content
        else { return nil }
        return session.terminal.terminalGroup(groupID)?.panes.first?.sessionID
    }
}

/// A centred message that fills the panel, so the header stays at the top.
struct ChatPanelNotice<Actions: View>: View {
    @Environment(\.rafuTheme) private var theme
    let symbol: String
    let title: String
    var message: String?
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 26))
                .foregroundStyle(theme.palette.textSecondary)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.palette.textPrimary)
            if let message {
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.palette.textSecondary)
                    .multilineTextAlignment(.center)
            }
            actions
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension ChatPanelNotice where Actions == EmptyView {
    init(symbol: String, title: String, message: String? = nil) {
        self.init(symbol: symbol, title: title, message: message) { EmptyView() }
    }
}
