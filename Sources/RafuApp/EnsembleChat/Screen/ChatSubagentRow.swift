import RafuCore
import SwiftUI

/// One subagent of the agent: its task, its type and its state.
///
/// The view takes the whole row, the agent and the screen model, and sets its
/// own space above, so that it can grow without a change in `ChatRowView`.
struct ChatSubagentRow: View {
    let row: ChatRow
    let subagent: ChatSubagent
    let agent: ChatAgentEntry
    let model: ChatScreenModel
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: subagent.state.symbol)
                .foregroundStyle(theme.palette.textMuted)
            Text(subagent.name)
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
            if let type = subagent.type {
                Text(type)
                    .foregroundStyle(theme.palette.textMuted)
                    .lineLimit(1)
            }
            Text(subagent.state.word)
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize()
        }
        .font(.system(size: 12.5))
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("A subagent in the same session")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenTitle)
        .padding(.top, row.isInGroup ? RafuMetrics.space1 : RafuMetrics.space4)
    }

    private var spokenTitle: String {
        ["Subagent", subagent.type, subagent.name, subagent.state.word]
            .compactMap(\.self).joined(separator: ", ")
    }
}

/// The title line above subagents that follow each other.
///
/// It reads its figures from the row, so that a new figure needs no change in
/// `ChatRowView`.
struct ChatSubagentGroupHeader: View {
    let row: ChatRow
    let model: ChatScreenModel
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        if case .subagentGroup(let working, let total, let isClosed) = row.content {
            let title =
                working > 0
                ? "\(working) \(working == 1 ? "subagent" : "subagents") working"
                : "\(total) \(total == 1 ? "subagent" : "subagents")"
            ChatDisclosureButton(isOpen: !isClosed, label: title) {
                model.setGroup(row.id, isOpen: isClosed)
            } title: {
                Text(title).foregroundStyle(theme.palette.textSecondary)
            }
            .font(.system(size: 12))
            .help(isClosed ? "Show the subagents" : "Hide the subagents")
            .padding(.top, RafuMetrics.space4)
        }
    }
}

extension ChatSubagent.State {
    var symbol: String {
        switch self {
        case .working: "circle.dotted"
        case .done: "checkmark.circle"
        case .failed: "exclamationmark.triangle"
        case .stopped: "stop.circle"
        }
    }

    /// The state in words, so that the symbol never stands alone.
    var word: String {
        switch self {
        case .working: "working"
        case .done: "done"
        case .failed: "failed"
        case .stopped: "stopped"
        }
    }
}
