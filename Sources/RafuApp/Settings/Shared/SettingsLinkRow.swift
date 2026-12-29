import SwiftUI

/// A setting that has its home on another page: its value now, and a button
/// that goes to it. It has no switch, so each setting has one home. Read
/// `value` from the store that the home row uses.
///
///     SettingsLinkRow(.agentsReadMeetings, value: isOn ? "On" : "Off")
struct SettingsLinkRow<Actions: View>: View {
    @Environment(\.rafuTheme) private var theme
    @RafuScaled(31) private var minimumHeight
    private let home: SettingsRowID
    private let title: String
    private let value: String
    private let actions: Actions

    /// - Parameter actions: for example "Ask macOS" for a permission.
    init(
        _ home: SettingsRowID, title: String? = nil, value: String,
        @ViewBuilder actions: () -> Actions = { EmptyView() }
    ) {
        self.home = home
        self.title = title ?? home.title
        self.value = value
        self.actions = actions()
    }

    var body: some View {
        let page = home.info.page
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.rafu(13)).foregroundStyle(theme.palette.textPrimary)
                    Text(value)
                        .font(.rafu(10.5, weight: .medium))
                        .foregroundStyle(theme.palette.textPrimary)
                        .padding(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
                        .overlay { Capsule().strokeBorder(theme.palette.borderSubtle) }
                }
                Text("This setting is in \(page.title).")
                    .font(.rafu(11.5))
                    .foregroundStyle(theme.palette.textSecondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            actions
            RafuIconButton(
                "Show \(title) in \(page.title)", icon: "chevron.right",
                tooltip: "Show in \(page.title)", size: 24, iconSize: 11
            ) { SettingsPaneRouter.shared.request(page, row: home) }
        }
        .padding(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 8))
        .frame(maxWidth: .infinity, minHeight: minimumHeight, alignment: .leading)
    }
}
