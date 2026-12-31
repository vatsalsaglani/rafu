import JSONRenderClient
import JSONRenderCore
import JSONRenderSwiftUI
import RafuCore
import SwiftUI

/// The failed tests first, then the counts and one bar.
@JRComponent(
    "ChatTestResult",
    description:
        "A test run: passed?, failed?, skipped?, time?, hasUnnamed, failures [{mark, name, message?, place?}]."
)
nonisolated struct ChatTestResultView: View {
    @JRProp(description: "Passed tests.") var passed: Double?
    @JRProp(description: "Failed tests.") var failed: Double?
    @JRProp(description: "Skipped tests.") var skipped: Double?
    @JRProp(description: "The duration as written.") var time: String?
    @JRProp(description: "More tests failed than failures names.") var hasUnnamed: Bool
    @JRProp(description: "Rows of {mark, name, message?, place?}.")
    var failures: [JSONRenderCore.JSONValue]

    var body: some View {
        ChatTestResultContent(
            passed: passed, failed: failed, skipped: skipped, time: time, hasUnnamed: hasUnnamed,
            failures: failures)
    }
}

private struct ChatTestResultContent: View {
    let passed: Double?
    let failed: Double?
    let skipped: Double?
    let time: String?
    let hasUnnamed: Bool
    let failures: [JSONRenderCore.JSONValue]
    @Environment(\.chatView) private var view

    var body: some View {
        let rows = ChatViewRow.rows(failures)
        let s = view.scale
        VStack(alignment: .leading, spacing: 0) {
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 5 * s) {
                    ForEach(rows.indices, id: \.self) {
                        ChatTestFailureRow(row: rows[$0], index: $0)
                    }
                }
                .padding(.bottom, 7 * s)
            }
            // An agent can name tests and give no counts.
            if passed != nil || failed != nil || skipped != nil || time != nil {
                MeetingFlowLayout(spacing: 12 * s, lineSpacing: 4 * s) {
                    if let failed { count(failed, "failed", view.ink.bad) }
                    if let passed { count(passed, "passed", view.ink.good) }
                    if let skipped { count(skipped, "skipped", view.ink.text) }
                    if let time {
                        Text(time)
                            .font(.chatView(15, weight: .semibold).monospacedDigit())
                            .foregroundStyle(view.ink.text.color)
                    }
                }
                ChatTestBar(passed: passed ?? 0, failed: failed ?? 0, skipped: skipped ?? 0)
                    .padding(.top, 5 * s)
                    .padding(.bottom, 2 * s)
            }
            if hasUnnamed {
                Text(
                    rows.isEmpty
                        ? "The failed tests are not named." : "Not all failed tests are named."
                )
                .chatViewText(11.5)
                .foregroundStyle(view.ink.secondary.color)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func count(_ number: Double, _ word: String, _ color: ChatTone) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4 * view.scale) {
            Text(number.formatted())
                .font(.chatView(15, weight: .semibold).monospacedDigit())
                .foregroundStyle(color.color)
            Text(word).font(.chatView()).foregroundStyle(view.ink.secondary.color)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct ChatTestFailureRow: View {
    let row: ChatViewRow
    let index: Int
    @Environment(\.chatView) private var view

    var body: some View {
        let name = row.text("name", or: "")
        HStack(alignment: .top, spacing: 6 * view.scale) {
            HStack(alignment: .top, spacing: 6 * view.scale) {
                ChatViewMarkSign(mark: row.mark, kind: .tests)
                VStack(alignment: .leading, spacing: 0) {
                    Text(line(name)).chatViewText()
                    if let place = row.text("place") {
                        Text(place)
                            .chatViewCode(11)
                            .foregroundStyle(view.ink.secondary.color)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                [name, row.mark?.word(in: .tests), row.text("message"), row.text("place")]
                    .compactMap { $0 }.joined(separator: ", "))
            Spacer(minLength: 0)
            ChatViewRowQuoteButton(index: index)
        }
        .chatViewQuoteRow()
    }

    private func line(_ name: String) -> AttributedString {
        var line = AttributedString(name)
        line.inlinePresentationIntent = .stronglyEmphasized
        line.foregroundColor = view.ink.text.color
        if let message = row.text("message") {
            var part = AttributedString(" " + message)
            part.foregroundColor = view.ink.secondary.color
            line += part
        }
        return line
    }
}

/// The parts of the run. A part that is not zero is never too small to see.
private struct ChatTestBar: View {
    let passed: Double
    let failed: Double
    let skipped: Double
    @Environment(\.chatView) private var view

    var body: some View {
        let total = max(passed + failed + skipped, 1)
        GeometryReader { proxy in
            let gaps = 2 * CGFloat([passed, failed, skipped].count { $0 > 0 } - 1)
            let weights = [
                failed > 0 ? max(failed / total, 0.02) : 0, passed / total,
                skipped > 0 ? max(skipped / total, 0.02) : 0,
            ]
            let sum = max(weights.reduce(0, +), 0.0001)
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { index in
                    if weights[index] > 0 {
                        ChatViewBar(
                            part: 1, color: color(index), track: view.ink.surface, radius: 2
                        )
                        .frame(
                            width: max(0, proxy.size.width - max(gaps, 0)) * weights[index] / sum)
                    }
                }
            }
        }
        .frame(height: 4 * view.scale)
        .accessibilityHidden(true)
    }

    private func color(_ index: Int) -> ChatTone {
        [view.ink.bad, view.ink.good, view.ink.strongLine][index]
    }
}
