import RafuCore
import SwiftUI

/// The files that a message names, in its bubble: a small picture, or an icon
/// and the name.
struct ChatAttachmentStrip: View {
    let attachments: [ChatAttachmentRef]

    var body: some View {
        MeetingFlowLayout(spacing: RafuMetrics.space2) {
            // A session file of another origin can name one file two times.
            ForEach(attachments.indices, id: \.self) { index in
                ChatAttachmentPicture(attachment: attachments[index]) { preview in
                    ChatAttachmentTile(attachment: attachments[index], preview: preview)
                }
            }
        }
    }
}

/// Loads the small picture of a file for `content`.
struct ChatAttachmentPicture<Content: View>: View {
    let attachment: ChatAttachmentRef
    /// It gets nil until Rafu looked at the file.
    @ViewBuilder let content: (ChatAttachmentPreview?) -> Content
    @State private var loaded: ChatAttachmentPreview?

    var body: some View {
        content(loaded ?? ChatAttachmentThumbnails.shared.cached(attachment))
            .task(id: attachment.path) {
                loaded = nil
                let preview = await ChatAttachmentThumbnails.shared.preview(of: attachment)
                if !Task.isCancelled { loaded = preview }
            }
    }
}

private struct ChatAttachmentTile: View {
    let attachment: ChatAttachmentRef
    let preview: ChatAttachmentPreview?
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Group {
            if case .picture(let picture) = preview {
                VStack(alignment: .leading, spacing: 3) {
                    ChatThumbnailImage(picture: picture, side: ChatAttachmentThumbnails.side)
                    name.frame(maxWidth: ChatAttachmentThumbnails.side, alignment: .leading)
                }
            } else {
                HStack(spacing: 5) {
                    Image(systemName: attachment.kind == .image ? "photo" : "doc")
                        .foregroundStyle(theme.palette.textMuted)
                    name.frame(maxWidth: 220)
                    if isMissing {
                        Text("File not found").foregroundStyle(theme.palette.textMuted)
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(theme.palette.chipBackground))
            }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(theme.palette.textSecondary)
        .fixedSize()
        .help(attachment.path)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            (attachment.kind == .image ? "Picture " : "File ") + attachment.name
                + (isMissing ? ", file not found" : ""))
    }

    private var isMissing: Bool { if case .missing = preview { true } else { false } }

    private var name: some View {
        Text(attachment.name).lineLimit(1).truncationMode(.middle)
    }
}

/// A picture in its own shape, not larger than a square of `side`.
struct ChatThumbnailImage: View {
    let picture: CGImage
    let side: CGFloat
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let scale = min(1, side / CGFloat(max(picture.width, picture.height, 1)))
        Image(decorative: picture, scale: 1)
            .resizable()
            .frame(
                width: max(1, CGFloat(picture.width) * scale),
                height: max(1, CGFloat(picture.height) * scale)
            )
            .clipShape(shape)
            .overlay(shape.strokeBorder(theme.palette.borderSubtle))
    }
}
