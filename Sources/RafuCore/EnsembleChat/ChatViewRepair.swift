/// A fault in a `rafu` block that the reader repaired. It holds no text of the
/// agent, so a log can have it.
public enum ChatViewRepair: String, CaseIterable, Sendable {
    /// Capital letters, a dash or no colon before the title, or `test` for `tests`.
    case firstLine
    case longTitle
    case emptyLine
    /// Space before a row, or a tab.
    case space
    /// The point of a list in Markdown.
    case bullet
    /// Another sign with the same meaning: `✓`, `[x]` or `[ ]`.
    case markForm
    /// A row with no mark, in a kind whose rows have one.
    case missingMark
    /// A mark that means nothing at that place.
    case droppedMark
    /// `| a | b |`
    case tableBars
    /// `a|b`
    case tightBars
    /// `|---|---|`
    case divider
    /// The row ends with a bar.
    case endBar
    case emptyCell
    /// The text of these cells is in the cell before them, or in the note.
    case extraCells
    /// `Label: value` in the place of `Label | value`.
    case colonRow
    case missingCells
    case longCell
    /// Two cells in the other order: the path before the title.
    case swappedCells
    /// A path or an address in backticks, or a link in Markdown.
    case linkForm
    /// The counts of a test result in the title.
    case countsInTitle
    /// The counts as words, or in several rows.
    case countsForm
    /// Named tests with no counts.
    case noCounts
    case droppedPair
    /// The rows are clear, but not as the kind that the agent wanted.
    case drawnAsFacts
}
