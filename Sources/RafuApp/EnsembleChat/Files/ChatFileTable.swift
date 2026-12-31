import Foundation

/// The first rows of a file with values between commas, semicolons or tabs. The
/// first row has the names of the columns, unless each of its values is a number.
nonisolated struct ChatFileTable: Equatable, Sendable {
    struct Column: Identifiable, Equatable, Sendable {
        let id: Int
        let name: String
        /// Each value that shows is a number.
        let isNumeric: Bool
    }

    struct Row: Identifiable, Equatable, Sendable {
        let id: Int
        /// In the file, starting at 1. A value can have line breaks.
        let line: Int
        let cells: [String]
    }

    static let rowLimit = 500
    static let columnLimit = 40
    /// The characters of one value.
    static let cellLimit = 500

    let columns: [Column]
    let rows: [Row]
    /// All rows of the text, without the names.
    let rowCount: Int
    let columnCount: Int

    /// Nil when the text has no row.
    init?(_ text: String, isTabs: Bool) {
        let bytes = Array(text.utf8)
        let separator = isTabs ? UInt8(ascii: "\t") : Self.separator(of: bytes)
        // One more for the names of the columns.
        let parsed = Self.parse(bytes, separator: separator, keep: Self.rowLimit + 1)
        guard let first = parsed.rows.first else { return nil }
        let hasNames = !first.cells.allSatisfy { Double($0) != nil }
        let shown = parsed.rows.dropFirst(hasNames ? 1 : 0).prefix(Self.rowLimit)
        let width = min(parsed.columnCount, Self.columnLimit)
        rows = shown.enumerated().map {
            Row(id: $0.offset, line: $0.element.line, cells: $0.element.cells)
        }
        rowCount = parsed.rowCount - (hasNames ? 1 : 0)
        columnCount = parsed.columnCount
        columns = (0..<width).map { index in
            let name = hasNames && index < first.cells.count ? first.cells[index] : ""
            let values = shown.lazy.compactMap {
                index < $0.cells.count && !$0.cells[index].isEmpty ? $0.cells[index] : nil
            }
            return Column(
                id: index, name: name.isEmpty ? "Column \(index + 1)" : name,
                isNumeric: !values.isEmpty && values.allSatisfy { Double($0) != nil })
        }
    }

    func cell(_ row: Row, _ column: Column) -> String {
        column.id < row.cells.count ? row.cells[column.id] : ""
    }

    /// "1,204 rows, 6 columns"
    var detail: String {
        func words(_ count: Int, _ one: String) -> String {
            "\(count.formatted()) \(one)\(count == 1 ? "" : "s")"
        }
        return "\(words(rowCount, "row")), \(words(columnCount, "column"))"
    }

    /// - Parameter fileSize: Set when the text is only the first part of the file, so
    ///   nobody counted all rows.
    func cutText(fileSize: String?) -> String? {
        var parts: [String] = []
        if let fileSize {
            parts.append("the first \(rows.count.formatted()) rows of a file of \(fileSize)")
        } else if rows.count < rowCount {
            parts.append("the first \(rows.count.formatted()) of \(rowCount.formatted()) rows")
        }
        if columns.count < columnCount {
            parts.append("the first \(columns.count) of \(columnCount.formatted()) columns")
        }
        guard !parts.isEmpty else { return nil }
        return "This preview shows \(parts.joined(separator: " and "))."
    }

    // MARK: Text

    /// Some languages write a comma in a number, and then a semicolon between values.
    private static func separator(of bytes: [UInt8]) -> UInt8 {
        var commas = 0
        var semicolons = 0
        var isQuoted = false
        for byte in bytes {
            switch byte {
            case UInt8(ascii: "\""): isQuoted.toggle()
            case UInt8(ascii: ",") where !isQuoted: commas += 1
            case UInt8(ascii: ";") where !isQuoted: semicolons += 1
            case 10 where !isQuoted:
                return semicolons > commas ? UInt8(ascii: ";") : UInt8(ascii: ",")
            default: break
            }
        }
        return semicolons > commas ? UInt8(ascii: ";") : UInt8(ascii: ",")
    }

    private struct Parsed {
        var rows: [(line: Int, cells: [String])] = []
        var rowCount = 0
        var columnCount = 0
    }

    /// The rules of RFC 4180. A quote inside a value with no quote at its start is a
    /// part of the value, and an empty line is no row.
    private static func parse(_ bytes: [UInt8], separator: UInt8, keep: Int) -> Parsed {
        let quote = UInt8(ascii: "\"")
        var parsed = Parsed()
        var cells: [String] = []
        var cell: [UInt8] = []
        var cellCount = 0
        var hasQuotes = false
        var isQuoted = false
        var line = 1
        var rowLine = 1
        var index = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0

        func endCell() {
            if parsed.rowCount < keep, cellCount < columnLimit {
                let text = String(decoding: cell, as: UTF8.self)
                    .replacing(/\s*[\r\n]+\s*/, with: " ")
                cells.append(
                    text.count > cellLimit ? text.prefix(cellLimit) + "…" : text)
            }
            cellCount += 1
            cell.removeAll(keepingCapacity: true)
            hasQuotes = false
        }
        func endRow() {
            guard cellCount > 0 || !cell.isEmpty || hasQuotes else { return }
            endCell()
            if parsed.rowCount < keep { parsed.rows.append((rowLine, cells)) }
            parsed.rowCount += 1
            parsed.columnCount = max(parsed.columnCount, cellCount)
            cells.removeAll(keepingCapacity: true)
            cellCount = 0
        }

        while index < bytes.count {
            let byte = bytes[index]
            let next = index + 1 < bytes.count ? bytes[index + 1] : nil
            index += 1
            if byte == 10 { line += 1 }
            if isQuoted {
                if byte != quote {
                    cell.append(byte)
                } else if next == quote {
                    cell.append(quote)
                    index += 1
                } else {
                    isQuoted = false
                }
            } else if byte == quote, cell.isEmpty, !hasQuotes {
                isQuoted = true
                hasQuotes = true
            } else if byte == separator {
                endCell()
            } else if byte == 10 || byte == 13 {
                endRow()
                if byte == 13, next == 10 {
                    index += 1
                    line += 1
                }
                rowLine = line
            } else {
                cell.append(byte)
            }
        }
        endRow()
        return parsed
    }
}
