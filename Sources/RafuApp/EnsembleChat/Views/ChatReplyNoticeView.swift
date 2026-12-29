import SwiftUI

/// Why a press in a view did nothing. It goes by itself.
struct ChatReplyNoticeView: View {
    let actions: ChatReplyActions
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        if let notice = actions.notice {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            Button {
                actions.notice = nil
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(theme.palette.warning)
                        .accessibilityHidden(true)
                    Text(notice.message)
                        .foregroundStyle(theme.palette.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.rafu(12))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(theme.palette.elevatedBackground, in: shape)
                .overlay { shape.strokeBorder(theme.palette.borderStrong) }
                .contentShape(shape)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
            .padding(.horizontal, 28)
            .padding(.bottom, 6)
            .task(id: notice.id) {
                AccessibilityNotification.Announcement(notice.message).post()
                do { try await Task.sleep(for: CanvasBoardNotice.lifetime) } catch { return }
                if actions.notice?.id == notice.id { actions.notice = nil }
            }
        }
    }
}
