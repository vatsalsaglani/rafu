import JSONRenderClient
import JSONRenderCore
import JSONRenderSwiftUI
import RafuCore
import SwiftUI

/// Options in the same columns. In a narrow place each option is its own list.
@JRComponent(
    "ChatComparison", description: "Options: heads [text], items [{isRecommended, cells [text]}].")
nonisolated struct ChatComparisonView: View {
    @JRProp(description: "The column heads.") var heads: [String]
    @JRProp(description: "Rows of {isRecommended, cells}.")
    var items: [JSONRenderCore.JSONValue]

    var body: some View {
        ChatComparisonContent(heads: heads, items: items)
    }
}

private struct ChatComparisonContent: View {
    let heads: [String]
    let items: [JSONRenderCore.JSONValue]
    @Environment(\.chatView) private var view

    var body: some View {
        let rows = ChatViewRow.rows(items)
        // Two columns are readable in less space than five.
        ChatViewWidthSwitch(width: CGFloat(max(330, heads.count * 90)) * view.scale) {
            ChatComparisonTable(heads: heads, rows: rows)
        } narrow: {
            ChatComparisonCards(heads: heads, rows: rows)
        }
    }

    static func spoken(_ row: ChatViewRow, heads: [String]) -> String {
        let cells = row.texts("cells")
        let name = (cells.first ?? "") + (row.isTrue("isRecommended") ? ", recommended" : "")
        return ([name] + zip(heads, cells).dropFirst().map { "\($0) \($1)" })
            .joined(separator: ", ")
    }
}

private struct ChatComparisonTable: View {
    let heads: [String]
    let rows: [ChatViewRow]
    @Environment(\.chatView) private var view

    var body: some View {
        ChatViewColumns(
            columns: heads.indices.map { .share($0 == 0 ? 1.3 : 1) }
        ) {
            ForEach(heads.indices, id: \.self) { column in
                Text(heads[column])
                    .chatViewText(11.5, weight: .semibold)
                    .foregroundStyle(view.ink.secondary.color)
                    .modifier(ChatComparisonCell(isFirst: column == 0, isLast: false))
                    .accessibilityHidden(true)
            }
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                let cells = row.texts("cells")
                let isRecommended = row.isTrue("isRecommended")
                ForEach(cells.indices, id: \.self) { column in
                    HStack(alignment: .top, spacing: 5 * view.scale) {
                        if column == 0, isRecommended { ChatViewStar() }
                        Text(cells[column])
                            .chatViewText(weight: column == 0 ? .semibold : nil)
                            .foregroundStyle(view.ink.text.color)
                    }
                    .modifier(
                        ChatComparisonCell(
                            isFirst: column == 0, isLast: column == cells.count - 1, hasLine: true,
                            isRecommended: isRecommended)
                    )
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(ChatComparisonContent.spoken(row, heads: heads))
                    .accessibilityHidden(column != 0)
                }
            }
        }
    }
}

private struct ChatComparisonCell: ViewModifier {
    let isFirst: Bool
    let isLast: Bool
    var hasLine = false
    var isRecommended = false
    @Environment(\.chatView) private var view

    func body(content: Content) -> some View {
        let s = view.scale
        content
            .padding(.vertical, 3 * s)
            .padding(.trailing, 10 * s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.top, hasLine ? 1 : 0)
            .background {
                if isRecommended {
                    UnevenRoundedRectangle(
                        topLeadingRadius: isFirst ? 5 : 0, bottomLeadingRadius: isFirst ? 5 : 0,
                        bottomTrailingRadius: isLast ? 5 : 0, topTrailingRadius: isLast ? 5 : 0
                    )
                    .fill(view.ink.rowRecommended.color)
                    .padding(.leading, isFirst ? -5 : 0)
                }
            }
            .overlay(alignment: .top) { if hasLine { view.ink.line.color.frame(height: 1) } }
    }
}

private struct ChatComparisonCards: View {
    let heads: [String]
    let rows: [ChatViewRow]
    @Environment(\.chatView) private var view

    var body: some View {
        let s = view.scale
        VStack(alignment: .leading, spacing: 6 * s) {
            ForEach(rows.indices, id: \.self) { index in
                let cells = rows[index].texts("cells")
                HStack(alignment: .top, spacing: 6 * s) {
                    VStack(alignment: .leading, spacing: 2 * s) {
                        HStack(alignment: .top, spacing: 5 * s) {
                            if rows[index].isTrue("isRecommended") { ChatViewStar() }
                            Text(cells.first ?? "").chatViewText(weight: .semibold)
                        }
                        ChatViewColumns(
                            columns: [.fit(min: 0, part: 0.45), .share(1)], spacing: 10 * s,
                            rowSpacing: 1 * s
                        ) {
                            ForEach(1..<max(1, min(cells.count, heads.count)), id: \.self) {
                                column in
                                Text(heads[column])
                                    .chatViewText().foregroundStyle(view.ink.secondary.color)
                                Text(cells[column]).chatViewText()
                            }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(ChatComparisonContent.spoken(rows[index], heads: heads))
                    Spacer(minLength: 0)
                    ChatViewRowQuoteButton(index: index)
                }
                .foregroundStyle(view.ink.text.color)
                .padding(.top, 4 * s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .chatViewQuoteRow()
                .overlay(alignment: .top) { view.ink.line.color.frame(height: 1) }
            }
        }
    }
}
