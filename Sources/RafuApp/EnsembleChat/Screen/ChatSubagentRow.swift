import RafuCore
import SwiftUI

/// One subagent of the agent: its task, its type, its state and its time. When
/// open: its result, its figures and its last steps.
///
/// The view takes the whole row, the agent and the screen model, and sets its
/// own space above, so that it can grow without a change in `ChatRowView`.
struct ChatSubagentRow: View {
    let row: ChatRow
    let subagent: ChatSubagent
    let agent: ChatAgentEntry
    let model: ChatScreenModel
    @Environment(\.rafuDensity) private var density

    var body: some View {
        let isOpen = model.openRows.contains(row.id)
        let activity = row.subagentKey.flatMap {
            model.conversations[agent.id]?.subagentActivity($0)
        }
        VStack(alignment: .leading, spacing: RafuMetrics.space1) {
            if subagent.state == .working, let start = row.date {
                // The only thing that moves, and only while the row is visible.
                TimelineView(.periodic(from: start, by: 1)) { context in
                    button(
                        isOpen: isOpen, lastStep: activity?.lastStep,
                        seconds: max(0, context.date.timeIntervalSince(start)))
                }
            } else {
                button(
                    isOpen: isOpen, lastStep: activity?.lastStep,
                    seconds: subagent.durationMs.map { Double($0) / 1_000 })
            }
            if isOpen {
                ChatSubagentDetail(subagent: subagent, activity: activity)
                    .padding(.leading, ChatDisclosureMetrics.indent)
            }
        }
        .font(.rafu(12.5))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, density.chatGap(row.isInGroup ? RafuMetrics.space1 : RafuMetrics.space4))
    }

    private func button(isOpen: Bool, lastStep: ChatStep?, seconds: Double?) -> some View {
        ChatDisclosureButton(
            isOpen: isOpen,
            label: ChatSubagentText.spoken(subagent, seconds: seconds, lastStep: lastStep),
            toggle: { model.toggleRow(row.id) }
        ) {
            ChatSubagentTitle(subagent: subagent, lastStep: lastStep, seconds: seconds)
        }
        .help(ChatSubagentText.help(subagent))
    }
}

