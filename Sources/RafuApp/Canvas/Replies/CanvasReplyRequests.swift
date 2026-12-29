import RafuCore
import SwiftUI

/// The question of an agent, with its answer in view. The words, the buttons and
/// the store are those of the card and of Chat; a request that needs more room
/// than a slip has only "Show the card". No key answers it.
struct CanvasReplyQuestion: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var scale
    let group: CanvasReplyGroup
    let agent: CanvasReplyAgent?
    /// The questions of the stack in their order. A change of it can move a button
    /// below the pointer.
    let keys: [UUID]
    let width: CGFloat
    let mode: CanvasReplyMode
    let motion: CanvasBoardMotion
    let store: CanvasReplyStore

    @State private var clickGuard = ApprovalClickGuard()
    @State private var problem: String?

    /// Only the request that the rules show.
    private var request: CanvasAgentRequest? {
        agent?.controllerID.flatMap(store.requests.current(for:)).flatMap {
            $0.key == group.request?.key ? $0 : nil
        }
    }

    /// The columns beside the name, the buttons and the icons.
    static func columns(width: Double, scale: Double) -> Int {
        max(0, Int((width - 330 * scale) / (6.9 * scale)))
    }

    var body: some View {
        let tint = CanvasReplyTint.of(theme, agent: nil, edge: .question, mode: mode)
        let radius = CanvasReplyLayout.radius(mode, isOpen: false)
        let request = request
        let isNotice =
            request.map(CompanionNoticeActions.handles) ?? (group.request?.isMessageNotice == true)
        let content = request.flatMap { request in
            CanvasApprovalStripContent.resolve(
                request: request,
                decision: agent?.controllerID.flatMap {
                    store.requests.decision(for: $0, key: request.key)
                }, asks: true, columns: Self.columns(width: width, scale: scale))
        }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                CanvasReplyAlertIcon(color: CanvasCardPalette.of(theme).attention)
                Text(title(isNotice: isNotice)).font(.rafu(12, weight: .semibold))
                    .foregroundStyle(tint.text.color)
                    .lineLimit(1)
                    .layoutPriority(1)
                if isNotice, request != nil {
                    Spacer(minLength: 0)
                } else if let content {
                    CanvasApprovalStripText(content: content, folder: tint.smallText.color)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    line(group.request?.title ?? "", tint)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !isNotice, let content, let request { buttons(content, request) }
                if request == nil, !isNotice {
                    Label("Answered", systemImage: "checkmark").font(.rafu(11))
                        .foregroundStyle(tint.smallText.color)
                        .padding(.trailing, 4)
                }
                if request != nil {
                    CanvasReplyRequestIcons(id: group.id, isQuestion: true, store: store)
                }
            }
            .padding(.vertical, 4)
            .rafuFrame(minHeight: CanvasReplyLayout.rowHeight)
            if isNotice, let request, let controllerID = agent?.controllerID {
                VStack(alignment: .leading, spacing: 8) {
                    // Whole: it tells what each button does.
                    line(request.text ?? group.request?.title ?? "", tint)
                    CompanionNoticeActions(
                        controllerID: controllerID, request: request,
                        allowsClick: { clickGuard.allowsClick },
                        openTerminal: { store.perform(.showCard(group.id)) }
                    )
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .environment(\.companionNoticeInk, tint.text.color)
                }
                .padding(.leading, 2)
                .padding(.trailing, 6)
                .padding(.bottom, 10)
            }
            if let problem {
                line(problem, tint).padding(.bottom, 8)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .background {
            CanvasReplySurface(
                tint: tint, edge: .question, mode: mode, radius: radius, motion: motion)
        }
        .contentShape(.rect(cornerRadius: radius))
        .onHover { store.pointer(isOn: $0, group.id) }
        .onDisappear { store.pointer(isOn: false, group.id) }
        .onChange(of: keys, initial: true) { _, keys in clickGuard.noteRows(keys) }
        .onChange(of: group.request?.key) { problem = nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title(isNotice: isNotice))
    }

    private func title(isNotice: Bool) -> String {
        let name = agent?.shownName ?? "The agent"
        return isNotice ? name : "\(name) asks"
    }

    private func line(_ text: String, _ tint: CanvasReplyTint) -> some View {
        Text(text).font(.rafu(12))
            .foregroundStyle(request == nil ? tint.smallText.color : tint.text.color)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func buttons(_ content: CanvasApprovalStripContent, _ request: CanvasAgentRequest)
        -> some View
    {
        HStack(spacing: 6) {
            switch content {
            case .answer(_, _, let actions):
                CanvasApprovalAnswerButtons(actions: actions) { choose($0, request) }
            case .review, .terminal:
                CanvasApprovalButton(
                    "Show the card", isMain: true, help: "Show the card, and answer there"
                ) { store.perform(.showCard(group.id)) }
            case .sending: EmptyView()
            }
        }
        .fixedSize()
    }

    private func choose(_ decision: CanvasAgentRequestDecision, _ request: CanvasAgentRequest) {
        guard clickGuard.allowsClick, let controllerID = agent?.controllerID else { return }
        problem = CanvasApprovalStrip.choose(
            decision, request, controllerID: controllerID, store: store.requests)
    }
}

/// A message of the user that Rafu did not type, with the reason.
struct CanvasReplyProblemObject: View {
    @Environment(\.rafuTheme) private var theme
    let group: CanvasReplyGroup
    let agent: CanvasReplyAgent?
    let mode: CanvasReplyMode
    let motion: CanvasBoardMotion
    let store: CanvasReplyStore

    var body: some View {
        let tint = CanvasReplyTint.of(theme, agent: nil, edge: .problem, mode: mode)
        let radius = CanvasReplyLayout.radius(mode, isOpen: true)
        let title = "Not delivered to \(agent?.shownName ?? "the agent")"
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                CanvasReplyAlertIcon(color: CanvasCardPalette.of(theme).state(.failed))
                Text(title).font(.rafu(12, weight: .semibold))
                    .foregroundStyle(tint.text.color)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(group.problem?.time ?? "").font(.rafu(11)).monospacedDigit()
                    .foregroundStyle(tint.smallText.color)
                    .fixedSize()
                CanvasReplyRequestIcons(id: group.id, isQuestion: false, store: store)
            }
            .rafuFrame(minHeight: CanvasReplyLayout.rowHeight)
            Text(group.problem?.reason ?? "").font(.rafu(13))
                .foregroundStyle(tint.text.color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 2, leading: 2, bottom: 6, trailing: 6))
            Button {
                store.perform(.showCard(group.id))
            } label: {
                Label("Show terminal", systemImage: "terminal")
            }
            .buttonStyle(RafuSecondaryButtonStyle(compact: true))
            .help("Move the board to the terminal of \(agent?.shownName ?? "the agent")")
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 6)
            .padding(.bottom, 10)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .background {
            CanvasReplySurface(
                tint: tint, edge: .problem, mode: mode, radius: radius, motion: motion)
        }
        .contentShape(.rect(cornerRadius: radius))
        .onHover { store.pointer(isOn: $0, group.id) }
        .onDisappear { store.pointer(isOn: false, group.id) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

private struct CanvasReplyAlertIcon: View {
    let color: Color

    var body: some View {
        Image(systemName: "exclamationmark.circle").font(.rafu(12, weight: .semibold))
            .foregroundStyle(color)
            .rafuFrame(width: 14)
            .accessibilityHidden(true)
    }
}

private struct CanvasReplyRequestIcons: View {
    let id: CanvasReplyGroup.ID
    let isQuestion: Bool
    let store: CanvasReplyStore

    var body: some View {
        HStack(spacing: 0) {
            RafuIconButton(
                "Show the card", icon: "scope", tooltip: "Show the card", size: 22, iconSize: 11
            ) { store.perform(.showCard(id)) }
            if isQuestion {
                RafuIconButton(
                    "Open in Chat", icon: "bubble.left", tooltip: "Open in Chat", size: 22,
                    iconSize: 11
                ) { store.perform(.openChat(id)) }
            }
            RafuIconButton(
                isQuestion ? "Later" : "Dismiss", icon: "xmark",
                tooltip: isQuestion ? "Later. The request stays on the card" : "Dismiss", size: 22,
                iconSize: 10
            ) { store.perform(.dismiss(id)) }
        }
        .fixedSize()
    }
}

// MARK: - Messages between agents

/// "2" with the mark of the other agent, below a reply. A click shows the messages.
struct CanvasReplyPeers: View {
    @Environment(\.rafuTheme) private var theme
    let item: CanvasReplyItem
    let agents: [CanvasCardID: CanvasReplyAgent]
    let tint: CanvasReplyTint

    @State private var isOpen = false

    /// The agent of a message. A name counts only when one agent has it.
    static func agent(
        of peer: CanvasReplyPeer, in agents: [CanvasCardID: CanvasReplyAgent]
    ) -> CanvasReplyAgent? {
        if let card = peer.card { return agents[card] }
        let same = agents.values.filter { $0.name == peer.name }
        return same.count == 1 ? same.first : nil
    }

    var body: some View {
        let others = item.peers.reduce(into: [String]()) {
            if !$0.contains($1.name) { $0.append($1.name) }
        }
        let clis = item.peers.compactMap { Self.agent(of: $0, in: agents)?.cli }
            .reduce(into: [ConductorCLIID]()) { if !$0.contains($1) { $0.append($1) } }
        let title =
            "\(item.peerCount) \(item.peerCount == 1 ? "message" : "messages") with "
            + others.formatted(.list(type: .and))
        VStack(alignment: .leading, spacing: 6) {
            Button {
                isOpen.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.left.arrow.right").font(.rafu(9, weight: .semibold))
                    ForEach(clis.prefix(3), id: \.self) { mark($0) }
                    Text("\(item.peerCount)").font(.rafu(11)).monospacedDigit()
                }
                .foregroundStyle(tint.smallText.color)
                .padding(.horizontal, 7)
                .rafuFrame(height: 20)
                .background(Capsule().fill(tint.text.color.opacity(0.08)))
                .contentShape(.capsule)
            }
            .buttonStyle(CanvasReplyRowStyle(radius: 10))
            .help(title)
            .accessibilityLabel(title)
            .accessibilityHint(isOpen ? "Hides the messages" : "Shows the messages")
            if isOpen {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(item.peers.enumerated()), id: \.offset) { _, peer in
                        let other = Self.agent(of: peer, in: agents)
                        CanvasReplyPeerRow(
                            to: other?.cli, isSent: peer.isSent, line: peer.line, tint: tint,
                            label: "\(peer.isSent ? "To" : "From") \(peer.name)")
                    }
                }
                .padding(EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8))
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tint.text.color.opacity(0.06)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func mark(_ cli: ConductorCLIID) -> some View {
        AgentIconView(
            cli: cli, size: 12, tint: CanvasReplyTint.of(theme, agent: cli, mode: .flow).agent.color
        )
    }
}

