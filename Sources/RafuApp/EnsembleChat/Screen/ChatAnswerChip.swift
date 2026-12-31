import RafuCore
import SwiftUI

/// Above the message field: the text there has an answer to a question of the
/// agent.
struct ChatAnswerChip: View {
    /// The question, or the title of the view.
    let title: String
    let source: ChatAnswer.Source
    /// Nil for an agent that is gone.
    let agentName: String?
    let cli: ConductorCLIID?
    let remove: () -> Void
    @Environment(\.chatStyle) private var style
    @Environment(\.rafuTheme) private var theme

    /// For VoiceOver, when an answer comes into the field.
    static let landed = "Your answer is in the message field. It is not sent."

    private var icon: ChatViewIcon {
        if case .view = source { .view } else { .choice }
    }

    private var line: String {
        switch source {
        case .choice: "Answer to its question"
        case .view: "Answer to its view"
        case .sound: "Answer about its sounds"
        }
    }

    private var words: String {
        let name = agentName.map { " of \($0)" } ?? ""
        return "This text has your answer to “\(title)”\(name). You can change it."
    }

    var body: some View {
        let shape = Capsule(style: .circular)
        let tint = style.tint(cli)
        HStack(spacing: 4) {
            HStack(spacing: 4) {
                ChatViewIconImage(icon: icon, size: 11)
                    .foregroundStyle(tint)
                Text(line).lineLimit(1)
            }
            .help(words)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(words)
            Button(action: remove) { RemoveMark() }
                .buttonStyle(.plain)
                .help("Remove the answer")
                .accessibilityLabel("Remove the answer from the message field")
        }
        .font(.rafu(11.5))
        .foregroundStyle(theme.palette.textPrimary)
        .padding(.leading, 7)
        .padding(.trailing, 3)
        .rafuFrame(height: 19)
        .background(shape.fill(style.fill(tint, 0.1)))
        .overlay(
            shape.strokeBorder(tint.opacity(style.isFlat ? 1 : 0.45)).allowsHitTesting(false)
        )
        .accessibilityElement(children: .contain)
    }

    private struct RemoveMark: View {
        @State private var isOver = false
        @Environment(\.rafuTheme) private var theme

        var body: some View {
            Image(systemName: "xmark")
                .font(.rafu(7.5, weight: .semibold))
                .foregroundStyle(isOver ? theme.palette.textPrimary : theme.palette.textSecondary)
                .rafuFrame(width: 15, height: 15)
                .background(Circle().fill(isOver ? theme.palette.hover : .clear))
                .contentShape(.circle)
                .onHover { isOver = $0 }
        }
    }
}
