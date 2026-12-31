import RafuCore
import SwiftUI

/// Why a message is not in the terminal yet: a mark, the words, and after 8
/// seconds how long it waits.
struct ChatWaitingLine: View {
    let delivery: ChatDelivery
    /// The name of the agent's program.
    let program: String
    /// When the message was sent.
    let since: Date?
    @Environment(\.rafuTheme) private var theme
    @Environment(\.chatStyle) private var style

    /// A shorter wait shows no time.
    nonisolated static let quietSeconds: TimeInterval = 8

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if delivery.isMoving {
                AgentActivityGlyph(status: .working, size: 9, tint: style.statusMark(.working))
            } else {
                Image(systemName: delivery.symbol)
                    .foregroundStyle(style.mark(delivery.tone))
            }
            // The gap belongs to the time, so a line with no time ends at the edge.
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(delivery.words(program: program))
                    .foregroundStyle(theme.palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if delivery.isMoving, let since {
                    TimelineView(.periodic(from: since, by: 1)) { context in
                        if let time = Self.time(context.date.timeIntervalSince(since)) {
                            Text(time)
                                .foregroundStyle(theme.palette.textMuted)
                                .monospacedDigit()
                                .fixedSize()
                                .padding(.leading, 6)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(delivery.words(program: program))
    }

    /// "12 s" or "1 min 5 s".
    nonisolated static func time(_ seconds: TimeInterval) -> String? {
        guard seconds >= quietSeconds else { return nil }
        let count = Int(seconds)
        return count < 60 ? "\(count) s" : "\(count / 60) min \(count % 60) s"
    }
}
