import RafuCore
import SwiftUI

enum ChatDisclosureMetrics {
    /// The chevron and the space after it.
    static let indent: CGFloat = 16
}

/// The title line of a row that opens: a chevron and the title.
struct ChatDisclosureButton<Title: View>: View {
    let isOpen: Bool
    let label: String
    let toggle: () -> Void
    @ViewBuilder let title: Title
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(theme.palette.textMuted)
                    .frame(width: ChatDisclosureMetrics.indent - 6)
                title
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOpen ? "Open" : "Closed")
    }
}

/// "8 steps": opens and closes a group of steps.
struct ChatActivityHeader: View {
    let stepCount: Int
    let isClosed: Bool
    let toggle: () -> Void
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        let title = "\(stepCount) steps"
        ChatDisclosureButton(isOpen: !isClosed, label: title, toggle: toggle) {
            HStack(spacing: 5) {
                Image(systemName: "list.bullet").foregroundStyle(style.toolDot)
                Text(title).foregroundStyle(theme.palette.textSecondary)
            }
            .padding(.horizontal, RafuMetrics.space2)
            .padding(.vertical, 2)
            .background(Capsule().fill(theme.palette.chipBackground))
        }
        .font(.system(size: 12))
        .help(isClosed ? "Show the steps" : "Hide the steps")
    }
}

/// One tool call: its name and one line, and the detail and the result when open.
struct ChatStepRow: View {
    let step: ChatStep
    let result: ChatStepResultDisplay
    let isOpen: Bool
    let toggle: () -> Void
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    private var canOpen: Bool { !(step.detail ?? "").isEmpty || result != .hidden }

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space1) {
            if canOpen {
                ChatDisclosureButton(isOpen: isOpen, label: spokenTitle, toggle: toggle) { title }
                    .help(isOpen ? "Hide the details" : "Show the details")
            } else {
                title
                    .padding(.leading, ChatDisclosureMetrics.indent)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(spokenTitle)
            }
            if isOpen, canOpen {
                ChatStepDetail(detail: step.detail, result: result)
                    .padding(.leading, ChatDisclosureMetrics.indent)
            }
        }
        .font(.system(size: 12.5))
    }

    private var title: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle()
                .fill(dot)
                .frame(width: 6, height: 6)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] + 2 }
                .accessibilityHidden(true)
            if step.isError {
                Label("Error", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(theme.palette.error)
                    .fixedSize()
            }
            if let subagent = step.subagentLabel {
                Label(subagent, systemImage: "arrow.turn.down.right")
                    .foregroundStyle(theme.palette.textMuted)
                    .lineLimit(1)
                    .help("A subagent in the same session did this step")
            }
            Text(step.toolName)
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
                .layoutPriority(1)
            Text(step.summary)
                .foregroundStyle(theme.palette.textMuted)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    /// The kind of the step. The words beside it tell the same.
    private var dot: Color {
        if step.isError { return style.errorDot }
        if step.subagentLabel != nil { return style.subagentDot }
        return ChatToolName.isRafu(step.toolName) ? style.rafuDot : style.toolDot
    }

    private var spokenTitle: String {
        [
            step.isError ? "Error" : nil, step.subagentLabel.map { "Subagent \($0)" },
            step.toolName, step.summary,
        ]
        .compactMap(\.self).joined(separator: ", ")
    }
}

private struct ChatStepDetail: View {
    let detail: String?
    let result: ChatStepResultDisplay
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            if let detail, !detail.isEmpty {
                let shown = ChatRowMapper.shortened(detail)
                ChatStepText(text: shown.text)
                if shown.isShortened { note("The details are shortened.") }
            }
            switch result {
            case .text(let text, let isShortened):
                if !text.isEmpty { ChatStepText(text: text) }
                if isShortened { note("The result is shortened.") }
            case .notRecorded: note("No result recorded")
            case .hidden: EmptyView()
            }
        }
        .padding(RafuMetrics.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusField, style: .continuous)
                .fill(theme.palette.elevatedBackground)
        )
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5))
            .foregroundStyle(theme.palette.textMuted)
    }
}

private struct ChatStepText: View {
    let text: String
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Text(text)
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(theme.palette.textSecondary)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
