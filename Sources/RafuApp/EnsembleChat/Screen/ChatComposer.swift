import AppKit
import RafuCore
import SwiftUI

/// The message field. Return sends; Shift-Return makes a new line. The line
/// above the field always says which agent gets the text.
struct ChatComposer: View {
    let agents: [ChatAgentEntry]
    @Bindable var model: ChatScreenModel
    let board: CanvasBoardState
    let session: WorkspaceSession
    let sender: (any ChatMessageSending)?

    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    @FocusState private var isFocused: Bool
    /// The marked row of the `@` list.
    @State private var markedIndex = 0

    var body: some View {
        let route = model.route(in: agents)
        let suggestions = model.suggestions(in: agents)
        VStack(alignment: .leading, spacing: 6) {
            if !suggestions.isEmpty {
                ChatMentionList(
                    agents: suggestions, markedID: marked(in: suggestions)?.id, accept: accept)
            }
            ChatRouteLine(
                route: route, openCardID: model.openAgent(in: agents)?.id,
                numbers: ChatAgentText.programNumbers(agents)
            ) {
                model.choose($0)
                isFocused = true
            }
            field(suggestions: suggestions)
            HStack(spacing: RafuMetrics.space2) {
                if let target = route.target, ChatAgentSettingsActions.hasMenu(target.cli) {
                    ChatModelMenu(
                        agent: target, settings: model.conversations[target.id]?.settings,
                        board: board, session: session)
                }
                Spacer(minLength: 0)
                ChatSendButton(isEnabled: canSend(route), target: route.target?.name, action: send)
            }
        }
        .padding(.horizontal, RafuMetrics.space3)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                .fill(theme.palette.elevatedBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                .strokeBorder(border, lineWidth: style.lineWidth)
                .allowsHitTesting(false)
        )
        if let target = route.target {
            ChatModelNoticeLine(
                agent: target, settings: model.conversations[target.id]?.settings)
        }
        ChatSendResultLine(agents: agents, model: model, board: board, session: session)
            .onChange(of: refusedAgent?.runState) { old, new in
                // The agent started or stopped, so the reason is old.
                if let old, let new, old != new { model.clearRefusal() }
            }
    }

    /// In focus: from the accent to the colour of the open agent.
    private var border: AnyShapeStyle {
        guard isFocused else { return AnyShapeStyle(theme.palette.borderSubtle) }
        return AnyShapeStyle(
            style.line(theme.palette.accent, style.tint(model.openAgent(in: agents)?.cli)))
    }

    private var refusedAgent: ChatAgentEntry? {
        agents.first { $0.id == model.refusedCardID }
    }

    private func field(suggestions: [ChatAgentEntry]) -> some View {
        TextField(
            "Message", text: $model.draft,
            prompt: Text("Write a message. Use @ to name an agent.")
                .foregroundStyle(theme.palette.textMuted),
            axis: .vertical
        )
        .textFieldStyle(.plain)
        .font(.system(size: 14))
        .lineLimit(1...8)
        .focused($isFocused)
        .onSubmit {
            if let agent = marked(in: suggestions) { accept(agent) } else { send() }
        }
        .onKeyPress(.return, phases: .down) { press in
            guard press.modifiers.contains(.shift) else { return .ignored }
            insertLineBreak()
            return .handled
        }
        .onKeyPress(.downArrow) { move(by: 1, in: suggestions) }
        .onKeyPress(.upArrow) { move(by: -1, in: suggestions) }
        .onKeyPress(.tab) {
            guard let agent = marked(in: suggestions) else { return .ignored }
            accept(agent)
            return .handled
        }
        .onKeyPress(.escape) {
            guard !suggestions.isEmpty else { return .ignored }
            model.dismissSuggestions()
            return .handled
        }
        .onChange(of: suggestions.map(\.id)) { markedIndex = 0 }
        .accessibilityLabel("Message")
    }

