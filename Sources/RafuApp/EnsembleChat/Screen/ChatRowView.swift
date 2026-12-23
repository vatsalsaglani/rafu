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

    var body: some View {
        switch row.content {
        case .user(let text, let attachments):
            ChatUserRow(text: text, attachments: attachments, date: row.date, delivery: nil)
                .padding(.top, RafuMetrics.space5)
        case .pending(let text, let isLate):
            ChatUserRow(
                text: text, attachments: [], date: row.date,
                delivery: isLate ? .notConfirmed : .waiting
            )
            .padding(.top, RafuMetrics.space5)
        case .reply(let text, let isMarkdown):
            ChatReplyRow(text: text, isMarkdown: isMarkdown, name: agent.name)
                .padding(.top, RafuMetrics.space4)
        case .thinking(let text):
            ChatThinkingRow(text: text, isOpen: isOpen, toggle: toggle)
                .padding(.top, row.isInGroup ? RafuMetrics.space1 : RafuMetrics.space4)
        case .activity(let stepCount, let isClosed):
            ChatActivityHeader(stepCount: stepCount, isClosed: isClosed) {
                model.toggleGroup(row.id)
            }
            .padding(.top, RafuMetrics.space4)
        case .step(let step, let result):
            ChatStepRow(step: step, result: result, isOpen: isOpen, toggle: toggle)
                .padding(.top, row.isInGroup ? RafuMetrics.space1 : RafuMetrics.space4)
        case .tasks(let tasks, let doneCount):
            ChatTasksRow(tasks: tasks, doneCount: doneCount, isOpen: isOpen, toggle: toggle)
                .padding(.top, RafuMetrics.space4)
        case .peer(let message):
            ChatPeerRow(
                message: message, date: row.date,
                peer: ChatRouting.agent(named: message.peerName, in: agents), model: model,
                panel: panel
            )
            .padding(.top, RafuMetrics.space4)
        case .separator(let title, let detail):
            ChatSeparatorRow(title: title, detail: detail, isOpen: isOpen, toggle: toggle)
                .padding(.vertical, RafuMetrics.space4)
        case .notice(let text):
            ChatNoticeRow(text: text)
                .padding(.top, RafuMetrics.space4)
        }
    }

    private var isOpen: Bool { model.openRows.contains(row.id) }

    private func toggle() { model.toggleRow(row.id) }
}

/// A message of the user, also while the session file does not show it.
private struct ChatUserRow: View {
    enum Delivery {
        case waiting
        case notConfirmed

        var symbol: String { self == .waiting ? "clock" : "questionmark.circle" }
        var word: String { self == .waiting ? "Waiting" : "Not confirmed" }
        var help: String {
            switch self {
            case .waiting: "The message is in the terminal. The agent did not record it yet."
            case .notConfirmed:
                "The agent did not record this message in time. Look at the terminal."
            }
        }
    }

    let text: String
    let attachments: [ChatAttachmentRef]
    let date: Date?
    /// Nil when the agent recorded the message.
    let delivery: Delivery?

    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .trailing, spacing: RafuMetrics.space1) {
            HStack(spacing: RafuMetrics.space1) {
                Text("You")
                if let date { ChatTime(date: date) }
            }
            .foregroundStyle(theme.palette.textMuted)
            VStack(alignment: .leading, spacing: RafuMetrics.space2) {
                Text(text)
                    .font(.system(size: 14))
                    .lineSpacing(3)
                    .foregroundStyle(theme.palette.textPrimary)
                    .textSelection(.enabled)
                if !attachments.isEmpty { ChatAttachmentNames(attachments: attachments) }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, RafuMetrics.space2)
            .background(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                    .fill(theme.palette.selection)
            )
            if let delivery {
                Label(delivery.word, systemImage: delivery.symbol)
                    .foregroundStyle(theme.palette.textSecondary)
                    .help(delivery.help)
            }
        }
        .font(.system(size: 11.5))
        .padding(.leading, 120)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .combine)
    }
}

private struct ChatAttachmentNames: View {
    let attachments: [ChatAttachmentRef]
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space1) {
            ForEach(attachments, id: \.self) { attachment in
                Label(
                    (attachment.path as NSString).lastPathComponent,
                    systemImage: attachment.kind == .image ? "photo" : "doc"
                )
                .help(attachment.path)
            }
        }
        .foregroundStyle(theme.palette.textSecondary)
    }
}

private struct ChatReplyRow: View {
    let text: String
    let isMarkdown: Bool
    let name: String
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Group {
            if isMarkdown {
                Markdown(text).rafuMarkdownStyling()
            } else {
                Text(text)
                    .font(.body.monospaced())
                    .foregroundStyle(theme.palette.textPrimary)
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reply of \(name)")
    }
}

private struct ChatThinkingRow: View {
    let text: String?
    let isOpen: Bool
    let toggle: () -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        if let text {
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
            .font(.system(size: 12.5))
        } else {
            Text("Thinking, no text recorded")
                .font(.system(size: 12.5))
                .foregroundStyle(theme.palette.textMuted)
                .padding(.leading, ChatDisclosureMetrics.indent)
        }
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
        .font(.system(size: 12.5))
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
        .font(.system(size: 12))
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
            .font(.system(size: 12.5))
            .foregroundStyle(theme.palette.textSecondary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ChatTime: View {
    let date: Date

    var body: some View {
        Text(date, format: .dateTime.hour().minute()).monospacedDigit()
    }
}
