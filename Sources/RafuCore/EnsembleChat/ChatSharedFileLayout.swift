import Foundation

/// The rows of shared pictures. Each picture keeps its shape, and a very wide one
/// has a row of its own. It depends on the recorded sizes and the width only, so
/// the height of the rows is known before a picture loads and never changes after
/// that.
public enum ChatSharedFileLayout {
    public struct Tile: Hashable, Sendable {
        /// The place of the picture in the list.
        public let index: Int
        public let width: Double
        public let height: Double
    }

    public struct Rows: Hashable, Sendable {
        public var rows: [[Tile]] = []
        /// How many pictures have no tile. The last tile tells the count.
        public var hiddenCount = 0

        public var height: Double {
            rows.reduce(0) { $0 + ($1.first?.height ?? 0) }
                + ChatSharedFileLayout.gap * Double(max(rows.count - 1, 0))
        }
    }

    public static let gap = 6.0
    /// The shape of a picture with no recorded size.
    public static let standardAspect = 4.0 / 3
    /// A picture as wide as this has a row of its own.
    public static let wideAspect = 3.0
    /// A picture below this shows only its top part.
    public static let tallAspect = 0.5
    /// A chat below this width is narrow.
    public static let narrowWidth = 480.0
    static let singleWidth = 520.0
    static let singleHeight = 320.0
    static let leastHeight = 44.0

    /// - Parameter aspects: Width divided by height. Nil for no recorded size.
    /// - Parameter pixelWidth: The width of a single picture, so that a small one
    ///   does not become large.
    public static func rows(
        _ aspects: [Double?], width: Double, pixelWidth: Int? = nil
    ) -> Rows {
        let width = width.isFinite ? max(width.rounded(.down), 1) : 1
        let aspects = aspects.map { aspect in
            guard let aspect, aspect.isFinite, aspect > 0 else { return standardAspect }
            return aspect
        }
        guard !aspects.isEmpty else { return Rows() }
        if aspects.count == 1, aspects[0] < wideAspect {
            let shape = max(aspects[0], tallAspect)
            var least = min(width, singleWidth, (singleHeight * shape).rounded())
            if let pixelWidth { least = min(least, max(Double(pixelWidth), 120)) }
            return Rows(
                rows: [[Tile(index: 0, width: least, height: max((least / shape).rounded(), 1))]])
        }
        let isNarrow = width < narrowWidth
        let most = isNarrow ? 3 : 2
        // 500 points at the 660 points of the design. Three wide pictures fit then at
        // each width.
        let budget = isNarrow ? 440.0 : 500 * max(1, width / 660)
        var rows = allRows(aspects, width: width, height: isNarrow ? 104 : 150, most: most)
        var kept = 0
        var total = 0.0
        var normal = 0
        for row in rows {
            guard let first = row.first else { continue }
            total += first.height + gap
            if aspects[first.index] < wideAspect { normal += 1 }
            if kept > 0, total > budget || normal > most { break }
            kept += 1
        }
        let hidden = rows[kept...].reduce(0) { $0 + $1.count }
        rows = Array(rows[..<kept])
        return Rows(rows: rows, hiddenCount: hidden)
    }

    /// The number of columns and rows of the cards for other files.
    public static func cards(count: Int, width: Double) -> (columns: Int, rows: Int) {
        guard count > 0 else { return (1, 0) }
        let columns = max(1, Int((max(width, 1) + gap) / (172 + gap)))
        return (columns, (count + columns - 1) / columns)
    }

    private static func allRows(
        _ aspects: [Double], width: Double, height: Double, most: Int
    ) -> [[Tile]] {
        var rows: [[Tile]] = []
        var segment: [(index: Int, aspect: Double)] = []

        func close() {
            guard !segment.isEmpty else { return }
            defer { segment = [] }
            let sum = segment.reduce(0) { $0 + $1.aspect }
            let wanted = max(1, Int((sum * height / width + 0.15).rounded()))
            // Lower rows are better than a hidden picture.
            let count =
                wanted > most && sum * height * 0.72 / width <= Double(most) ? most : wanted
            var parts = [[(index: Int, aspect: Double)]](repeating: [], count: count)
            var used = 0.0
            for item in segment {
                let row = Int((used + item.aspect / 2) / (sum / Double(count)))
                parts[min(count - 1, row)].append(item)
                used += item.aspect
            }
            for part in parts where !part.isEmpty {
                let shape = part.reduce(0) { $0 + $1.aspect }
                let free = width - gap * Double(part.count - 1)
                let tall = min(free / shape, height * (part.count == 1 ? 1.2 : 1.7))
                rows.append(
                    part.map {
                        Tile(
                            index: $0.index, width: max(1, ($0.aspect * tall).rounded(.down)),
                            height: max(1, tall.rounded()))
                    })
            }
        }

        for (index, aspect) in aspects.enumerated() {
            if aspect >= wideAspect {
                close()
                rows.append([
                    Tile(
                        index: index, width: width,
                        height: max(leastHeight, (width / aspect).rounded()))
                ])
            } else {
                segment.append((index, max(aspect, tallAspect)))
            }
        }
        close()
        return rows
    }
}
