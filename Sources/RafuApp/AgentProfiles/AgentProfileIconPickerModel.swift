import Foundation
import Observation
import RafuCore

/// Arrow-key movement over the picker's grid of sections. Pure, so it is
/// unit-tested. The grid is one flat list of tiles; each section starts a
/// new row.
nonisolated enum AgentProfileIconGridNavigation {
    enum Direction: Sendable { case left, right, up, down }

    /// The index after one key press.
    ///
    /// Left and right step by one tile in the flat list. Up and down keep the
    /// column: inside a section they step by one row; at a section edge they
    /// go to the same column of the last (or first) row of the next section,
    /// or to the last tile of that row when the row is shorter. At the first
    /// and the last row the index does not change. An empty list gives 0.
    static func move(
        _ index: Int, _ direction: Direction, sectionCounts: [Int], columns: Int
    ) -> Int {
        let counts = sectionCounts.map { max($0, 0) }
        let total = counts.reduce(0, +)
        guard total > 0 else { return 0 }
        let columns = max(columns, 1)
        let index = min(max(index, 0), total - 1)
        switch direction {
        case .left: return max(index - 1, 0)
        case .right: return min(index + 1, total - 1)
        case .up, .down: break
        }

        var starts: [Int] = []
        var running = 0
        for count in counts {
            starts.append(running)
            running += count
        }
        guard let section = counts.indices.last(where: { counts[$0] > 0 && starts[$0] <= index })
        else { return index }
        let offset = index - starts[section]
        let count = counts[section]
        let row = offset / columns
        let column = offset % columns
        let lastRow = (count - 1) / columns

        switch direction {
        case .up:
            if row > 0 { return index - columns }
            guard let previous = counts.indices.last(where: { $0 < section && counts[$0] > 0 })
            else { return index }
            let previousLastRow = (counts[previous] - 1) / columns
            return starts[previous] + min(previousLastRow * columns + column, counts[previous] - 1)
        case .down:
            if row < lastRow { return starts[section] + min(offset + columns, count - 1) }
            guard let next = counts.indices.first(where: { $0 > section && counts[$0] > 0 })
            else { return index }
            return starts[next] + min(column, counts[next] - 1)
        case .left, .right:
            return index
        }
    }
}

/// All picker logic: tabs, search, sections, the highlighted tile, the
/// selection, the colour and recents. The view holds none of it.
@MainActor @Observable
final class AgentProfileIconPickerModel {
    enum Tab: String, CaseIterable, Identifiable, Sendable {
        case symbols
        case emoji

        var id: String { rawValue }
        var title: String { self == .symbols ? "Symbols" : "Emoji" }
        var kind: AgentProfileIcon.Kind { self == .symbols ? .symbol : .emoji }
    }

    /// One tile. The id includes the section, because a recent icon appears
    /// twice: in "Recent" and in its category.
    struct Tile: Identifiable, Hashable, Sendable {
        let id: String
        let entry: AgentProfileIconCatalogue.Entry
        /// The index in the flat list of all tiles.
        let index: Int
    }

    struct Section: Identifiable, Hashable, Sendable {
        let id: String
        let title: String
        let tiles: [Tile]
    }

    static let recentTitle = "Recent"
    static let resultsTitle = "Results"

    let catalogue: AgentProfileIconCatalogue
    let showsColourRow: Bool
    let tabs: [Tab]
    private let recents: AgentProfileIconRecents

    private(set) var tab: Tab
    private(set) var query = ""
    private(set) var tint: TerminalSessionColor?
    private(set) var highlighted = 0
    private(set) var selection: AgentProfileIcon
    /// False: `selection` is only a stand-in, and no tile shows as selected.
    private(set) var hasIcon: Bool
    /// The last choice of the user. Its number makes the same icon a new choice.
    private(set) var choice: Choice?

    struct Choice: Equatable, Sendable {
        let number: Int
        let icon: AgentProfileIcon
        let isRandom: Bool
    }
    /// Stored, and rebuilt only when the tab or the query changes.
    private(set) var sections: [Section] = []

    @ObservationIgnored private var recentIcons: [AgentProfileIcon] = []

    init(
        catalogue: AgentProfileIconCatalogue,
        recents: AgentProfileIconRecents,
        selection: AgentProfileIcon,
        showsColourRow: Bool = false,
        showsEmojiTab: Bool = true,
        hasIcon: Bool = true
    ) {
        self.catalogue = catalogue
        self.recents = recents
        self.showsColourRow = showsColourRow
        let hasEmoji = showsEmojiTab && !catalogue.emoji.isEmpty
        let tabs: [Tab] = hasEmoji ? [.symbols, .emoji] : [.symbols]
        self.tabs = tabs
        self.selection = selection
        self.hasIcon = hasIcon
        self.tint = selection.sessionColor
        self.tab = (selection.kind == .emoji || !hasIcon) && hasEmoji ? .emoji : .symbols
        recentIcons = recents.load(in: catalogue)
        rebuild()
        if let found = flatTiles.first(where: { $0.entry.value == selection.value }),
            selection.kind == tab.kind
        {
            highlighted = found.index
        }
    }

