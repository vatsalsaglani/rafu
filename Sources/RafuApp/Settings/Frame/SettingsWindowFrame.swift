import SwiftUI

/// The Settings window: the sidebar and the page area. A visited page stays
/// in the window behind the others, because its load must run one time only;
/// it is then hidden, disabled and not in the accessibility tree.
struct SettingsWindowFrame<Page: View>: View {
    @Environment(\.rafuTheme) private var theme
    @FocusState private var focus: SettingsFocus?
    @State private var isNarrow = false
    /// The narrow window shows its search field.
    @State private var isSearchOpen = false
    let window: SettingsWindowModel
    @ViewBuilder let page: (SettingsPane) -> Page

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(
                window: window, isNarrow: isNarrow, focus: $focus, search: openSearch)
            VStack(spacing: 0) {
                if isNarrow, isSearchOpen || window.isSearching {
                    SettingsSearchField(window: window, focus: $focus) { isSearchOpen = false }
                        .padding(EdgeInsets(top: 4, leading: 13, bottom: 0, trailing: 13))
                        .onAppear { focus = .search }
                }
                pages
            }
            .frame(minWidth: 0, maxWidth: .infinity)
        }
        .frame(minHeight: 0, maxHeight: .infinity)
        .background(theme.palette.appBackground)
        .background { shortcuts }
        .environment(window)
        .environment(\.settingsIsNarrow, isNarrow)
        .defaultFocus($focus, .sidebar)
        .onGeometryChange(for: Bool.self) {
            SettingsPresentationLayout.isNarrow($0.size.width)
        } action: {
            isNarrow = $0
        }
        // A result was opened.
        .onChange(of: window.isSearching) { _, isSearching in
            if !isSearching, focus != .search { isSearchOpen = false }
        }
    }

    private var pages: some View {
        ZStack(alignment: .top) {
            ForEach(SettingsPane.allCases) { candidate in
                if window.visitedPanes.contains(candidate) {
                    let isShown = window.pane == candidate && !window.isSearching
                    page(candidate)
                        .environment(\.settingsPageIsShown, isShown)
                        .opacity(isShown ? 1 : 0)
                        .disabled(!isShown)
                        .accessibilityHidden(!isShown)
                }
            }
            if window.isSearching { SettingsSearchResults(window: window) }
        }
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
    }

    /// Command-F and "/" go to the search. A text field takes "/" as text
    /// before a shortcut sees it.
    private var shortcuts: some View {
        ZStack {
            Button("Search settings", action: openSearch).keyboardShortcut("f")
            Button("Search settings", action: openSearch).keyboardShortcut("/", modifiers: [])
        }
        .buttonStyle(.plain)
        .focusable(false)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func openSearch() {
        isSearchOpen = true
        focus = .search
    }
}
