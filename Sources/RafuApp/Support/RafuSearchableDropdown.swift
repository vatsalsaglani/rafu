import SwiftUI

/// Pure, UI-free filtering for `RafuSearchableDropdown`: a case-insensitive,
/// whitespace-tokenized AND match against a caller-supplied set of searchable
/// fields per item. Kept separate from the view so it is trivially unit
/// testable without instantiating SwiftUI.
nonisolated enum RafuDropdownFilter {
    /// Whether every whitespace-separated token in `query` (case-insensitive)
    /// appears as a substring somewhere across `fields`. An empty or
    /// all-whitespace query always matches.
    static func matches(query: String, fields: [String]) -> Bool {
        let tokens = query.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
        guard !tokens.isEmpty else { return true }
        let haystack = fields.joined(separator: " ").lowercased()
        return tokens.allSatisfy { haystack.contains($0) }
    }

    /// Filters `items` by `query` against the fields `fields` extracts from
    /// each item, preserving the original order.
    static func filter<Item>(_ items: [Item], query: String, fields: (Item) -> [String]) -> [Item] {
        items.filter { matches(query: query, fields: fields($0)) }
    }

    /// Groups `items` into ordered sections keyed by `title`, preserving the
    /// items' relative order and the sections' first-appearance order.
    /// Sections whose items were all filtered out simply never appear —
    /// callers pass the ALREADY-filtered item list.
    static func sectioned<Item>(
        _ items: [Item], title: (Item) -> String
    ) -> [(title: String, items: [Item])] {
        var order: [String] = []
        var groups: [String: [Item]] = [:]
        for item in items {
            let key = title(item)
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(item)
        }
        return order.map { (title: $0, items: groups[$0] ?? []) }
    }
}

nonisolated enum RafuSearchableDropdownGeometry {
    static let width: CGFloat = 340
    static let minimumHeight: CGFloat = 160
    static let maximumHeight: CGFloat = 420
    static let searchFieldMinimumHeight: CGFloat = 28
    static let rowMinimumHeight: CGFloat = 30
    static let selectedRowRadius: CGFloat = 4
}

nonisolated struct RafuDropdownRowPresentation: Equatable, Sendable {
    let showsCurrentCheckmark: Bool
    let isKeyboardHighlighted: Bool

    static func resolve(isCurrent: Bool, isKeyboardHighlighted: Bool) -> Self {
        Self(
            showsCurrentCheckmark: isCurrent,
            isKeyboardHighlighted: isKeyboardHighlighted
        )
    }
}

/// Reusable, keyboard-navigable searchable dropdown: a trigger button that
/// opens a popover with a filter field over a scrollable row list. Built for
/// the Source Control branch switcher (GitInspectorView.branchMenu), and
/// intentionally generic over `Item` so a future consumer (e.g. a status-bar
/// branch switcher) can reuse it with the same `GitBranch` items and a plain
/// trigger label, via the `Trailing == EmptyView` convenience initializer.
struct RafuSearchableDropdown<Item: Identifiable, Label: View, Trailing: View>: View {
    let items: [Item]
    let text: (Item) -> String
    let keywords: (Item) -> [String]
    let isCurrent: (Item) -> Bool
    let onSelect: (Item) -> Void
    /// Optional grouping: when set, rows render under small uppercase
    /// section headers (e.g. Local / Remote branches) while keyboard
    /// navigation still moves through the flat filtered order.
    let sectionTitle: ((Item) -> String)?
    @ViewBuilder let trailing: (Item) -> Trailing
    @ViewBuilder let label: () -> Label
    var searchPrompt: String = "Search"

    @Environment(\.rafuTheme) private var theme
    @State private var isPresented = false
    @State private var query = ""
    @State private var highlighted: Item.ID?
    @FocusState private var searchFocused: Bool

