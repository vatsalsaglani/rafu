import JSONRenderClient
import JSONRenderCore
import JSONRenderSwiftUI
import RafuCore
import SwiftUI

/// Labels and values, with an optional mark before a value.
@JRComponent("ChatFacts", description: "Facts: items [{mark?, label, value}].")
nonisolated struct ChatFactsView: View {
    @JRProp(description: "Rows of {mark?, label, value}.")
    var items: [JSONRenderCore.JSONValue]

    var body: some View {
        ChatFactsContent(items: items)
    }
}

private struct ChatFactsContent: View {
    let items: [JSONRenderCore.JSONValue]
    @Environment(\.chatView) private var view

    var body: some View {
        let rows = ChatViewRow.rows(items)
        let s = view.scale
        ChatViewWidthSwitch(width: 300 * s) {
            ChatViewColumns(
                columns: [.fit(min: 72 * s, part: 0.45), .share(1)], spacing: 14 * s,
                rowSpacing: 3 * s
            ) { cells(rows) }
        } narrow: {
            ChatViewColumns(columns: [.share(1)], rowSpacing: 2 * s) { cells(rows) }
        }
    }

    private func cells(_ rows: [ChatViewRow]) -> some View {
        ForEach(rows.indices, id: \.self) { index in
            let row = rows[index]
            let label = row.text("label", or: "")
            let value = row.text("value", or: "")
            Text(label)
                .chatViewText()
                .foregroundStyle(view.ink.secondary.color)
                .accessibilityHidden(true)
            HStack(alignment: .top, spacing: 5 * view.scale) {
                HStack(alignment: .top, spacing: 5 * view.scale) {
                    if let mark = row.mark { ChatViewMarkSign(mark: mark, kind: .facts) }
                    Text(value).chatViewText().foregroundStyle(view.ink.text.color)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    [
                        value.isEmpty ? label : "\(label): \(value)", row.mark?.word(in: .facts),
                    ]
                    .compactMap { $0 }.joined(separator: ", "))
                Spacer(minLength: 0)
                ChatViewRowQuoteButton(index: index)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .chatViewQuoteRow()
        }
    }
}