/// One message between agents: who, and its one line. Below a reply it has only
/// the other agent; in a pair it has both.
struct CanvasReplyPeerRow: View {
    @Environment(\.rafuTheme) private var theme
    var from: ConductorCLIID?
    let to: ConductorCLIID?
    let isSent: Bool
    let line: String
    var time: String?
    let tint: CanvasReplyTint
    /// "Codex to Claude Code", for VoiceOver.
    let label: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            HStack(spacing: 3) {
                if let from { mark(from) }
                Image(systemName: isSent ? "arrow.right" : "arrow.left")
                    .font(.rafu(9, weight: .semibold))
                if let to { mark(to) }
            }
            .foregroundStyle(tint.smallText.color)
            Text(line).font(.rafu(12)).foregroundStyle(tint.text.color)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: time == nil ? nil : .infinity, alignment: .leading)
            if let time {
                Text(time).font(.rafu(10.5)).monospacedDigit()
                    .foregroundStyle(tint.smallText.color)
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label): \(line)")
        .accessibilityValue(time ?? "")
    }

    private func mark(_ cli: ConductorCLIID) -> some View {
        AgentIconView(
            cli: cli, size: 12, tint: CanvasReplyTint.of(theme, agent: cli, mode: .flow).agent.color
        )
    }
}
