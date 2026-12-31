import SwiftUI

/// A menu for long names, for example a microphone or a model. It looks like
/// `CustomizeMenu` and shows more of the name.
struct SettingsNameMenu: View {
    @Environment(\.rafuTheme) private var theme
    @RafuScaled(22) private var height
    let title: String
    let items: [AppearanceChoiceItem]
    let selection: String
    /// The name to show when `selection` is not an item. No item then has the
    /// check mark, so each item can be selected.
    var otherTitle = ""
    var hint = ""
    /// Items of another kind above the others, with a title for each kind.
    var group: (title: String, items: [AppearanceChoiceItem], otherTitle: String)?
    let select: (String) -> Void

    var body: some View {
        let current =
            ((group?.items ?? []) + items).first { $0.raw == selection }?.title ?? otherTitle
        Menu {
            Picker(title, selection: Binding(get: { selection }, set: { select($0) })) {
                if let group {
                    Section(group.title) { rows(group.items) }
                    Section(group.otherTitle) { rows(items) }
                } else {
                    rows(items)
                }
            }
            .labelsHidden()
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 6) {
                Text(current).font(.rafu(12)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.rafu(9, weight: .semibold))
            }
            .foregroundStyle(theme.palette.textPrimary)
            .padding(.horizontal, 8)
            .rafuFrame(minWidth: 96, maxWidth: 210)
            .frame(height: height)
            .background(theme.palette.hover, in: .rect(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .help(current)
        .accessibilityLabel(title)
        .accessibilityValue(current)
        .accessibilityHint(hint)
    }

    private func rows(_ items: [AppearanceChoiceItem]) -> some View {
        ForEach(items, id: \.raw) { Text($0.title).tag($0.raw) }
    }
}

/// A warning below a row: an icon and words.
struct SettingsWarningLine: View {
    @Environment(\.rafuTheme) private var theme
    var symbol = "exclamationmark.triangle"
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(theme.palette.warning)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(theme.palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.rafu(11.5))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