    // MARK: Derived

    /// Every tile, in grid order.
    var flatTiles: [Tile] { sections.flatMap(\.tiles) }

    var tileCount: Int { sections.reduce(0) { $0 + $1.tiles.count } }

    var highlightedTile: Tile? {
        let tiles = flatTiles
        return tiles.indices.contains(highlighted) ? tiles[highlighted] : nil
    }

    /// The colour row shows for symbols only; an emoji keeps its own colours.
    var showsColour: Bool { showsColourRow && tab == .symbols }

    /// True when `tile` shows the selected icon.
    func isSelected(_ tile: Tile) -> Bool {
        hasIcon && selection.kind == tab.kind && selection.value == tile.entry.value
    }

    // MARK: Input

    func setTab(_ newTab: Tab) {
        guard tabs.contains(newTab), newTab != tab else { return }
        tab = newTab
        rebuild()
        highlighted = 0
    }

    func setQuery(_ text: String) {
        guard text != query else { return }
        query = text
        rebuild()
        highlighted = 0
    }

    func setTint(_ colour: TerminalSessionColor?) {
        tint = colour
        if selection.kind == .symbol, let tinted = selection.withSessionColor(colour) {
            selection = tinted
        }
    }

    func move(_ direction: AgentProfileIconGridNavigation.Direction) {
        highlighted = AgentProfileIconGridNavigation.move(
            highlighted, direction, sectionCounts: sections.map { $0.tiles.count },
            columns: AgentProfileIconPickerMetrics.columns)
    }

    func highlight(_ tile: Tile) {
        highlighted = tile.index
    }

    func selectHighlighted() {
        guard let tile = highlightedTile else { return }
        select(tile.entry)
    }

    /// Choose an entry of the current tab. A symbol takes the colour when the
    /// colour row is on; an emoji never does. The choice goes to recents; the
    /// grid keeps its order until the next tab or query change, so it does not
    /// move under the pointer.
    func select(_ entry: AgentProfileIconCatalogue.Entry) { select(entry, isRandom: false) }

    private func select(_ entry: AgentProfileIconCatalogue.Entry, isRandom: Bool) {
        let tinted = tab == .symbols && showsColourRow ? tint?.storageValue : nil
        guard let icon = catalogue.icon(for: entry, kind: tab.kind, tint: tinted),
            catalogue.contains(icon)
        else { return }
        selection = icon
        hasIcon = true
        choice = Choice(number: (choice?.number ?? 0) + 1, icon: icon, isRandom: isRandom)
        recents.record(icon)
        recentIcons = recents.load(in: catalogue)
    }

    /// A random entry of the current tab.
    func random<G: RandomNumberGenerator>(using generator: inout G) {
        guard let entry = catalogue.entries(tab.kind).randomElement(using: &generator) else {
            return
        }
        select(entry, isRandom: true)
    }

    func random() {
        var generator = SystemRandomNumberGenerator()
        random(using: &generator)
    }

    /// Back to the default icon, with no colour.
    func remove() {
        selection = .fallback
        tint = nil
    }

    // MARK: Sections

    private func rebuild() {
        let kind = tab.kind
        var built: [Section] = []
        var next = 0
        func make(id: String, title: String, entries: [AgentProfileIconCatalogue.Entry]) {
            guard !entries.isEmpty else { return }
            let tiles = entries.enumerated().map { offset, entry in
                Tile(id: "\(id)/\(entry.id)", entry: entry, index: next + offset)
            }
            next += tiles.count
            built.append(Section(id: id, title: title, tiles: tiles))
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            let recent = recentIcons.filter { $0.kind == kind }
                .compactMap { catalogue.entry(for: $0) }
            make(id: "recent", title: Self.recentTitle, entries: recent)
            for category in catalogue.categories(for: kind) {
                make(
                    id: "category-\(category)", title: category,
                    entries: catalogue.entries(kind: kind, category: category))
            }
        } else {
            make(
                id: "results", title: Self.resultsTitle,
                entries: catalogue.search(
                    trimmed, kind: kind, limit: AgentProfileIconCatalogue.maxResults))
        }
        sections = built
    }
}

/// The picker grid in points. Pure values, so a test can pin them.
nonisolated enum AgentProfileIconPickerMetrics {
    static let columns = 8
    static let tile: CGFloat = 32
    static let icon: CGFloat = 20
    static let spacing: CGFloat = 4
    static let padding: CGFloat = 12
    /// 8 × 32 + 7 × 4 + 2 × 12 = 308 pt.
    static var gridWidth: CGFloat {
        CGFloat(columns) * tile + CGFloat(columns - 1) * spacing + 2 * padding
    }
    /// The grid plus room for a scroller.
    static var panelWidth: CGFloat { gridWidth + 16 }
    static let minimumHeight: CGFloat = 360
}
