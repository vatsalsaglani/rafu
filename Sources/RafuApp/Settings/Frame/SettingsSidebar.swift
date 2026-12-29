import AppKit
import SwiftUI

enum SettingsFocus: Hashable {
    case search, sidebar
}

/// The groups and pages at the left of the Settings window, with the search
/// above them. A native sidebar list paints its selection in the system
/// accent and ignores the theme tint, thus the rows are buttons. The list is
/// one stop of the Tab key; the arrow keys and letters move in it.
struct SettingsSidebar: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var scale
    /// The focus ring is for the keyboard: not when the window opens, and not
    /// after a click.
    @State private var showsFocusRing = false
    let window: SettingsWindowModel
    let isNarrow: Bool
    @FocusState.Binding var focus: SettingsFocus?
    /// Opens the search field of the narrow window.
    let search: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if isNarrow {
                    SettingsSearchButton(isOn: window.isSearching, action: search)
                } else {
                    SettingsSearchField(window: window, focus: $focus)
                }
            }
            .padding(EdgeInsets(top: 4, leading: 0, bottom: 6, trailing: 0))
            ScrollViewReader { proxy in
                ScrollView {
                    pages.padding(.bottom, 8)
                }
                .scrollIndicators(.never)
                .onChange(of: window.pane) { _, pane in proxy.scrollTo(pane) }
            }
        }
        .padding(.horizontal, isNarrow ? 4 : 7)
        .frame(width: SettingsPresentationLayout.sidebarWidth(scale: scale, isNarrow: isNarrow))
        .frame(maxHeight: .infinity, alignment: .top)
        .rafuFrameSurface(.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle().fill(theme.palette.borderSubtle).frame(width: RafuMetrics.hairline)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Settings categories")
    }

    private var pages: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(SettingsPaneGroup.allCases) { group in
                if isNarrow {
                    if group != SettingsPaneGroup.allCases.first {
                        Rectangle().fill(theme.palette.borderSubtle)
                            .frame(height: RafuMetrics.hairline)
                            .padding(EdgeInsets(top: 5, leading: 4, bottom: 5, trailing: 4))
                    }
                } else {
                    Text(group.title)
                        .font(.rafu(10.5, weight: .semibold))
                        .foregroundStyle(theme.palette.textMuted)
                        .padding(EdgeInsets(top: 8, leading: 6, bottom: 2, trailing: 6))
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(group.panes) { pane in
                    let isSelected = window.pane == pane && !window.isSearching
                    Button {
                        showsFocusRing = false
                        window.show(pane)
                    } label: {
                        SettingsSidebarLabel(
                            pane: pane, isSelected: isSelected, isNarrow: isNarrow,
                            isFocused: isSelected && showsFocusRing && focus == .sidebar)
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .help(isNarrow ? pane.title : "")
                    .accessibilityLabel(pane.title)
                    .accessibilityHint(group.title)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .id(pane)
                }
            }
        }
        .focusable(interactions: .edit)
        .focused($focus, equals: .sidebar)
        .focusEffectDisabled()
        .onChange(of: focus) {
            showsFocusRing = Self.isTabKey(NSApp?.currentEvent)
        }
        .onMoveCommand { direction in
            showsFocusRing = true
            switch direction {
            case .up: window.movePane(by: -1)
            case .down: window.movePane(by: 1)
            default: break
            }
        }
        .onKeyPress(characters: .letters, phases: .down) { press in
            guard press.modifiers.isSubset(of: .shift) else { return .ignored }
            showsFocusRing = true
            window.showPane(startingWith: press.characters)
            return .handled
        }
    }

    /// The Tab key brought the focus here.
    static func isTabKey(_ event: NSEvent?) -> Bool {
        event?.type == .keyDown && event?.keyCode == 48
    }
}

private struct SettingsSidebarLabel: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.colorSchemeContrast) private var contrast
    @RafuScaled(27) private var height
    @State private var isHovering = false
    let pane: SettingsPane
    let isSelected: Bool
    let isNarrow: Bool
    let isFocused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        HStack(spacing: 7) {
            RafuGlyphImage(pane.systemImage)
                .font(.rafu(13))
                .foregroundStyle(isSelected ? theme.palette.accent : theme.palette.textSecondary)
                .rafuFrame(width: 18)
                .accessibilityHidden(true)
            if !isNarrow {
                Text(pane.title)
                    .font(.rafu(13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(theme.palette.textPrimary)
                    // The largest text needs two lines for "Language Servers".
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, isNarrow ? 0 : 6)
        .frame(maxWidth: .infinity, minHeight: height)
        .background(
            isSelected ? theme.palette.selection : isHovering ? theme.palette.hover : .clear,
            in: shape
        )
        .overlay {
            if isFocused {
                shape.strokeBorder(theme.palette.focusRing, lineWidth: 1.5)
            } else if isSelected, contrast == .increased {
                shape.strokeBorder(theme.palette.borderStrong)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
    }
}
