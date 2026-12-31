import JSONRenderClient
import JSONRenderCore
import JSONRenderSwiftUI
import RafuCore
import SwiftUI

/// The steps of a job on a thin rail, with a note at the right.
@JRComponent("ChatSteps", description: "Steps of a job: items [{mark, text, note?}].")
nonisolated struct ChatStepsView: View {
    @JRProp(description: "Rows of {mark, text, note?}.")
    var items: [JSONRenderCore.JSONValue]

    var body: some View {
        ChatStepsContent(items: items)
    }
}

private struct ChatStepsContent: View {
    let items: [JSONRenderCore.JSONValue]
    @Environment(\.chatView) private var view

    var body: some View {
        let rows = ChatViewRow.rows(items)
        let s = view.scale
        ChatViewWidthSwitch(width: 300 * s) {
            list(rows, isNarrow: false)
        } narrow: {
            list(rows, isNarrow: true)
        }
    }

    private func list(_ rows: [ChatViewRow], isNarrow: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows.indices, id: \.self) { index in
                ChatStepsRow(
                    row: rows[index], index: index, isLast: index == rows.count - 1,
                    isNarrow: isNarrow)
            }
        }
    }
}

private struct ChatStepsRow: View {
    let row: ChatViewRow
    let index: Int
    let isLast: Bool
    let isNarrow: Bool
    @Environment(\.chatView) private var view

    var body: some View {
        let s = view.scale
        let layout =
            isNarrow
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8 * s))
        HStack(alignment: .top, spacing: 8 * s) {
            HStack(alignment: .top, spacing: 8 * s) {
                ChatViewMarkSign(mark: row.mark, kind: .steps)
                layout {
                    Text(row.text("text", or: ""))
                        .chatViewText(weight: weight)
                        .foregroundStyle(
                            row.mark == .good ? view.ink.secondary.color : view.ink.text.color
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let note = row.text("note") {
                        Text(note)
                            .chatViewText(11.5)
                            .foregroundStyle(view.ink.secondary.color)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                [row.text("text"), row.mark?.word(in: .steps), row.text("note")]
                    .compactMap { $0 }.joined(separator: ", "))
            ChatViewRowQuoteButton(index: index)
        }
        .chatViewQuoteRow()
        .padding(.vertical, 2 * s)
        .background(alignment: .topLeading) { if !isLast { ChatViewRail() } }
    }

    private var weight: Font.Weight {
        switch row.mark {
        case .now, .failed, .attention: .semibold
        default: .medium
        }
    }
}

/// The line from below one sign to the next one, at the centre of the signs.
struct ChatViewRail: View {
    @Environment(\.chatView) private var view

    var body: some View {
        let s = view.scale
        view.ink.line.color
            .frame(width: 1)
            .frame(maxHeight: .infinity)
            .padding(.top, 18 * s)
            .padding(.bottom, -3 * s)
            .padding(.leading, 6.5 * s)
    }
}
