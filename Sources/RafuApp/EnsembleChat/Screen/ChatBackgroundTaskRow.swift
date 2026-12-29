import RafuCore
import SwiftUI

/// A command or a monitor that the agent runs in the background: what it is
/// for, its state and its time. When open: the command and its last lines. The
/// lines show only here, because a script can print a secret.
struct ChatBackgroundTaskRow: View {
    let row: ChatRow
    let task: ChatBackgroundTask
    let model: ChatScreenModel
    @Environment(\.rafuDensity) private var density

    var body: some View {
        let isOpen = model.openRows.contains(row.id)
        VStack(alignment: .leading, spacing: RafuMetrics.space1) {
            if task.state == .working, task.isStartKnown, let start = row.date {
                TimelineView(.periodic(from: start, by: 1)) { context in
                    button(
                        isOpen: isOpen, seconds: max(0, context.date.timeIntervalSince(start)))
                }
            } else {
                button(isOpen: isOpen, seconds: task.durationMs.map { Double($0) / 1_000 })
            }
            if isOpen {
                ChatBackgroundTaskDetail(task: task)
                    .padding(.leading, ChatDisclosureMetrics.indent)
            }
        }
        .font(.rafu(12.5))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, density.chatGap(RafuMetrics.space4))
    }

    private func button(isOpen: Bool, seconds: Double?) -> some View {
        ChatDisclosureButton(
            isOpen: isOpen, label: ChatBackgroundTaskText.spoken(task, seconds: seconds),
            toggle: { model.toggleRow(row.id) }
        ) {
            ChatBackgroundTaskTitle(task: task, seconds: seconds)
        }
        .help(isOpen ? "Hide the command and its output" : "Show the command and its last output")
    }
}

private struct ChatBackgroundTaskTitle: View {
    let task: ChatBackgroundTask
    let seconds: Double?
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: task.state.symbol)
                .foregroundStyle(task.state.mark(in: style))
                .rafuFrame(width: 14)
            Image(systemName: task.kind.symbol)
                .font(.rafu(10))
                .foregroundStyle(style.subagentDot)
                .rafuFrame(width: 16)
            Text(task.name)
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(state)
                .foregroundStyle(theme.palette.textSecondary)
                .monospacedDigit()
                .fixedSize()
        }
    }

    private var state: String {
        [ChatBackgroundTaskText.state(task), seconds.map { ChatSubagentText.time($0) }]
            .compactMap(\.self).joined(separator: " · ")
    }
}

/// One block: the command, the lines and a note about them.
private struct ChatBackgroundTaskDetail: View {
    let task: ChatBackgroundTask
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space2) {
            if let command = task.command {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "$").font(.rafu(11.5, design: .monospaced))
                        .foregroundStyle(theme.palette.textMuted)
                        .accessibilityHidden(true)
                    ChatStepText(text: command)
                        .accessibilityLabel("Command: \(command)")
                }
            }
            switch task.kind {
            case .monitor:
                if !task.events.isEmpty { lines(task.events, label: "Last events") }
            case .command:
                ChatTaskOutputLines(task: task) { lines($0, label: "Last output") }
            }
            if let note = ChatBackgroundTaskText.note(task) {
                Text(note).font(.rafu(11.5)).foregroundStyle(theme.palette.textMuted)
            }
        }
        .padding(RafuMetrics.space2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: RafuMetrics.radiusField, style: .continuous)
                .fill(theme.palette.elevatedBackground))
    }

    private func lines(_ lines: [String], label: String) -> some View {
        ChatStepText(text: lines.joined(separator: "\n"))
            .padding(.leading, RafuMetrics.space2)
            .overlay(alignment: .leading) {
                Rectangle().fill(theme.palette.borderSubtle).frame(width: 1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(label) of \(task.name)")
            .accessibilityValue(lines.joined(separator: ". "))
    }
}

/// Reads the end of the output file while the row is open and in view.
private struct ChatTaskOutputLines<Lines: View>: View {
    private struct Source: Equatable {
        let url: URL?
        let isWorking: Bool
    }

    let task: ChatBackgroundTask
    @ViewBuilder let lines: ([String]) -> Lines
    @State private var output: ChatTaskOutput?
    @State private var hasRead = false
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let source = Source(url: task.output, isWorking: task.state == .working)
        Group {
            if let output, !output.lines.isEmpty { lines(output.lines) }
            Text(ChatBackgroundTaskText.output(output, hasFile: task.output != nil && !hasRead))
                .font(.rafu(11.5))
                .foregroundStyle(theme.palette.textMuted)
        }
        .task(id: source) {
            guard let url = source.url else { return }
            let follows = source.isWorking && ChatTaskOutputFollows.shared.begin()
            defer { if follows { ChatTaskOutputFollows.shared.end() } }
            for await new in ChatTaskOutputFile.updates(of: url, follows: follows) {
                output = new
            }
            if !Task.isCancelled { hasRead = true }
        }
    }
}

