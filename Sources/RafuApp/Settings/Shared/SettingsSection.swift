import SwiftUI

/// A titled group of rows on one surface, with an optional line below the
/// title and an optional picture above the rows or beside them.
///
///     SettingsSection("Alerts") {
///         SettingsSwitchRow(.approvalPeek, isOn: $peek)
///         SettingsAdvanced([.floatingPill]) { … }
///     }
struct SettingsSection<Rows: View, Picture: View>: View {
    enum PicturePlace { case above, beside }

    @Environment(\.rafuTheme) private var theme
    @Environment(\.settingsIsNarrow) private var isNarrow
    private let title: String
    private let note: String?
    private let place: PicturePlace
    private let rows: Rows
    private let picture: Picture

    /// - Parameter title: the section of these rows in `SettingsRegistry`.
    ///   Empty: no title.
    init(
        _ title: String, note: String? = nil, picturePlace: PicturePlace = .above,
        @ViewBuilder rows: () -> Rows, @ViewBuilder picture: () -> Picture
    ) {
        self.title = title
        self.note = note
        place = picturePlace
        self.rows = rows()
        self.picture = picture()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if !title.isEmpty {
                Text(title)
                    .font(.rafu(11.5, weight: .semibold))
                    .foregroundStyle(theme.palette.textSecondary)
                    .padding(.horizontal, 5)
                    .accessibilityAddTraits(.isHeader)
            }
            if let note {
                Text(note)
                    .font(.rafu(11.5))
                    .foregroundStyle(theme.palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 5)
            }
            if Picture.self == EmptyView.self {
                group
            } else if place == .beside, !isNarrow {
                HStack(alignment: .top, spacing: 9) {
                    group
                    picture.containerRelativeFrame(.horizontal) { width, _ in width * 0.36 }
                }
            } else {
                picture
                group
            }
        }
    }

    private var group: some View {
        CustomizeRowGroup {
            Group(subviews: rows) { rows in
                let reasons = SettingsReasonLine.shown(rows.map(\.containerValues.settingsReason))
                ForEach(Array(zip(rows, reasons)), id: \.0.id) { row, reason in
                    // One view, so that no hairline comes above the reason. A
                    // value in the environment of a subview does not reach it.
                    VStack(spacing: 0) {
                        row
                        if let reason { SettingsReasonLine(reason: reason) }
                    }
                }
            }
        }
    }
}

extension SettingsSection where Picture == EmptyView {
    init(_ title: String, note: String? = nil, @ViewBuilder rows: () -> Rows) {
        self.init(title, note: note, rows: rows, picture: { EmptyView() })
    }
}

/// The rare rows at the end of a section, closed at first. Never put a row
/// with a risk mark here. The search and the router open the fold.
struct SettingsAdvanced<Rows: View>: View {
    @Environment(\.rafuTheme) private var theme
    @Environment(SettingsWindowModel.self) private var window: SettingsWindowModel?
    @State private var isHovering = false
    private let ids: [SettingsRowID]
    private let rows: Rows

    /// - Parameter ids: the rows that show now, for the count.
    init(_ ids: [SettingsRowID], @ViewBuilder rows: () -> Rows) {
        self.ids = ids
        self.rows = rows()
    }

    var body: some View {
        if let section = ids.first?.info.sectionID {
            let isOpen = window?.openAdvanced.contains(section) == true
            Button {
                window?.toggleAdvanced(section)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.rafu(9.5, weight: .semibold))
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .rafuFrame(width: 12)
                    Text("Advanced · \(ids.count)").font(.rafu(12))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(
                    isHovering ? theme.palette.textPrimary : theme.palette.textSecondary
                )
                .padding(.horizontal, 10)
                .rafuFrame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovering = $0 }
            .accessibilityLabel("Advanced, \(ids.count) setting\(ids.count == 1 ? "" : "s")")
            .accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen { rows }
        }
    }
}
