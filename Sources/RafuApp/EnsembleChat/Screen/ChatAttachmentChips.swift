import RafuCore
import SwiftUI

/// The files of the message that the user writes now. Tab goes to a chip, and
/// Delete removes it.
struct ChatAttachmentChips: View {
    let model: ChatScreenModel
    /// Puts the keyboard back in the message field after the last chip went.
    let focusField: () -> Void
    @FocusState private var focused: ChatAttachmentRef?

    var body: some View {
        MeetingFlowLayout(spacing: 6) {
            ForEach(model.attachments, id: \.self) { attachment in
                ChatAttachmentChip(attachment: attachment, isFocused: focused == attachment) {
                    remove(attachment)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($focused, equals: attachment)
                .onKeyPress(keys: [.delete, .deleteForward]) { _ in
                    remove(attachment)
                    return .handled
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Attached files")
    }

    /// The keyboard goes to the next chip, else to the one before.
    private func remove(_ attachment: ChatAttachmentRef) {
        let hadFocus = focused == attachment
        let index = model.attachments.firstIndex(of: attachment) ?? 0
        model.removeAttachment(attachment)
        guard hadFocus else { return }
        if model.attachments.isEmpty {
            focusField()
        } else {
            focused = model.attachments[min(index, model.attachments.count - 1)]
        }
    }
}

private struct ChatAttachmentChip: View {
    static let pictureSide: CGFloat = 26

    let attachment: ChatAttachmentRef
    let isFocused: Bool
    let remove: () -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: RafuMetrics.radiusControl, style: .continuous)
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                ChatAttachmentPicture(attachment: attachment) { preview in
                    Group {
                        if case .picture(let picture) = preview {
                            ChatThumbnailImage(picture: picture, side: Self.pictureSide)
                        } else {
                            Image(systemName: attachment.kind == .image ? "photo" : "doc")
                                .font(.system(size: 13))
                                .foregroundStyle(theme.palette.textMuted)
                        }
                    }
                    .frame(width: Self.pictureSide, height: Self.pictureSide)
                }
                Text(attachment.name)
                    .foregroundStyle(theme.palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 180)
                if let size = ChatAttachmentIntake.size(attachment) {
                    Text(size).foregroundStyle(theme.palette.textMuted).monospacedDigit()
                }
                if ChatAttachmentIntake.isLarge(attachment) {
                    ChatTag(text: "Large", symbol: "exclamationmark.triangle", tone: .warning)
                        .help("The agent can need much time and many tokens to read this file.")
                }
            }
            .help(attachment.path)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            Button("Remove \(attachment.name)", systemImage: "xmark", action: remove)
                .buttonStyle(RafuIconButtonStyle(size: 18, iconSize: 9))
                .help("Remove this file from the message")
        }
        .font(.system(size: 12))
        .fixedSize()
        .padding(.leading, 4)
        .padding(.trailing, 5)
        .padding(.vertical, 3)
        .background(shape.fill(theme.palette.chipBackground))
        .overlay(
            shape.strokeBorder(
                isFocused ? theme.palette.focusRing : theme.palette.borderSubtle,
                lineWidth: isFocused ? 1.5 : 1))
    }

    private var label: String {
        [
            (attachment.kind == .image ? "Picture " : "File ") + attachment.name,
            ChatAttachmentIntake.size(attachment),
            ChatAttachmentIntake.isLarge(attachment) ? "large file" : nil,
        ].compactMap(\.self).joined(separator: ", ")
    }
}
