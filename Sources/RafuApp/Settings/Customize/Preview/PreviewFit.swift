import AppKit

/// How much of the file list the sample window shows, from the real list.
nonisolated struct PreviewFit: Equatable, Sendable {
    let shown: Int
    let total: Int
    /// The rows at the standard text size and density. Nil: the same number.
    let standard: Int?
    /// The names in the shown rows that are too long for their row.
    let cut: Int

    static let help =
        "Rows that the sidebar shows in this window, and file names that are cut short"

    init(shown: Int, total: Int, standard: Int?, cut: Int) {
        self.shown = shown
        self.total = total
        self.standard = standard
        self.cut = cut
    }

    @MainActor
    init?(listSize: CGSize, rows: [PreviewFiles.Row], rowHeight: CGFloat, scale: CGFloat) {
        guard rowHeight > 1, listSize.height > rowHeight else { return nil }
        func count(_ height: CGFloat) -> Int {
            min(rows.count, Int((listSize.height + 1) / height))
        }
        let shown = count(rowHeight)
        let usual = count(RafuDensity.compact.height(.fileTree, scale: 1))
        let font = NSFont.systemFont(ofSize: 13 * scale)
        let badge = NSFont.rafuMonospaced(ofSize: 10.5 * scale, weight: .semibold)
        let insets = WorkspaceFileTreeItem.rowInsets
        self.init(
            shown: shown, total: rows.count, standard: shown < usual ? usual : nil,
            cut: rows.prefix(shown).count { row in
                let start =
                    insets.leading + CGFloat(row.depth + 1) * FileTreeMetrics.indentStep
                    + FileTreeMetrics.iconSlot.rafuScaled(scale) + FileTreeMetrics.iconLabelGap
                // The space before the letter, the letter, and the end of the row.
                let end =
                    insets.trailing + 4 + 6
                    + (row.hasBadge
                        ? ("M" as NSString).size(withAttributes: [.font: badge]).width : 0)
                let width = (row.name as NSString).size(withAttributes: [.font: font]).width
                return width > listSize.width - start - end
            })
    }

    var text: String { text(showsStandard: true) }

    /// For a narrow window. The help text has the full one.
    var shortText: String { text(showsStandard: false) }

    /// For the largest text in the smallest window.
    var rowsText: String { "\(shown) of \(total) rows" }

    private func text(showsStandard: Bool) -> String {
        let less = standard.flatMap { showsStandard ? " (\($0) standard)" : nil } ?? ""
        let cutText = cut == 0 ? "none cut short" : "\(cut) cut short"
        return "\(shown) of \(total) rows\(less) · \(cutText)"
    }

    var isWarning: Bool { standard != nil }
}