    init(
        items: [Item],
        text: @escaping (Item) -> String,
        keywords: @escaping (Item) -> [String],
        isCurrent: @escaping (Item) -> Bool,
        onSelect: @escaping (Item) -> Void,
        searchPrompt: String = "Search",
        sectionTitle: ((Item) -> String)? = nil,
        @ViewBuilder trailing: @escaping (Item) -> Trailing,
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.items = items
        self.text = text
        self.keywords = keywords
        self.isCurrent = isCurrent
        self.onSelect = onSelect
        self.searchPrompt = searchPrompt
        self.sectionTitle = sectionTitle
        self.trailing = trailing
        self.label = label
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            popoverContent
        }
    }

    private var filtered: [Item] {
        RafuDropdownFilter.filter(items, query: query) { keywords($0) }
    }

    private var popoverContent: some View {
        VStack(spacing: 0) {
            HStack(spacing: RafuMetrics.space2) {
                Image(systemName: "magnifyingglass")
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.textMuted)
                TextField(searchPrompt, text: $query)
                    .textFieldStyle(.plain)
                    .font(.rafu(.caption))
                    .focused($searchFocused)
                    .onSubmit { chooseHighlightedOrFirst() }
                    .rafuFrame(minHeight: RafuSearchableDropdownGeometry.searchFieldMinimumHeight)
            }
            .rafuField(isFocused: searchFocused)
            .padding(RafuMetrics.space2)
            Divider().overlay(theme.palette.borderSubtle)
            if filtered.isEmpty {
                Text("No matching branches")
                    .font(.rafu(.caption))
                    .foregroundStyle(theme.palette.textSecondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(RafuMetrics.space3)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            if let sectionTitle {
                                ForEach(
                                    RafuDropdownFilter.sectioned(filtered, title: sectionTitle),
                                    id: \.title
                                ) { section in
                                    sectionHeader(section.title)
                                    ForEach(section.items) { item in
                                        row(item).id(item.id)
                                    }
                                }
                            } else {
                                ForEach(filtered) { item in
                                    row(item).id(item.id)
                                }
                            }
                        }
                        .padding(RafuMetrics.space1)
                    }
                    .onChange(of: highlighted) { _, newValue in
                        guard let newValue else { return }
                        proxy.scrollTo(newValue, anchor: nil)
                    }
                }
            }
        }
        .rafuFrame(width: RafuSearchableDropdownGeometry.width)
        .rafuFrame(
            minHeight: RafuSearchableDropdownGeometry.minimumHeight,
            maxHeight: RafuSearchableDropdownGeometry.maximumHeight
        )
        .background(theme.palette.cardBackground)
        .clipShape(
            RoundedRectangle(
                cornerRadius: RafuMetrics.radiusTransientPopover,
                style: .continuous
            )
        )
        .onKeyPress(.downArrow) {
            moveHighlight(1)
            return .handled
        }
        .onKeyPress(.upArrow) {
            moveHighlight(-1)
            return .handled
        }
        .onKeyPress(.escape) {
            isPresented = false
            return .handled
        }
        .onChange(of: query) { _, _ in highlighted = filtered.first?.id }
        .onAppear {
            highlighted = filtered.first?.id
            searchFocused = true
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.rafu(.caption2).weight(.semibold))
            .foregroundStyle(theme.palette.textMuted)
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, RafuMetrics.space2)
            .padding(.top, RafuMetrics.space2)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private func row(_ item: Item) -> some View {
        let presentation = RafuDropdownRowPresentation.resolve(
            isCurrent: isCurrent(item),
            isKeyboardHighlighted: item.id == highlighted
        )
        return Button {
            choose(item)
        } label: {
            HStack(spacing: RafuMetrics.space2) {
                Image(systemName: "checkmark")
                    .font(.rafu(.caption2).weight(.semibold))
                    .foregroundStyle(theme.palette.accent)
                    .rafuFrame(width: 14)
                    .opacity(presentation.showsCurrentCheckmark ? 1 : 0)
                Text(text(item))
                    .font(.rafu(.callout))
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: RafuMetrics.space2)
                trailing(item)
            }
            .padding(.horizontal, RafuMetrics.space2)
            .rafuFrame(minHeight: RafuSearchableDropdownGeometry.rowMinimumHeight)
            .background {
                RoundedRectangle(
                    cornerRadius: RafuSearchableDropdownGeometry.selectedRowRadius,
                    style: .continuous
                )
                .fill(
                    presentation.isKeyboardHighlighted
                        ? theme.palette.selection : Color.clear
                )
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { highlighted = item.id }
        }
        .help(text(item))
        .accessibilityValue(presentation.showsCurrentCheckmark ? "Current" : "")
    }

    private func moveHighlight(_ delta: Int) {
        guard !filtered.isEmpty else { return }
        let currentIndex = highlighted.flatMap { id in filtered.firstIndex { $0.id == id } } ?? 0
        let count = filtered.count
        let newIndex = ((currentIndex + delta) % count + count) % count
        highlighted = filtered[newIndex].id
    }

    private func chooseHighlightedOrFirst() {
        if let highlighted, let item = filtered.first(where: { $0.id == highlighted }) {
            choose(item)
        } else if let first = filtered.first {
            choose(first)
        }
    }

    private func choose(_ item: Item) {
        onSelect(item)
        isPresented = false
        query = ""
    }
}

extension RafuSearchableDropdown where Trailing == EmptyView {
    /// Convenience initializer for callers with no per-row trailing content
    /// (e.g. a status-bar branch switcher trigger).
    init(
        items: [Item],
        text: @escaping (Item) -> String,
        keywords: @escaping (Item) -> [String],
        isCurrent: @escaping (Item) -> Bool,
        onSelect: @escaping (Item) -> Void,
        searchPrompt: String = "Search",
        sectionTitle: ((Item) -> String)? = nil,
        @ViewBuilder label: @escaping () -> Label
    ) {
        self.init(
            items: items,
            text: text,
            keywords: keywords,
            isCurrent: isCurrent,
            onSelect: onSelect,
            searchPrompt: searchPrompt,
            sectionTitle: sectionTitle,
            trailing: { _ in EmptyView() },
            label: label
        )
    }
}
