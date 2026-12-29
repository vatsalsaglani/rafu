import SwiftUI

/// The search field. Return opens the marked result, the arrow keys move the
/// mark, Escape clears the field.
struct SettingsSearchField: View {
    @Environment(\.rafuTheme) private var theme
    @RafuScaled(26) private var height
    @Bindable var window: SettingsWindowModel
    @FocusState.Binding var focus: SettingsFocus?
    /// The narrow window closes the field.
    var close: () -> Void = {}

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        HStack(spacing: 5) {
            Image(systemName: "magnifyingglass")
                .font(.rafu(12))
                .foregroundStyle(theme.palette.textSecondary)
                .accessibilityHidden(true)
            TextField(
                "Search settings", text: $window.query,
                prompt: Text("Search").foregroundStyle(theme.palette.textMuted)
            )
            .textFieldStyle(.plain)
            .font(.rafu(12.5))
            .foregroundStyle(theme.palette.textPrimary)
            .focused($focus, equals: .search)
            .onSubmit(window.openCurrentResult)
            .onExitCommand {
                window.query = ""
                focus = .sidebar
                close()
            }
            .onKeyPress(.downArrow) {
                window.moveResult(by: 1)
                return .handled
            }
            .onKeyPress(.upArrow) {
                window.moveResult(by: -1)
                return .handled
            }
            .accessibilityLabel("Search settings")
            if window.query.isEmpty {
                Text("⌘F")
                    .font(.rafu(10.5))
                    .foregroundStyle(theme.palette.textMuted)
                    .accessibilityHidden(true)
            } else {
                RafuIconButton(
                    "Clear the search", icon: "xmark.circle.fill", tooltip: "Clear (Esc)",
                    size: 16, iconSize: 11
                ) { window.query = "" }
                .frame(width: 16, height: 16)
            }
        }
        .padding(.horizontal, 7)
        .frame(height: height)
        .background(theme.palette.hover, in: shape)
        .overlay {
            let isFocused = focus == .search
            shape.strokeBorder(
                isFocused ? theme.palette.focusRing : theme.palette.borderSubtle,
                lineWidth: isFocused ? 1.5 : 1)
        }
    }
}

/// The search in the narrow window: a button that opens the field.
struct SettingsSearchButton: View {
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        RafuIconButton(
            "Search settings", icon: "magnifyingglass", tooltip: "Search", shortcut: "⌘F",
            isActive: isOn, size: 28, iconSize: 13, action: action)
    }
}

/// The page of the search: each row with its page and section.
struct SettingsSearchResults: View {
    @Environment(\.rafuTheme) private var theme
    let window: SettingsWindowModel

    var body: some View {
        let results = window.results
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(
                title: "Search",
                summary: results.isEmpty
                    ? "" : "\(results.count) setting\(results.count == 1 ? "" : "s")")
            if results.isEmpty {
                SettingsStateBox(
                    icon: "magnifyingglass", title: "No setting has these words.",
                    text: "Try a word of the feature, for example “notch”, “key” or “meeting”."
                )
                .padding(.horizontal, SettingsPageLayout.inset)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) {
                                index, result in
                                SettingsSearchRow(
                                    result: result, query: window.query,
                                    isCurrent: index == window.currentResult
                                ) { window.open(result) }
                                .onHover { if $0 { window.currentResult = index } }
                                .id(index)
                            }
                        }
                        .padding(EdgeInsets(top: 0, leading: 13, bottom: 18, trailing: 13))
                    }
                    .onChange(of: window.currentResult) { _, index in proxy.scrollTo(index) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.palette.appBackground)
    }
}

private struct SettingsSearchRow: View {
    @Environment(\.rafuTheme) private var theme
    @RafuScaled(28) private var height
    let result: SettingsSearchResult
    let query: String
    let isCurrent: Bool
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(.rafu(13, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                Spacer(minLength: 8)
                Text(result.place)
                    .font(.rafu(11))
                    .foregroundStyle(theme.palette.textSecondary)
                    .multilineTextAlignment(.trailing)
            }
            .padding(EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
            .frame(minHeight: height)
            .background(
                isCurrent ? theme.palette.selection : .clear,
                in: .rect(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(result.title), \(result.place)")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    /// The found words have an accent line below them.
    private var title: AttributedString {
        var text = AttributedString(result.title)
        for range in SettingsSearch.ranges(of: query, in: result.title) {
            guard let found = Range(range, in: text) else { continue }
            text[found].underlineStyle = Text.LineStyle(
                pattern: .solid, color: theme.palette.accent)
        }
        return text
    }
}
