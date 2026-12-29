import Foundation

/// One line of the search.
nonisolated struct SettingsSearchResult: Identifiable, Hashable, Sendable {
    enum Target: Hashable, Sendable {
        case row(SettingsRowID)
        /// An option of the Appearance page, which has its own list of rows.
        case appearance(CustomizeRow)
    }

    let target: Target
    let title: String
    let page: SettingsPane
    let section: String

    var id: Target { target }

    /// "Notch & Island › Alerts".
    var place: String { section.isEmpty ? page.title : "\(page.title) › \(section)" }
}

/// Finds rows by all words of the field, in the names of today and in the old ones.
nonisolated enum SettingsSearch {
    private struct Entry: Sendable {
        let result: SettingsSearchResult
        let title: String
        let names: String
        let all: String

        init(_ result: SettingsSearchResult, oldTitle: String = "", more: String = "") {
            self.result = result
            title = SettingsSearch.folded(result.title)
            names = title + " " + SettingsSearch.folded(oldTitle)
            all = names + " " + SettingsSearch.folded("\(result.place) \(more)")
        }
    }

    private static let index: [Entry] =
        SettingsRegistry.all.filter(\.isBuilt).map { info in
            Entry(
                .init(
                    target: .row(info.id), title: info.title, page: info.page,
                    section: info.section),
                oldTitle: info.oldTitle, more: "\(info.keywords) \(info.oldPlace)")
        } + appearance

    /// The options of the Appearance page, from the list that the page draws.
    private static let appearance: [Entry] = {
        let content = CustomizeContent(built: AppearanceBuiltOptions.list)
        let sections =
            content.groups.map { ($0.group.title, $0.rows) } + [("More", content.more)]
        return sections.flatMap { section, rows in
            rows.map { row in
                Entry(
                    .init(
                        target: .appearance(row), title: row.title, page: .appearance,
                        section: section))
            }
        }
    }()

    /// A row whose name has all words comes first, then one whose old name
    /// has them, then a row of a page or a section with these words.
    static func results(for query: String) -> [SettingsSearchResult] {
        let words = words(of: query)
        guard !words.isEmpty else { return [] }
        func has(_ text: String) -> Bool { words.allSatisfy { text.contains($0) } }
        let found = index.filter { has($0.all) }
        return found.filter { has($0.title) }.map(\.result)
            + found.filter { !has($0.title) && has($0.names) }.map(\.result)
            + found.filter { !has($0.names) }.map(\.result)
    }

    static func words(of query: String) -> [String] {
        folded(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// The found words in a title, to underline them.
    static func ranges(of query: String, in title: String) -> [Range<String.Index>] {
        words(of: query).compactMap {
            title.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive])
        }
    }

    private static func folded(_ text: String) -> String {
        text.replacingOccurrences(of: "’", with: "'")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
