import SwiftUI

/// A few files and the status bar, with the real icons and the real rule for
/// their colour (`FileIconMonochrome`).
nonisolated struct FilesDescription: Hashable, Sendable {
    struct File: Hashable, Sendable, Identifiable {
        let name: String
        let icon: FileIconProvider.Icon
        let tint: FileIconProvider.Tint
        let isSelected: Bool
        let gitLetter: String?

        var id: String { name }
    }

    let showsColours: Bool
    let showsMemory: Bool
    let files: [File]

    init(showsColours: Bool, showsMemory: Bool) {
        self.showsColours = showsColours
        self.showsMemory = showsMemory
        files = ["Package.swift", "README.md", "theme.css", "main.ts"].map { name in
            let icon = FileIconProvider.fileIcon(named: name)
            let isSelected = name == "README.md"
            return File(
                name: name, icon: icon,
                tint: FileIconMonochrome.tint(
                    icon, coloured: showsColours, isSelected: isSelected),
                isSelected: isSelected, gitLetter: name == "Package.swift" ? "M" : nil)
        }
    }

    /// An invented size, in the words of the status bar.
    static let memory = MemoryChipPresentation.label(MemorySettling(), live: 142_000_000)

    var result: String {
        (showsColours
            ? "Each file type has its colour in the Files list and in tabs. "
            : "File icons are quiet. Git state and selection keep their colour and letter. ")
            + (showsMemory
                ? "The status bar shows the memory that Rafu uses."
                : "The status bar does not show memory.")
    }
}

struct FilesPicture: View {
    @Environment(SettingsPreviewModel.self) private var preview: SettingsPreviewModel?
    let showsColours: Bool
    let showsMemory: Bool

    var body: some View {
        let description = FilesDescription(
            showsColours: preview?.flag(.colouredFileIcons, showsColours) ?? showsColours,
            showsMemory: preview?.flag(.processMemory, showsMemory) ?? showsMemory)
        SettingsPicture(result: description.result) { FilesDrawing(description: description) }
    }
}

struct FilesDrawing: View {
    @Environment(\.rafuTheme) private var theme
    let description: FilesDescription

    var body: some View {
        VStack(spacing: 7) {
            VStack(spacing: 1) {
                ForEach(description.files) { file in
                    HStack(spacing: 6) {
                        FileIconView(icon: file.icon, size: 12, isSelected: file.isSelected)
                        Text(file.name).foregroundStyle(theme.palette.textPrimary).lineLimit(1)
                        Spacer(minLength: 4)
                        if let letter = file.gitLetter {
                            Text(letter).fontWeight(.semibold)
                                .foregroundStyle(theme.palette.gitModified)
                        }
                    }
                    .font(.rafu(11.5))
                    .padding(EdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6))
                    .background(
                        file.isSelected ? theme.palette.selection : .clear,
                        in: .rect(cornerRadius: 5, style: .continuous))
                }
            }
            .environment(\.rafuColouredFileIcons, description.showsColours)
            statusBar
        }
    }

    /// The items of `WorkspaceStatusBar`.
    private var statusBar: some View {
        HStack(spacing: 6) {
            Label("Local", systemImage: "internaldrive")
            Label("main", systemImage: "arrow.triangle.branch")
            Spacer(minLength: 2)
            if description.showsMemory {
                Label(FilesDescription.memory, systemImage: "memorychip")
                    .foregroundStyle(theme.palette.textPrimary)
            }
            Image(systemName: "memorychip")
            Image(systemName: "gearshape")
        }
        .labelStyle(FilesStatusLabelStyle())
        .font(.rafu(10.5))
        .foregroundStyle(theme.palette.textSecondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .padding(.horizontal, 6)
        .rafuFrame(height: 20)
        .background(theme.palette.elevatedBackground, in: .rect(cornerRadius: 5))
        .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(theme.palette.borderSubtle) }
    }
}

private struct FilesStatusLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
            configuration.title
        }
    }
}

/// Where a dropped image goes, and the text in the Markdown file. The rules
/// are those of the paste (`MarkdownImageFolder`).
nonisolated struct MarkdownImageDescription: Hashable, Sendable {
    static let document = "notes/plan.md"
    /// "notes/assets/image.png". `nil`: Rafu refuses the folder.
    let stored: String?
    let link: String

    /// - Parameter template: the text of the field, also an empty one.
    init(template: String) {
        guard
            let folder = MarkdownImageFolder.resolve(
                template: MarkdownImageFolder.used(template), documentStem: "plan")
        else {
            stored = nil
            link = "No link"
            return
        }
        stored = "notes/\(folder)/image.png"
        link = MarkdownImagePastePolicy.insertionText(
            relativePaths: [
                MarkdownImageAssetWriter.markdownPath(folder: folder, fileName: "image.png")
            ], atLineStart: true)
    }

    static let refused = "Rafu does not store the image."

    var result: String {
        guard let stored else { return "This folder cannot be used. \(Self.refused)" }
        return "An image that you paste or drop in \(Self.document) is stored as \(stored), "
            + "and Rafu adds the link."
    }
}

struct MarkdownImagePicture: View {
    @Environment(\.rafuTheme) private var theme
    let template: String

    var body: some View {
        let description = MarkdownImageDescription(template: template)
        SettingsPicture(result: description.result) {
            VStack(alignment: .leading, spacing: 3) {
                Text(MarkdownImageDescription.document)
                Text(description.stored ?? MarkdownImageDescription.refused)
                    .foregroundStyle(theme.palette.textPrimary)
                    .padding(.horizontal, 3)
                    .background(
                        description.stored == nil ? .clear : theme.palette.accent.opacity(0.18),
                        in: .rect(cornerRadius: 3))
                Text(description.link)
            }
            .font(.rafu(11, design: .monospaced))
            .foregroundStyle(theme.palette.textSecondary)
            // One height for each folder name.
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(EdgeInsets(top: 6, leading: 7, bottom: 6, trailing: 7))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.palette.appBackground, in: .rect(cornerRadius: 6))
            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(theme.palette.borderSubtle) }
        }
    }
}
