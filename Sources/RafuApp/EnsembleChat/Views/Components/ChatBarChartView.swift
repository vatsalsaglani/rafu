import JSONRenderClient
import JSONRenderCore
import JSONRenderSwiftUI
import RafuCore
import SwiftUI

/// One bar for each label. The number always stands beside its bar.
@JRComponent("ChatBarChart", description: "Bars: items [{label, value, text}].")
nonisolated struct ChatBarChartView: View {
    @JRProp(description: "Rows of {label, value, text}.")
    var items: [JSONRenderCore.JSONValue]

    var body: some View {
        ChatBarChartContent(items: items)
    }
}

private struct ChatBarChartContent: View {
    let items: [JSONRenderCore.JSONValue]
    @Environment(\.chatView) private var view

    var body: some View {
        let rows = ChatViewRow.rows(items)
        let most = rows.compactMap { $0.number("value") }.max() ?? 0
        let s = view.scale
        ChatViewColumns(
            columns: [.fit(min: 0, part: 0.4), .share(1), .fit(min: 0, part: 0.35)],
            spacing: 8 * s, rowSpacing: 4 * s, alignment: .center
        ) {
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                let value = row.number("value") ?? 0
                let label = row.text("label", or: "")
                Text(label)
                    .chatViewText()
                    .lineLimit(2)
                    .foregroundStyle(view.ink.secondary.color)
                    .help(label)
                    .accessibilityLabel("\(label): \(row.text("text", or: ""))")
                ChatViewBar(
                    part: most > 0 ? max(value / most, 0.02) : 0.02,
                    color: value == most && most > 0 ? view.ink.agent : view.ink.bar,
                    track: view.ink.track, radius: 3
                )
                .frame(height: 8 * s)
                Text(row.text("text", or: ""))
                    .font(.chatView(weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .foregroundStyle(view.ink.text.color)
                    .help(row.text("text", or: ""))
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
    }
}
