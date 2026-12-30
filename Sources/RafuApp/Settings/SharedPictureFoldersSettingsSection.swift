import SwiftUI

/// Settings ▸ Ensemble ▸ Pictures in Chat: the folders whose pictures the chat
/// shows with no question. This page only shows and removes them.
struct SharedPictureFoldersSettingsSection: View {
    @Environment(\.rafuTheme) private var theme
    let list: ChatSharedFolderList

    var body: some View {
        SettingsSection(SettingsRowID.sharedPictureFolders.info.section) {
            SettingsRow(
                .sharedPictureFolders,
                text: EnsembleSettingsPresentation.sharedPictureFolders(
                    isEmpty: list.folders.isEmpty),
                control: { EmptyView() }, actions: { EmptyView() },
                below: {
                    if !list.folders.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(list.folders, id: \.self, content: row)
                        }
                    }
                })
        }
    }

    private func row(_ folder: String) -> some View {
        let name = ChatSharedFolderText.short(folder)
        return HStack(spacing: 10) {
            Text(verbatim: name)
                .font(.rafu(12, design: .monospaced))
                .foregroundStyle(theme.palette.textPrimary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(folder)
            Spacer(minLength: 8)
            RafuIconButton(
                "Remove \(name)", icon: "trash", tooltip: "Remove this folder", size: 24,
                iconSize: 12
            ) { list.remove(folder) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Folder \(name)")
    }
}
