import SwiftUI

/// Settings › General › Markdown: where a pasted or dropped image is stored,
/// relative to the Markdown document. Read at paste time by
/// `CodeEditorView.Coordinator` through `MarkdownImageFolder.storedTemplate()`.
struct MarkdownImageSettingsSection: View {
    @AppStorage(MarkdownImageFolder.defaultsKey) private var folderTemplate =
        MarkdownImageFolder.defaultTemplate
    @State private var preview = SettingsPreviewModel()

    var body: some View {
        let isValid = MarkdownImageFolder.isValid(
            template: MarkdownImageFolder.used(folderTemplate))
        SettingsSection(SettingsRowID.imageFolder.info.section, picturePlace: .beside) {
            SettingsRow(
                .imageFolder, text: isValid ? GeneralSettingsPresentation.imageFolder : nil,
                control: {
                    SettingsFormField(
                        title: SettingsRowID.imageFolder.title,
                        prompt: MarkdownImageFolder.defaultTemplate, text: $folderTemplate
                    )
                    .rafuFrame(width: 136)
                    .onSubmit { preview.changed(.imageFolder) }
                }, actions: {},
                below: {
                    if !isValid {
                        SettingsWarningLine(text: GeneralSettingsPresentation.imageFolderRefused)
                    }
                })
        } picture: {
            MarkdownImagePicture(template: folderTemplate)
        }
        .environment(preview)
    }
}
