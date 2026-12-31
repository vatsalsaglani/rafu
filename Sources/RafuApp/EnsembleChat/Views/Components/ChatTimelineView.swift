import JSONRenderClient
import JSONRenderCore
import JSONRenderSwiftUI
import RafuCore
import SwiftUI

/// What happened, in the order of time.
@JRComponent("ChatTimeline", description: "Events: items [{mark?, time, title, note?}].")
nonisolated struct ChatTimelineView: View {
    @JRProp(description: "Rows of {mark?, time, title, note?}.")
    var items: [JSONRenderCore.JSONValue]

    var body: some View {
        ChatTimelineContent(items: items)
    }
}

private struct ChatTimelineContent: View {
    let items: [JSONRenderCore.JSONValue]
    @Environment(\.chatView) private var view

    var body: some View {
        let rows = ChatViewRow.rows(items)
        let s = view.scale
        ChatViewColumns(
            columns: [.fit(min: 38 * s, part: 0.35), .fixed(14 * s), .share(1)], spacing: 8 * s
        ) {
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                Text(row.text("time", or: ""))
                    .chatViewCode()
                    .foregroundStyle(view.ink.secondary.color)
                    .padding(.top, 3.75 * s)
                    .accessibilityHidden(true)
                ChatViewMarkSign(mark: row.mark, kind: .timeline)
                    .padding(.vertical, 2 * s)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(alignment: .topLeading) {
                        if index < rows.count - 1 { ChatViewRail() }
                    }
                HStack(spacing: 6 * s) {
                    Text(line(row))
                        .chatViewText()
                        .accessibilityLabel(spoken(row))
                    Spacer(minLength: 0)
                    ChatViewRowQuoteButton(index: index)
                }
                .chatViewQuoteRow()
                .padding(.vertical, 2 * s)
            }
        }
    }

    private func line(_ row: ChatViewRow) -> AttributedString {
        var line = AttributedString(row.text("title", or: ""))
        let isStrong = [.now, .failed, .attention].contains(row.mark)
        line.font = RafuFont.chatView(weight: isStrong ? .semibold : .medium)
            .resolved(scale: 1, reading: view.readingSize)
        line.foregroundColor = view.ink.text.color
        if let note = row.text("note") {
            var part = AttributedString(" " + note)
            part.font = RafuFont.chatView(11.5).resolved(scale: 1, reading: view.readingSize)
            part.foregroundColor = view.ink.secondary.color
            line += part
        }
        return line
    }

    private func spoken(_ row: ChatViewRow) -> String {
        [row.text("time"), row.text("title"), row.mark?.word(in: .timeline), row.text("note")]
            .compactMap { $0 }.joined(separator: ", ")
    }
}
