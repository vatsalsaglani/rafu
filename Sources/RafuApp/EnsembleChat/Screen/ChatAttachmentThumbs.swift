import RafuCore
import SwiftUI

/// The small numbered pictures of a message: below the text in the message
/// field, and below the bubble of a sent message.
struct ChatAttachmentThumbs: View {
    /// What the message field can do with a file. Nil in the conversation.
    struct Editing {
        let remove: (ChatAttachmentRef) -> Void
        /// Puts the keyboard back in the field after the last file went.
        let focusField: () -> Void
    }

    let attachments: [ChatAttachmentRef]
    var editing: Editing?
    @FocusState private var focused: ChatAttachmentRef?
    @State private var opened: ChatAttachmentRef?
    @State private var pointed: ChatAttachmentRef?

    var body: some View {
        MeetingFlowLayout(spacing: 6) {
            ForEach(attachments, id: \.self) { attachment in
                thumb(attachment)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Attached files")
    }

    private func thumb(_ attachment: ChatAttachmentRef) -> some View {
        Button {
            toggle(attachment)
        } label: {
            ChatAttachmentPicture(attachment: attachment) { preview in
                ChatAttachmentThumb(
                    attachment: attachment, preview: preview, isFocused: focused == attachment)
            }
        }
        .buttonStyle(.plain)
        .focusable()
        .focusEffectDisabled()
        .focused($focused, equals: attachment)
        .onKeyPress(keys: [.space, .return]) { _ in
            toggle(attachment)
            return .handled
        }
        .onKeyPress(.escape) {
            guard opened != nil else { return .ignored }
            opened = nil
            return .handled
        }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            guard editing != nil else { return .ignored }
            remove(attachment)
            return .handled
        }
        .onHover { isOver in
            if isOver {
                pointed = attachment
            } else if pointed == attachment {
                pointed = nil
                opened = nil
            }
        }
        .onChange(of: focused) { old, _ in if old == attachment { opened = nil } }
        .contextMenu {
            Button("Show Attachment") { opened = attachment }
            if editing != nil {
                Button("Remove from Message") { remove(attachment) }
            }
        }
        .background(
            ChatAttachmentPopoverAnchor(
                attachment: attachment,
                reason: opened == attachment ? .action : pointed == attachment ? .pointer : nil))
    }

    private func toggle(_ attachment: ChatAttachmentRef) {
        opened = opened == attachment ? nil : attachment
    }

    /// The keyboard goes to the next file, else to the one before.
    private func remove(_ attachment: ChatAttachmentRef) {
        guard let editing else { return }
        let hadFocus = focused == attachment
        let index = attachments.firstIndex(of: attachment) ?? 0
        let rest = attachments.filter { $0 != attachment }
        (opened, pointed) = (nil, nil)
        editing.remove(attachment)
        guard hadFocus else { return }
        if rest.isEmpty {
            editing.focusField()
        } else {
            focused = rest[min(index, rest.count - 1)]
        }
    }
}

/// One small square with the number of the file.
private struct ChatAttachmentThumb: View {
    let attachment: ChatAttachmentRef
    let preview: ChatAttachmentPreview?
    let isFocused: Bool
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style
    @RafuScaled(32) private var side

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        Group {
            if case .picture(let picture) = preview {
                Image(decorative: picture, scale: 1).resizable().scaledToFill()
            } else {
                Image(systemName: symbol)
                    .font(.rafu(13))
                    .foregroundStyle(theme.palette.textMuted)
                    // The number has the corner.
                    .padding(.trailing, 6)
                    .padding(.bottom, 4)
            }
        }
        .frame(width: side, height: side)
        .background(theme.palette.hover)
        .overlay(alignment: .topLeading) {
            if ChatAttachmentIntake.isLarge(attachment) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.rafu(8))
                    .foregroundStyle(style.mark(.warning))
                    .padding(2)
                    .background(theme.palette.elevatedBackground)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if let number = attachment.number {
                Text(number, format: .number.grouping(.never))
                    .font(.rafu(10, weight: .semibold))
                    .foregroundStyle(theme.palette.textPrimary)
                    .padding(.horizontal, 3)
                    .rafuFrame(minWidth: 14, minHeight: 14)
                    .background(
                        UnevenRoundedRectangle(topLeadingRadius: 5)
                            .fill(theme.palette.elevatedBackground))
            }
        }
        .clipShape(shape)
        .overlay(
            shape.strokeBorder(
                isFocused ? theme.palette.focusRing : theme.palette.borderSubtle,
                lineWidth: isFocused ? 1.5 : 1)
        )
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Shows the attachment")
    }

    private var isMissing: Bool { if case .missing = preview { true } else { false } }

    private var symbol: String {
        isMissing ? "questionmark.folder" : attachment.kind == .image ? "photo" : "doc"
    }

    /// "Image 1, pasted picture, 205 KB"
    private var label: String {
        [
            attachment.token?.name,
            attachment.name.hasPrefix("pasted-")
                ? "pasted picture" : attachment.name,
            ChatAttachmentIntake.size(attachment),
            ChatAttachmentIntake.isLarge(attachment) ? "large file" : nil,
            isMissing ? "file not found" : nil,
        ].compactMap(\.self).joined(separator: ", ")
    }
}