private struct ChatSubagentTitle: View {
    let subagent: ChatSubagent
    let lastStep: ChatStep?
    let seconds: Double?
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: subagent.state.symbol)
                .foregroundStyle(mark)
                .rafuFrame(width: 14)
            Image(systemName: "person.2")
                .font(.rafu(10))
                .foregroundStyle(style.subagentDot)
            Text(subagent.name)
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
                .layoutPriority(2)
            if let kind = ChatSubagentText.kind(subagent) {
                Text(kind)
                    .foregroundStyle(theme.palette.textMuted)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .background(Capsule().fill(theme.palette.chipBackground))
                    .layoutPriority(1)
            }
            // The word is here too, so that the symbol and its colour are not alone.
            Text(state)
                .foregroundStyle(theme.palette.textSecondary)
                .monospacedDigit()
                .fixedSize()
            if subagent.state == .working, let lastStep {
                Text([lastStep.toolName, lastStep.summary].joined(separator: " "))
                    .foregroundStyle(theme.palette.textMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    private var state: String {
        [subagent.state.word, seconds.map { ChatSubagentText.time($0) }]
            .compactMap(\.self).joined(separator: " · ")
    }

    private var mark: Color {
        switch subagent.state {
        case .working: style.statusMark(.working)
        case .done: style.statusMark(.done)
        case .failed: style.mark(.error)
        case .stopped: style.mark(.muted)
        }
    }
}

private struct ChatSubagentDetail: View {
    let subagent: ChatSubagent
    let activity: ChatSubagentActivity?
    @State private var openSteps: Set<Int> = []
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            if let result = subagent.result ?? activity?.reply, subagent.state != .working {
                let shown = ChatRowMapper.shortened(result.text)
                ChatStepText(text: shown.text)
                    .padding(RafuMetrics.space2)
                    .background(
                        RoundedRectangle(cornerRadius: RafuMetrics.radiusField, style: .continuous)
                            .fill(theme.palette.elevatedBackground))
                if result.isTruncated || shown.isShortened { note("The result is shortened.") }
            } else if let missing = ChatSubagentText.missingResult(subagent) {
                note(missing)
            }
            if let figures = ChatSubagentText.figures(subagent) {
                note(figures).help("Not in the figures of the header")
            }
            if let activity, !activity.steps.isEmpty { steps(activity) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func steps(_ activity: ChatSubagentActivity) -> some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space1) {
            if activity.earlierCount > 0 {
                note("Earlier steps are not shown (\(activity.earlierCount))")
            }
            ForEach(activity.steps.indices, id: \.self) { index in
                // The place in the whole list, so that an open step stays open.
                let number = activity.earlierCount + index
                let step = activity.steps[index]
                ChatStepRow(
                    step: step,
                    result: step.result.map { .text($0.text, isShortened: $0.isTruncated) }
                        ?? .hidden,
                    isOpen: openSteps.contains(number)
                ) {
                    openSteps.formSymmetricDifference([number])
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Steps of \(subagent.name)")
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.rafu(11.5))
            .foregroundStyle(theme.palette.textMuted)
    }
}

/// The words of a subagent row.
nonisolated enum ChatSubagentText {
    /// "implementor · Opus 5.6"
    static func kind(_ subagent: ChatSubagent) -> String? {
        let parts = [subagent.type, subagent.model].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func help(_ subagent: ChatSubagent) -> String {
        if subagent.isCutOff { return "The session ended before a result was recorded" }
        return "A subagent in the same session: \(subagent.state.word)"
    }

    static func missingResult(_ subagent: ChatSubagent) -> String? {
        if subagent.isCutOff { return help(subagent) + "." }
        return subagent.state == .working ? nil : "No result recorded"
    }

    /// "13 tool uses · 73K tokens"
    static func figures(_ subagent: ChatSubagent, locale: Locale = .autoupdatingCurrent)
        -> String?
    {
        let parts = [
            subagent.toolUseCount.map { "\($0) tool \($0 == 1 ? "use" : "uses")" },
            subagent.tokens.map {
                "\($0.formatted(.number.notation(.compactName).locale(locale))) tokens"
            },
        ].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "2m 4s"
    static func time(
        _ seconds: Double, isSpoken: Bool = false, locale: Locale = .autoupdatingCurrent
    ) -> String {
        Duration.seconds(Int(seconds)).formatted(
            .units(
                allowed: [.hours, .minutes, .seconds], width: isSpoken ? .wide : .narrow,
                maximumUnitCount: 2
            ).locale(locale))
    }

    /// "Subagent, implementor, Fix the rail, working, 2 minutes, last step Bash"
    static func spoken(
        _ subagent: ChatSubagent, seconds: Double?, lastStep: ChatStep?,
        locale: Locale = .autoupdatingCurrent
    ) -> String {
        [
            "Subagent", kind(subagent), subagent.name, subagent.state.word,
            seconds.map { time($0, isSpoken: true, locale: locale) },
            subagent.state == .working ? lastStep.map { "last step \($0.toolName)" } : nil,
        ].compactMap(\.self).joined(separator: ", ")
    }
}

/// The title line above subagents that follow each other.
///
/// It reads its figures from the row, so that a new figure needs no change in
/// `ChatRowView`.
struct ChatSubagentGroupHeader: View {
    let row: ChatRow
    let model: ChatScreenModel
    @Environment(\.rafuDensity) private var density
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        if case .subagentGroup(let counts, let isClosed) = row.content {
            ChatDisclosureButton(isOpen: !isClosed, label: counts.title) {
                model.setGroup(row.id, isOpen: isClosed)
            } title: {
                HStack(spacing: 5) {
                    Image(systemName: "person.2").foregroundStyle(style.subagentDot)
                    Text(counts.title).foregroundStyle(theme.palette.textSecondary)
                }
                .padding(.horizontal, RafuMetrics.space2)
                .padding(.vertical, 2)
                .background(Capsule().fill(theme.palette.chipBackground))
            }
            .font(.rafu(12))
            .help(isClosed ? "Show the subagents" : "Hide the subagents")
            .padding(.top, density.chatGap(RafuMetrics.space4))
        }
    }
}

extension ChatRow {
    /// Nil for a row that is not a subagent.
    nonisolated var subagentKey: ChatSubagentKey? {
        guard case .subagent(let subagent) = content, case .event(let id) = id else { return nil }
        return ChatSubagentKey(sessionID: id.sessionID, callID: subagent.callID)
    }
}

nonisolated extension ChatSubagent.State {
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