    /// Puts the line break at the insertion point. The field editor does this
    /// for Option-Return by itself.
    private func insertLineBreak() {
        let isDone = NSApplication.shared.sendAction(
            #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
        if !isDone { model.draft += "\n" }
    }

    private func marked(in suggestions: [ChatAgentEntry]) -> ChatAgentEntry? {
        suggestions.indices.contains(markedIndex) ? suggestions[markedIndex] : suggestions.first
    }

    private func move(by offset: Int, in suggestions: [ChatAgentEntry]) -> KeyPress.Result {
        guard !suggestions.isEmpty else { return .ignored }
        markedIndex = (markedIndex + offset + suggestions.count) % suggestions.count
        return .handled
    }

    private func accept(_ agent: ChatAgentEntry) {
        model.accept(agent)
        isFocused = true
    }

    private func canSend(_ route: ChatRoute) -> Bool {
        route.target != nil && !model.isDraftEmpty
    }

    private func send() {
        model.send(agents: agents, board: board, session: session, sender: sender)
    }
}

/// "To Claude", or the choice when more than one agent has the name.
private struct ChatRouteLine: View {
    let route: ChatRoute
    let openCardID: CanvasCardID?
    /// The same numbers as in the agent rail.
    let numbers: [CanvasCardID: Int]
    let choose: (CanvasCardID) -> Void
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        HStack(spacing: 6) {
            switch route {
            case .none:
                Text("No agent")
            case .openAgent(let agent):
                target(agent)
            case .direct(let agent):
                target(agent)
                if agent.id != openCardID {
                    Text("Only \(agent.name) gets this message.").lineLimit(1)
                }
            case .ambiguous(let agents):
                Text("More than one agent has this name. Send to").lineLimit(1)
                ForEach(agents) { agent in
                    Button(choiceTitle(agent)) { choose(agent.id) }
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                        .help(ChatAgentText.subtitle(agent))
                }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(theme.palette.textMuted)
        .accessibilityElement(children: .contain)
    }

    private func target(_ agent: ChatAgentEntry) -> some View {
        HStack(spacing: 6) {
            Text("To")
            HStack(spacing: 5) {
                ChatAgentMark(cli: agent.cli, size: 13)
                Text(agent.name)
                    .fontWeight(.medium)
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(1)
            }
            .padding(.leading, 6)
            .padding(.trailing, 8)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .circular).fill(
                    style.fill(style.tint(agent.cli), ChatStyle.markFill))
            )
            .overlay(
                Capsule(style: .circular).strokeBorder(
                    style.tint(agent.cli).opacity(style.isFlat ? 1 : 0.35)))
        }
        .accessibilityElement(children: .combine)
    }

    /// Equal names get the program or a number, so that the choice is clear.
    private func choiceTitle(_ agent: ChatAgentEntry) -> String {
        if let number = numbers[agent.id] {
            return "\(agent.name) (\(agent.cli.displayName) \(number))"
        }
        return "\(agent.name) (\(agent.cli.displayName))"
    }
}

/// The agents that match the text after `@`.
private struct ChatMentionList: View {
    let agents: [ChatAgentEntry]
    let markedID: CanvasCardID?
    let accept: (ChatAgentEntry) -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(agents) { agent in
                Button {
                    accept(agent)
                } label: {
                    HStack(spacing: RafuMetrics.space2) {
                        ChatAgentMark(cli: agent.cli, size: 14)
                        Text(agent.name).foregroundStyle(theme.palette.textPrimary)
                        Text(ChatAgentText.subtitle(agent))
                            .foregroundStyle(theme.palette.textMuted)
                        Spacer(minLength: 0)
                    }
                    .lineLimit(1)
                    .padding(.horizontal, RafuMetrics.space2)
                    .frame(height: RafuMetrics.rowHeight)
                    .background(
                        RoundedRectangle(
                            cornerRadius: RafuMetrics.radiusDenseCard, style: .continuous
                        )
                        .fill(agent.id == markedID ? theme.palette.selection : .clear)
                    )
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(agent.id == markedID ? .isSelected : [])
            }
        }
        .font(.system(size: 12.5))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agents to name")
    }
}

private struct ChatSendButton: View {
    let isEnabled: Bool
    /// Nil when the name is ambiguous or there is no agent.
    let target: String?
    let action: () -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(isEnabled ? theme.palette.onAccent : theme.palette.textMuted)
                .frame(width: 26, height: 26)
                .background(
                    Circle().fill(isEnabled ? theme.palette.accent : theme.palette.chipBackground)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .help(target.map { "Send to \($0) (Return)" } ?? "Choose the agent first")
        .accessibilityLabel("Send")
    }
}

/// Why a message was not sent, or where it went.
private struct ChatSendResultLine: View {
    let agents: [ChatAgentEntry]
    let model: ChatScreenModel
    let board: CanvasBoardState
    let session: WorkspaceSession
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        if let refusal = model.refusal {
            HStack(spacing: RafuMetrics.space2) {
                ChatTag(text: "Not sent", symbol: "exclamationmark.triangle", tone: .error)
                Text(refusal)
                    .fixedSize(horizontal: false, vertical: true)
                if let agent = agents.first(where: { $0.id == model.refusedCardID }),
                    ChatAgentActions.offersStart(agent)
                {
                    Button("Start") {
                        ChatAgentActions.start(agent, on: board, session: session)
                    }
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .disabled(!ChatAgentActions.canStart(agent))
                    .help(ChatAgentActions.startHelp(agent, on: board))
                    .accessibilityLabel("Start \(agent.name)")
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(theme.palette.textPrimary)
        } else if let agent = agents.first(where: {
            $0.id == model.startedCardID || $0.id == model.sentElsewhere
        }) {
            HStack(spacing: RafuMetrics.space2) {
                if agent.id == model.startedCardID {
                    Text(
                        "\(agent.name) did not run. Rafu starts it. \(ChatAgentActions.startEffect(agent, on: board))"
                    )
                } else {
                    Text("Sent to \(agent.name). The answer is in that chat.")
                }
                if agent.id == model.sentElsewhere {
                    Button("Open") { model.open(agent.id) }
                        .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                        .help("Open the chat with \(agent.name)")
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(theme.palette.textSecondary)
        }
    }
}
