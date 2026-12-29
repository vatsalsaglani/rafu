import RafuCore
import SwiftUI

/// The picture of the Meetings page: a table with the three moments of a
/// meeting. The pointer on a choice shows its result before the click.
struct MeetingTimelinePicture: View {
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let settings: MeetingTimelineDescription.Settings

    var body: some View {
        let description = MeetingTimelineDescription(settings.previewed(by: preview))
        SettingsPicture(result: description.result) {
            MeetingTimelineDrawing(
                description: description,
                shownRow: MeetingTimelineDescription.row(of: preview?.shownRow))
        }
    }
}

extension MeetingTimelineDescription.Settings {
    /// The stored values, or the one below the pointer.
    func previewed(by preview: SettingsPreviewModel?) -> Self {
        guard let preview else { return self }
        var result = self
        result.retention = preview.choice(.keepAudio, retention)
        result.writesSummary = preview.flag(.meetingSummary, writesSummary)
        result.agentsRead = preview.flag(.agentsReadMeetings, agentsRead)
        result.voiceReads = preview.flag(.voiceReadsMeetings, voiceReads)
        return result
    }
}

struct MeetingTimelineDrawing: View {
    private typealias Row = MeetingTimelineDescription.Row
    private typealias Moment = MeetingTimelineDescription.Moment

    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var scale
    @Environment(\.settingsIsNarrow) private var isNarrow
    let description: MeetingTimelineDescription
    var shownRow: MeetingTimelineDescription.Row?

    var body: some View {
        // Each place keeps the height of its tallest result.
        let all = description.alternatives
        VStack(alignment: .leading, spacing: 7) {
            if SettingsPageLayout.pinsPicture(isNarrow: isNarrow, scale: scale) {
                table(all)
            } else {
                list(all)
            }
            SettingsSteady(value: description.fact, variants: Array(Set(all.map(\.fact)))) {
                SettingsPictureFact(text: $0)
            }
        }
    }

    private func table(_ all: [MeetingTimelineDescription]) -> some View {
        Grid(alignment: .topLeading, horizontalSpacing: 4, verticalSpacing: 4) {
            GridRow {
                Color.clear.frame(width: 0, height: 0)
                ForEach(Moment.allCases, id: \.self) { heading($0) }
            }
            ForEach(Row.allCases, id: \.self) { row in
                GridRow {
                    label(row)
                        .fixedSize()
                        .frame(maxHeight: .infinity, alignment: .leading)
                    ForEach(Moment.allCases, id: \.self) { cell(row, $0, all) }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Three lists, for a narrow window with the largest text.
    private func list(_ all: [MeetingTimelineDescription]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Moment.allCases, id: \.self) { moment in
                heading(moment).padding(.top, moment == .recording ? 0 : 4)
                ForEach(Row.allCases, id: \.self) { row in
                    HStack(alignment: .top, spacing: 4) {
                        label(row).rafuFrame(width: 104, alignment: .leading)
                        cell(row, moment, all)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func heading(_ moment: MeetingTimelineDescription.Moment) -> some View {
        Text(moment.title)
            .font(.rafu(11, weight: .semibold))
            .foregroundStyle(theme.palette.textSecondary)
            .padding(.horizontal, 2)
    }

    private func label(_ row: MeetingTimelineDescription.Row) -> some View {
        let isShown = row == shownRow
        return Text(row.title)
            .font(.rafu(11.5, weight: isShown ? .semibold : .regular))
            .foregroundStyle(isShown ? theme.palette.textPrimary : theme.palette.textSecondary)
            .padding(EdgeInsets(top: 4, leading: 7, bottom: 4, trailing: 5))
            .overlay(alignment: .leading) {
                if isShown { theme.palette.accent.rafuFrame(width: 2) }
            }
    }

    private func cell(
        _ row: MeetingTimelineDescription.Row, _ moment: MeetingTimelineDescription.Moment,
        _ all: [MeetingTimelineDescription]
    ) -> some View {
        SettingsSteady(
            value: description.cell(row, moment),
            variants: Array(Set(all.map { $0.cell(row, moment) }))
        ) { MeetingTimelineCell(cell: $0) }
    }
}

private struct MeetingTimelineCell: View {
    @Environment(\.rafuTheme) private var theme
    let cell: MeetingTimelineDescription.Cell

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        VStack(alignment: .leading, spacing: 1) {
            if let title = cell.title {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if cell.tone == .leaves { arrow }
                    Text(title).font(.rafu(11.5, weight: .semibold))
                        .foregroundStyle(theme.palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(cell.lines, id: \.self) { line in
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if cell.title == nil, cell.tone == .leaves { arrow }
                    Text(line).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !cell.speakers.isEmpty {
                MeetingFlowLayout(spacing: 4, lineSpacing: 2) {
                    ForEach(cell.speakers, id: \.self) { name in
                        Text(name)
                            .font(.rafu(10.5))
                            .padding(EdgeInsets(top: 1, leading: 6, bottom: 1, trailing: 6))
                            .background(theme.palette.hover, in: .capsule)
                    }
                }
                .padding(.top, 1)
            }
        }
        .font(.rafu(11))
        .foregroundStyle(
            cell.tone == .quiet ? theme.palette.textSecondary : theme.palette.textPrimary
        )
        .padding(EdgeInsets(top: 3, leading: 6, bottom: 4, trailing: 6))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(tint?.opacity(0.14) ?? .clear, in: shape)
        .overlay { shape.strokeBorder(tint?.opacity(0.6) ?? theme.palette.borderSubtle) }
    }

    private var arrow: some View {
        Image(systemName: "arrow.up.right")
            .font(.rafu(9, weight: .semibold))
            .foregroundStyle(theme.palette.info)
    }

    private var tint: Color? {
        switch cell.tone {
        case .quiet: nil
        case .active: theme.palette.accent
        case .leaves: theme.palette.info
        }
    }
}
