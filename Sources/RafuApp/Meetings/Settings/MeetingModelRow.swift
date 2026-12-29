import RafuCore
import SwiftUI

/// One model of the download sheet:
/// name, state, licence with a link, attribution, and one button. State is
/// never colour alone: each state has a symbol and a sentence.
struct MeetingModelRow: View {
    let model: MeetingModelID
    let settings: MeetingsSettingsModel

    private var entry: MeetingModelCatalogEntry { MeetingModelCatalog.entry(for: model) }

    private var row: MeetingModelRowState {
        settings.rowState(for: model)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.displayName).font(.rafu(.headline))
                Spacer(minLength: 8)
                MeetingModelButton(model: model, settings: settings)
            }
            Label(row.text, systemImage: settings.symbol(for: model))
                .font(.rafu(.callout))
                .foregroundStyle(.secondary)
            if let progress = row.progress {
                ProgressView(value: progress)
                    .accessibilityLabel("\(entry.displayName) download")
                    .accessibilityValue(row.text)
            }
            MeetingModelLicence(entry: entry)
            Text(entry.attribution).font(.rafu(.caption)).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
    }

}

/// "Licence: MIT", with a link.
private struct MeetingModelLicence: View {
    let entry: MeetingModelCatalogEntry

    var body: some View {
        HStack(spacing: 4) {
            Text("Licence:").font(.rafu(.caption)).foregroundStyle(.secondary)
            if let url = URL(string: entry.licenseURL) {
                Link(entry.licenseName, destination: url)
                    .buttonStyle(.link)
                    .font(.rafu(.caption))
                    .help("Open the licence of \(entry.displayName)")
            } else {
                Text(entry.licenseName).font(.rafu(.caption)).foregroundStyle(.secondary)
            }
        }
    }
}

/// One model in Settings ▸ Meetings: name, state and button. The licence and
/// the attribution are behind the details button.
struct MeetingModelSettingsRow: View {
    @Environment(\.rafuTheme) private var theme
    let model: MeetingModelID
    let settings: MeetingsSettingsModel
    /// False while a recording or a processing job runs (Remove is not active).
    let canRemove: Bool
    @State private var showsDetails = false

    var body: some View {
        let entry = MeetingModelCatalog.entry(for: model)
        let row = settings.rowState(for: model)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.displayName)
                        .font(.rafu(12.5, weight: .medium))
                        .foregroundStyle(theme.palette.textPrimary)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Image(systemName: settings.symbol(for: model))
                            .foregroundStyle(
                                row.isFailure ? theme.palette.warning : theme.palette.textMuted
                            )
                            .accessibilityHidden(true)
                        Text(row.text).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.rafu(11.5))
                    .foregroundStyle(theme.palette.textSecondary)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 8)
                MeetingModelButton(model: model, settings: settings, canRemove: canRemove)
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                RafuIconButton(
                    "Licence of \(entry.displayName)", icon: "info.circle",
                    tooltip: showsDetails ? "Hide the licence" : "Licence", isActive: showsDetails,
                    size: 24, iconSize: 13
                ) { showsDetails.toggle() }
                .accessibilityValue(showsDetails ? "Open" : "Closed")
            }
            if let progress = row.progress {
                ProgressView(value: progress)
                    .accessibilityLabel("\(entry.displayName) download")
                    .accessibilityValue(row.text)
            }
            if showsDetails {
                VStack(alignment: .leading, spacing: 2) {
                    MeetingModelLicence(entry: entry)
                    Text(entry.attribution).font(.rafu(.caption)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
                .background(theme.palette.hover, in: .rect(cornerRadius: 6, style: .continuous))
            }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .contain)
    }
}

/// The one button of a model. It starts a download only on a click.
private struct MeetingModelButton: View {
    let model: MeetingModelID
    let settings: MeetingsSettingsModel
    var canRemove = true

    private var entry: MeetingModelCatalogEntry { MeetingModelCatalog.entry(for: model) }

    var body: some View {
        if let button = settings.rowState(for: model).button { actionButton(button) }
    }

    @ViewBuilder
    private func actionButton(_ button: MeetingModelRowButton) -> some View {
        switch button {
        case .download:
            Button(button.title) { settings.download(model) }
                .help("Download \(entry.displayName) (\(entry.totalSizeText))")
                .accessibilityLabel("Download \(entry.displayName), \(entry.totalSizeText)")
        case .cancel:
            Button(button.title) { settings.cancelDownload(model) }
                .help("Stop the download of \(entry.displayName)")
                .accessibilityLabel("Cancel the download of \(entry.displayName)")
        case .remove:
            Button(button.title) { settings.pendingRemoval = model }
                .disabled(!canRemove)
                .help(
                    canRemove
                        ? "Remove \(entry.displayName) from this Mac"
                        : "Rafu cannot remove a model while a recording or processing runs."
                )
                .accessibilityLabel("Remove \(entry.displayName)")
        }
    }
}
