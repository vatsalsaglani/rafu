import SwiftUI

/// The rows of a CSV or TSV file in a native table.
struct ChatFileTableView: View {
    let table: ChatFileTable
    let name: String
    let jump: ChatFileJump
    let model: ChatFilePreviewModel
    let places: ChatFilePlaces
    let keysRequest: Int
    /// Escape.
    let leave: () -> Void

    /// The row of the link. The user can also select rows and copy them.
    @State private var selected: Set<Int> = []
    @FocusState private var hasKeys: Bool
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        ScrollViewReader { reader in
            Table(table.rows, selection: $selected) {
                TableColumnForEach(table.columns) { column in
                    TableColumn(column.name) { row in
                        let text = table.cell(row, column)
                        Text(verbatim: text)
                            .font(.rafu(12))
                            .monospacedDigit()
                            .foregroundStyle(theme.palette.textPrimary)
                            .lineLimit(1)
                            .help(text)
                            .frame(
                                maxWidth: .infinity,
                                alignment: column.isNumeric ? .trailing : .leading)
                    }
                    .width(min: 50, ideal: column.isNumeric ? 80 : 130)
                    .alignment(column.isNumeric ? .trailing : .leading)
                }
            }
            // The second colour of macOS is not of the theme.
            .alternatingRowBackgrounds(.disabled)
            .scrollContentBackground(.hidden)
            .background(theme.palette.editorBackground)
            .copyable(copied)
            .focused($hasKeys)
            .onKeyPress(.escape) {
                leave()
                return .handled
            }
            .onChange(of: keysRequest) { hasKeys = true }
            .task(id: jump.id) {
                model.visibleLines = { .init(top: line, best: line) }
                guard let line = jump.line, let row = row(of: line) else { return }
                await Task.yield()
                if jump.isMarked { selected = [row] }
                reader.scrollTo(row, anchor: .center)
            }
        }
        .accessibilityLabel("\(name), \(table.detail)")
    }

    private func row(of line: Int) -> Int? { table.rows.last { $0.line <= line }?.id }

    /// The first selected row, for "Edit" and for the source.
    private var line: Int { selected.min().map { table.rows[$0].line } ?? 1 }

    /// With tabs, so that a table program gets the columns.
    private var copied: [String] {
        guard !selected.isEmpty else { return [] }
        return [
            table.rows.filter { selected.contains($0.id) }
                .map { $0.cells.joined(separator: "\t") }.joined(separator: "\n")
        ]
    }
}
