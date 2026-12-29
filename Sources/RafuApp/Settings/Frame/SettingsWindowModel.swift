import SwiftUI

/// What the Settings window shows: the page, the pages built so far, the
/// search, and the row to go to. It holds no setting.
@Observable
final class SettingsWindowModel {
    /// A row to go to. `serial` differs each time, so the same row can come again.
    struct Reveal: Equatable {
        let row: SettingsRowID
        let serial: Int
    }

    /// An option of the Appearance page to go to.
    struct AppearanceReveal: Equatable {
        let row: CustomizeRow
        let serial: Int
    }

    private(set) var pane: SettingsPane
    /// Pages are built on first visit and then kept alive. Building every page
    /// eagerly would run each page's load when Settings opens, and rebuilding
    /// on a revisit would run it again.
    private(set) var visitedPanes: Set<SettingsPane>
    /// The Advanced folds that are open.
    private(set) var openAdvanced: Set<SettingsSectionID> = []

    private(set) var reveal: Reveal?
    private(set) var appearanceReveal: AppearanceReveal?
    /// The row with the mark. It goes away by itself.
    private(set) var markedRow: SettingsRowID?

    private(set) var results: [SettingsSearchResult] = []
    /// The result that Return opens.
    var currentResult = 0
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            results = SettingsSearch.results(for: query)
            currentResult = 0
        }
    }

    var isSearching: Bool { !SettingsSearch.words(of: query).isEmpty }
    /// The title of the window.
    var title: String { isSearching ? "Search" : pane.title }

    @ObservationIgnored private var serial = 0
    @ObservationIgnored private var unmark: Task<Void, Never>?
    static let markDuration = Duration.milliseconds(1_400)

    init(pane: SettingsPane = .general) {
        self.pane = pane
        visitedPanes = [pane]
    }

    func show(_ pane: SettingsPane, row: SettingsRowID? = nil) {
        query = ""
        visitedPanes.insert(pane)
        self.pane = pane
        guard let row, row.info.page == pane else { return }
        if row.info.isAdvanced { openAdvanced.insert(row.info.sectionID) }
        serial += 1
        reveal = Reveal(row: row, serial: serial)
        mark(row)
    }

    func open(_ result: SettingsSearchResult) {
        switch result.target {
        case .row(let row):
            show(result.page, row: row)
        case .appearance(let row):
            show(.appearance)
            serial += 1
            appearanceReveal = AppearanceReveal(row: row, serial: serial)
        }
    }

    func openCurrentResult() {
        guard results.indices.contains(currentResult) else { return }
        open(results[currentResult])
    }

    func moveResult(by step: Int) {
        guard !results.isEmpty else { return }
        currentResult = min(max(currentResult + step, 0), results.count - 1)
    }

    /// The arrow keys of the sidebar. The ends stay.
    func movePane(by step: Int) {
        let panes = SettingsPaneGroup.orderedPanes
        guard let index = panes.firstIndex(of: pane) else { return }
        show(panes[min(max(index + step, 0), panes.count - 1)])
    }

    /// A typed letter goes to the next page that starts with it, as in a list.
    func showPane(startingWith letter: String) {
        let panes = SettingsPaneGroup.orderedPanes
        guard let index = panes.firstIndex(of: pane) else { return }
        let next = (panes[(index + 1)...] + panes[...index])
            .first { $0.title.lowercased().hasPrefix(letter.lowercased()) }
        if let next { show(next) }
    }

    func toggleAdvanced(_ section: SettingsSectionID) {
        openAdvanced.formSymmetricDifference([section])
    }

    private func mark(_ row: SettingsRowID) {
        markedRow = row
        unmark?.cancel()
        unmark = Task { [weak self] in
            try? await Task.sleep(for: Self.markDuration)
            guard !Task.isCancelled else { return }
            self?.markedRow = nil
        }
    }
}

extension EnvironmentValues {
    /// False while another page, or the search, covers this one.
    @Entry var settingsPageIsShown = true
    /// The window is narrower than its full width.
    @Entry var settingsIsNarrow = false
}

extension View {
    /// Runs `action` each time the page comes into view. A page stays alive
    /// behind the others, thus `onAppear` runs only one time.
    func onSettingsPageShown(_ action: @escaping () -> Void) -> some View {
        modifier(SettingsPageShown(action: action))
    }

    /// The place of a row for the search and the router, with its mark.
    func settingsAnchor(_ row: SettingsRowID) -> some View {
        modifier(SettingsAnchor(row: row))
    }
}

private struct SettingsPageShown: ViewModifier {
    @Environment(\.settingsPageIsShown) private var isShown
    let action: () -> Void

    func body(content: Content) -> some View {
        content.onChange(of: isShown, initial: true) { if isShown { action() } }
    }
}

/// A short wash on the row, or a still outline with less motion.
private struct SettingsAnchor: ViewModifier {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(SettingsWindowModel.self) private var window: SettingsWindowModel?
    let row: SettingsRowID

    func body(content: Content) -> some View {
        let isMarked = window?.markedRow == row
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        content.background {
            ZStack {
                if reduceMotion {
                    shape.strokeBorder(isMarked ? theme.palette.accent : .clear, lineWidth: 1.5)
                } else {
                    shape.fill(theme.palette.accent.opacity(isMarked ? 0.2 : 0))
                        .animation(isMarked ? nil : .easeOut(duration: 0.4), value: isMarked)
                }
            }
            .padding(-3)
            .allowsHitTesting(false)
            // Not on the row itself: `Group(subviews:)` of a section takes the
            // identity of its rows, and `scrollTo` then finds nothing.
            .id(row)
        }
    }
}
