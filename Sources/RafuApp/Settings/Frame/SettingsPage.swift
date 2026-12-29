import SwiftUI

nonisolated enum SettingsPageLayout {
    static let inset: CGFloat = 13
    /// The space between two sections.
    static let sectionSpacing: CGFloat = 13

    /// A pinned picture leaves no room for the rows when the window is narrow
    /// and the text has its largest size.
    static func pinsPicture(isNarrow: Bool, scale: CGFloat) -> Bool {
        !isNarrow || scale < RafuInterfaceTextSize.larger.scale
    }
}

/// The title of a page and its one line.
struct SettingsPageHeader: View {
    @Environment(\.rafuTheme) private var theme
    let title: String
    let summary: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.rafu(17, weight: .semibold))
                .foregroundStyle(theme.palette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(summary)
                .font(.rafu(12))
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(EdgeInsets(top: 11, leading: 16, bottom: 9, trailing: 16))
    }
}

/// One page of Settings: the header, a picture that stays in view, and the
/// rows, which scroll. The header and the picture are opaque.
///
///     SettingsPage(.notch) {
///         SettingsSection("Alerts") { SettingsSwitchRow(.approvalPeek, isOn: $isOn) }
///     } picture: {
///         MacTopEdgePicture(…)
///     }
struct SettingsPage<Content: View, Picture: View>: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var scale
    @Environment(\.settingsIsNarrow) private var isNarrow
    @Environment(SettingsWindowModel.self) private var window: SettingsWindowModel?
    private let pane: SettingsPane
    private let content: Content
    private let picture: Picture

    init(
        _ pane: SettingsPane, @ViewBuilder content: () -> Content,
        @ViewBuilder picture: () -> Picture
    ) {
        self.pane = pane
        self.content = content()
        self.picture = picture()
    }

    private var hasPicture: Bool { Picture.self != EmptyView.self }

    var body: some View {
        let isPinned =
            hasPicture && SettingsPageLayout.pinsPicture(isNarrow: isNarrow, scale: scale)
        VStack(spacing: 0) {
            SettingsPageHeader(title: pane.title, summary: pane.summary)
            if isPinned {
                picture.padding(
                    EdgeInsets(
                        top: 0, leading: SettingsPageLayout.inset, bottom: 10,
                        trailing: SettingsPageLayout.inset))
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: SettingsPageLayout.sectionSpacing) {
                        if hasPicture, !isPinned { picture }
                        content
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    // Room for the "Preview" mark on the edge of a picture.
                    .padding(
                        EdgeInsets(
                            top: hasPicture && !isPinned ? 9 : 0,
                            leading: SettingsPageLayout.inset, bottom: 18,
                            trailing: SettingsPageLayout.inset))
                }
                .onChange(of: window?.reveal, initial: true) { _, reveal in
                    guard let reveal, reveal.row.info.page == pane else { return }
                    // After Advanced is open and a new page has its rows.
                    Task { proxy.scrollTo(reveal.row, anchor: .center) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(theme.palette.appBackground)
    }
}

extension SettingsPage where Picture == EmptyView {
    init(_ pane: SettingsPane, @ViewBuilder content: () -> Content) {
        self.init(pane, content: content, picture: { EmptyView() })
    }
}

/// The `Section`s of a page that has no new rows yet, in the look of the
/// Appearance page. A page can have these and new sections together.
struct SettingsFormSections<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Form { content }.formStyle(CustomizeFormStyle(scrolls: false))
    }
}
