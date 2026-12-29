import SwiftUI

/// Settings › General › Markdown: where a pasted or dropped image is stored,
/// relative to the Markdown document. Read at paste time by
/// `CodeEditorView.Coordinator` through `MarkdownImageFolder.storedTemplate()`.
struct MarkdownImageSettingsSection: View {
    @Environment(\.rafuTheme) private var theme
    @AppStorage(MarkdownImageFolder.defaultsKey) private var folderTemplate =
        MarkdownImageFolder.defaultTemplate

    var body: some View {
        Section {
            LabeledContent("Image folder") {
                TextField(
                    "Image folder", text: $folderTemplate,
                    prompt: Text("assets").foregroundStyle(theme.palette.textMuted)
                )
                .rafuFrame(width: 200)
            }
            .help(
                "Folder for pasted and dropped images, relative to the Markdown file. ${name} is the file name without its extension."
            )
            .settingsAnchor(.imageFolder)
        } header: {
            Text("Markdown").rafuFormHeader()
        } footer: {
            footer.rafuFormFooter()
        }
    }

    @ViewBuilder
    private var footer: some View {
        if MarkdownImageFolder.isValid(template: folderTemplate)
            || folderTemplate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            Text(
                "Paste or drop an image into a saved Markdown file to store it in this folder beside the file and insert a link. Use ${name}.assets for one folder per file."
            )
        } else {
            Label(
                "Use a relative folder without “..”, for example assets or ${name}.assets.",
                systemImage: "exclamationmark.triangle"
            )
        }
    }
}