/// At most this many output files have a watch at one time. A further open row
/// shows the lines that the file has at that time.
@MainActor
final class ChatTaskOutputFollows {
    static let shared = ChatTaskOutputFollows()
    static let limit = 3

    private var count = 0

    /// - Returns: False when there are enough.
    func begin() -> Bool {
        guard count < Self.limit else { return false }
        count += 1
        return true
    }

    func end() { count -= 1 }
}

/// The words of a row for a command or a monitor.
nonisolated enum ChatBackgroundTaskText {
    /// "ended well · exit code 0"
    static func state(_ task: ChatBackgroundTask) -> String {
        let code = task.exitCode.map { "exit code \($0)" }
        return [short(task), code].compactMap(\.self).joined(separator: " · ")
    }

    /// The state with no figure, for the strip.
    static func short(_ task: ChatBackgroundTask) -> String {
        guard task.state == .done else { return task.state.word }
        if task.endedAtLimit { return "ended at its time limit" }
        return task.kind == .command && task.exitCode == 0 ? "ended well" : "ended"
    }

    static func output(_ output: ChatTaskOutput?, hasFile: Bool) -> String {
        guard let output else {
            return hasFile ? "No output yet." : "The output is not there to read."
        }
        guard !output.lines.isEmpty else { return "No output yet." }
        let count = output.lines.count
        let scope = output.hasEarlier ? "The last" : "All"
        return
            "\(scope) \(count) \(count == 1 ? "line" : "lines") of the output. Kept in memory only."
    }

    static func note(_ task: ChatBackgroundTask) -> String? {
        if task.isCutOff { return "The session ended before its end was recorded." }
        guard task.kind == .monitor else { return nil }
        let events = "\(task.eventCount) \(task.eventCount == 1 ? "event" : "events")."
        if task.endedAtLimit {
            return events + " Its time limit is over. The agent did not record the end."
        }
        guard task.state == .working else { return events }
        guard let limit = task.timeLimitMs else { return events + " No time limit." }
        return events + " Time limit \(ChatSubagentText.time(Double(limit) / 1_000))."
    }

    /// "Command, Run the tests, ended well, exit code 0, 42 seconds"
    static func spoken(
        _ task: ChatBackgroundTask, seconds: Double?, locale: Locale = .autoupdatingCurrent
    ) -> String {
        [
            task.kind.word, task.name, short(task), task.exitCode.map { "exit code \($0)" },
            seconds.map { ChatSubagentText.time($0, isSpoken: true, locale: locale) },
        ].compactMap(\.self).joined(separator: ", ")
    }
}

nonisolated extension ChatBackgroundTask.Kind {
    var symbol: String {
        switch self {
        case .command: "terminal"
        case .monitor: "eye"
        }
    }

    var word: String {
        switch self {
        case .command: "Command"
        case .monitor: "Monitor"
        }
    }
}
