import JSONRenderStandardCatalog
import JSONRenderSwiftUI
import RafuCore
import SwiftUI

/// The table of a rich view. Its sort lives in the model of the view, so it stays
/// after a change of the agent and after the row scrolled away.
struct ChatRichTableStyle: JRTableStyle {
    func makeBody(configuration: JRTableStyleConfiguration) -> some View {
        ChatRichTable(configuration: configuration)
    }
}

private struct ChatRichTable: View {
    let configuration: JRTableStyleConfiguration
    @Environment(\.chatView) private var view
    @Environment(\.chatRich) private var rich

    var body: some View {
        let s = view.scale
        VStack(alignment: .leading, spacing: 5 * s) {
            VStack(alignment: .leading, spacing: 0) {
                // More columns than the place holds: the table scrolls to the side.
                ViewThatFits(in: .horizontal) {
                    grid
                    ScrollView(.horizontal) { grid }
                }
                if configuration.rows.isEmpty { empty }
            }
            .padding(.vertical, 2 * s)
            .padding(.horizontal, 10 * s)
            .overlay {
                RoundedRectangle(cornerRadius: 8 * s, style: .continuous)
                    .strokeBorder(view.ink.line.color, lineWidth: view.ink.borderWidth)
                    .allowsHitTesting(false)
            }
            if let caption = configuration.caption {
                Text(caption).chatViewText(11.5).foregroundStyle(view.ink.secondary.color)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            guard let sort = configuration.sort, let saved = rich.model?.sorts[rich.element],
                sort.wrappedValue != saved
            else { return }
            sort.wrappedValue = saved
        }
    }

    private var grid: some View {
        let columns = configuration.columns
        let count = columns.count + (configuration.hasActions ? 1 : 0)
        return ChatRichTableLayout(columns: count, least: 90 * view.scale) {
            ForEach(columns.indices, id: \.self) { index in
                ChatRichTableCell(
                    isNumeric: columns[index].isNumeric, isLast: index == count - 1, hasLine: false
                ) { header(columns[index]) }
            }
            if configuration.hasActions {
                ChatRichTableCell(isNumeric: false, isLast: true, hasLine: false) { Color.clear }
                    .accessibilityHidden(true)
            }
            ForEach(configuration.rows) { row in
                ForEach(columns.indices, id: \.self) { index in
                    ChatRichTableCell(
                        isNumeric: columns[index].isNumeric, isLast: index == count - 1,
                        hasLine: true
                    ) {
                        text(index < row.cells.count ? row.cells[index] : "", column: index)
                    }
                    // One element for each row, with the names of the columns.
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(index == 0 ? spoken(row) : "")
                    .accessibilityHidden(index > 0)
                }
                if configuration.hasActions {
                    ChatRichTableCell(isNumeric: false, isLast: true, hasLine: true) {
                        if let actions = row.actions {
                            HStack(spacing: 4 * view.scale) { actions }.fixedSize()
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func text(_ text: String, column: Int) -> some View {
        Text(text)
            .chatViewText()
            .monospacedDigit()
            .foregroundStyle(view.ink.text.color)
            .lineLimit(column == 0 ? nil : 1)
            .textSelection(.enabled)
    }

    @ViewBuilder
    private func header(_ column: JRTableColumn) -> some View {
        if let sort = configuration.sort {
            let isActive = sort.wrappedValue?.column == column.key
            let isUp = sort.wrappedValue?.ascending ?? true
            Button {
                let new = JRTableSort(column: column.key, ascending: isActive ? !isUp : true)
                sort.wrappedValue = new
                rich.model?.sorts[rich.element] = new
            } label: {
                HStack(spacing: 3 * view.scale) {
                    if column.isNumeric { arrow(isActive: isActive, isUp: isUp) }
                    name(column, isActive: isActive)
                    if !column.isNumeric { arrow(isActive: isActive, isUp: isUp) }
                }
                .contentShape(.rect)
            }
            .buttonStyle(ChatRichFocusStyle(radius: 4))
            .help("Sort by \(column.label)")
            .accessibilityLabel("Sort by \(column.label)")
            .accessibilityValue(isActive ? (isUp ? "Ascending" : "Descending") : "")
        } else {
            name(column, isActive: false).accessibilityAddTraits(.isHeader)
        }
    }

    private func name(_ column: JRTableColumn, isActive: Bool) -> some View {
        Text(column.label)
            .chatViewText(11.5, weight: .semibold)
            .foregroundStyle((isActive ? view.ink.text : view.ink.secondary).color)
            .lineLimit(1)
    }

    private func arrow(isActive: Bool, isUp: Bool) -> some View {
        Image(systemName: isUp ? "arrow.up" : "arrow.down")
            .font(.chatView(8, weight: .bold))
            .foregroundStyle(view.ink.text.color)
            .frame(width: 9 * view.scale)
            .opacity(isActive ? 1 : 0)
            .accessibilityHidden(true)
    }

    private var empty: some View {
        Group {
            if let empty = configuration.empty {
                empty
            } else {
                Text("No rows").chatViewText().foregroundStyle(view.ink.secondary.color)
            }
        }
        .padding(.vertical, 10 * view.scale)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { view.ink.line.color.frame(height: 1) }
    }

    private func spoken(_ row: JRTableRow) -> String {
        zip(configuration.columns, row.cells).map { "\($0.label) \($1)" }.joined(separator: ", ")
    }
}

/// Fills its place, so that the lines of the cells in a row are one line.
private struct ChatRichTableCell<Content: View>: View {
    let isNumeric: Bool
    let isLast: Bool
    let hasLine: Bool
    @ViewBuilder let content: Content
    @Environment(\.chatView) private var view

    var body: some View {
        content
            .padding(.vertical, 5 * view.scale)
            .padding(.trailing, isLast ? 0 : 12 * view.scale)
            .frame(
                maxWidth: .infinity, maxHeight: .infinity,
                alignment: isNumeric ? .trailing : .leading
            )
            .overlay(alignment: .top) {
                if hasLine { view.ink.line.color.frame(height: 1).allowsHitTesting(false) }
            }
    }
}

/// Columns as in a web table: each gets the width of its longest cell, and the
/// free width goes to the columns in proportion. Only the first column wraps.
struct ChatRichTableLayout: Layout {
    let columns: Int
    /// The smallest width of the first column.
    let least: CGFloat

    struct Cache {
        var ideals: [CGFloat] = []
        var width: CGFloat?
        var heights: [CGFloat] = []
    }

    func makeCache(subviews: Subviews) -> Cache {
        guard columns > 0 else { return Cache() }
        var ideals = [CGFloat](repeating: 0, count: columns)
        for index in subviews.indices {
            let width = subviews[index].sizeThatFits(.unspecified).width.rounded(.up)
            ideals[index % columns] = max(ideals[index % columns], width)
        }
        return Cache(ideals: ideals)
    }

    /// With no width, the smallest one: `ViewThatFits` then knows if it fits.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize
    {
        guard let first = cache.ideals.first else { return .zero }
        let smallest = min(first, least) + cache.ideals.dropFirst().reduce(0, +)
        let given = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? smallest
        let width = max(given, smallest)
        measure(width: width, subviews: subviews, cache: &cache)
        return CGSize(width: width, height: cache.heights.reduce(0, +))
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) {
        guard !cache.ideals.isEmpty else { return }
        measure(width: bounds.width, subviews: subviews, cache: &cache)
        let widths = widths(in: bounds.width, ideals: cache.ideals)
        var y = bounds.minY
        for (row, height) in cache.heights.enumerated() {
            var x = bounds.minX
            for (column, width) in widths.enumerated() {
                let index = row * columns + column
                guard index < subviews.count else { break }
                subviews[index].place(
                    at: CGPoint(x: x, y: y), anchor: .topLeading,
                    proposal: ProposedViewSize(width: width, height: height))
                x += width
            }
            y += height
        }
    }

    /// Whole points, so that the lines have no gap.
    func widths(in full: CGFloat, ideals: [CGFloat]) -> [CGFloat] {
        let total = ideals.reduce(0, +)
        guard full >= total, total > 0 else {
            return [max(0, full - (total - ideals[0]))] + ideals.dropFirst()
        }
        var widths = ideals.map { ($0 * full / total).rounded(.down) }
        widths[0] += full - widths.reduce(0, +)
        return widths
    }

    private func measure(width: CGFloat, subviews: Subviews, cache: inout Cache) {
        guard cache.width != width else { return }
        let widths = widths(in: width, ideals: cache.ideals)
        cache.width = width
        cache.heights = stride(from: 0, to: subviews.count, by: columns).map { start in
            (start..<min(subviews.count, start + columns)).map { index in
                subviews[index]
                    .sizeThatFits(.init(width: widths[index - start], height: nil)).height
            }.max() ?? 0
        }
    }
}
