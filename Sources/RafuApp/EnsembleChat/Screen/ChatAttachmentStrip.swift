import RafuCore
import SwiftUI

/// The files that a message names, in its bubble.
struct ChatAttachmentNames: View {
    let attachments: [ChatAttachmentRef]
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: RafuMetrics.space1) {
            ForEach(attachments, id: \.self) { attachment in
                Label(
                    (attachment.path as NSString).lastPathComponent,
                    systemImage: attachment.kind == .image ? "photo" : "doc"
                )
                .help(attachment.path)
            }
        }
        .foregroundStyle(theme.palette.textSecondary)
    }
}
