import RafuCore
import SwiftUI

/// A reply with views: its text and its blocks, in the order of the reply.
struct ChatReplyPartsView: View {
    let parts: [ChatReplyPart]
    /// Not `.off`: then the row shows the text of the agent.
    let views: AppearanceReplyViews
    let agentName: String
    let program: ConductorCLIID?
    let choice: (ChatViewBlock) -> ChatViewChoiceState
    /// The agent still writes the block with no end line.
    var isWriting = false
    var isNew = false
    var openLink: ((URL) -> Void)?
    var openFile: ((String) -> Void)?
    var choose: ((ChatViewBlock.Answer, ChatViewBlock) -> Void)?
    /// Draws a rich view: the block, its text, its look and its place in the reply.
    /// Nil shows the words of the block.
    var rich: ((ChatViewBlock, String, ChatViewLook, Int) -> ChatRichViewRow?)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The parts have no id, and one reply never changes its order.
            ForEach(parts.indices, id: \.self) { part(parts[$0], at: $0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reply of \(agentName)")
    }

    @ViewBuilder
    private func part(_ part: ChatReplyPart, at index: Int) -> some View {
        switch part {
        case .text(let text):
            ChatReplyText(text: text).textSelection(.enabled)
        case .view(let block, let source):
            if let row = rich?(block, source, views.look(for: block.look), index) {
                row
            } else {
                ChatViewBlockView(
                    block, source: source, look: views.look(for: block.look), agentName: agentName,
                    program: program, choice: choice(block), isNew: isNew, openLink: openLink,
                    openFile: openFile, choose: choose.map { choose in { choose($0, block) } })
            }
        case .notAView(let source, let reason, let line):
            ChatWrongBlockView(
                source: source, reason: isWriting && reason == .noEndLine ? nil : reason.message,
                line: line)
        }
    }
}

/// A reply with blocks above the message field of the board: each block shows as
/// its plain text, because a click on the board never takes the keyboard. A rich
/// view has no text in the reply, so one line says where it is.
struct ChatBoardReplyParts: View {
    let parts: [ChatReplyPart]
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTypeScale) private var scale
    @Environment(\.rafuTextSizes) private var sizes
    @Environment(\.rafuSidebar) private var options

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(parts.indices, id: \.self) { part(parts[$0]) }
        }
    }

    @ViewBuilder
    private func part(_ part: ChatReplyPart) -> some View {
        switch part {
        case .text(let text): ChatReplyText(text: text, isOnBoard: true)
        // Off shows the text of the agent.
        case .view(_, let source) where options.replyViews == .off:
            ChatReplyText(text: source, isOnBoard: true)
        case .view(let block, _) where block.kind == .view: richView(block.title)
        case .view(let block, _): Text(block.plainText).font(font).foregroundStyle(color)
        case .notAView(let source, _, _):
            Text(source).font(font.monospaced()).foregroundStyle(color)
        }
    }

    /// One line in the place of a rich view. Nothing here takes a press: the view
    /// is in the chat.
    private func richView(_ title: String?) -> some View {
        HStack(spacing: 6) {
            ChatViewIconImage(icon: .view, size: 13 * max(scale, 1))
                .foregroundStyle(theme.palette.textSecondary)
            Text(title ?? "View")
                .fontWeight(.medium)
                .foregroundStyle(color)
                .lineLimit(1)
                .truncationMode(.tail)
            Text("in Chat")
                .foregroundStyle(theme.palette.textSecondary)
                .fixedSize()
        }
        .font(font)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.map { "View: \($0), in Chat" } ?? "View, in Chat")
    }

    private var color: Color { theme.palette.textPrimary }

    /// The larger one of the interface size and the reading size, as the text.
    private var font: RafuFont {
        13 * scale > sizes.reading.size(13, body: 13) ? .rafu(13) : .rafuReading(13, body: 13)
    }
}

/// A block that is not a view: the text of the agent, with the reason.
struct ChatWrongBlockView: View {
    let source: String
    /// Nil: the agent still writes the block, so nothing is wrong yet.
    let reason: String?
    /// The line of `source` with the fault.
    var line: Int?
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTextSizes) private var sizes

    var body: some View {
        let palette = theme.palette
        let scale = ChatViewMetrics.scale(sizes)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        VStack(alignment: .leading, spacing: 3 * scale) {
            if let reason {
                HStack(alignment: .firstTextBaseline, spacing: 6 * scale) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.chatView(9.5, weight: .medium))
                        .foregroundStyle(palette.warning)
                        .accessibilityHidden(true)
                    Text("Not a view, so Rafu shows the text. \(reason)")
                        .chatViewText(11.5)
                        .foregroundStyle(palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(styled)
                .chatViewCode(spacing: 0.3)
                .foregroundStyle(palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .textSelection(.enabled)
        .padding(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.appBackground, in: shape)
        .overlay {
            shape.strokeBorder(palette.borderStrong, style: .init(lineWidth: 1, dash: [3, 3]))
                .allowsHitTesting(false)
        }
        .frame(maxWidth: 620 * scale, alignment: .leading)
        .environment(\.chatView, context(scale))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(reason == nil ? "A block that the agent writes now" : "A wrong block")
    }

    /// For the line height of the text.
    private func context(_ scale: CGFloat) -> ChatViewContext {
        var context = ChatViewContext()
        context.scale = scale
        return context
    }

    private var styled: AttributedString {
        var text = AttributedString()
        for (index, line) in source.split(separator: "\n", omittingEmptySubsequences: false)
            .enumerated()
        {
            if index > 0 { text += AttributedString("\n") }
            var part = AttributedString(String(line))
            if line.hasPrefix("```") {
                part.foregroundColor = theme.palette.textSecondary
            } else if index == self.line, reason != nil {
                part.underlineStyle = Text.LineStyle(pattern: .dot, color: theme.palette.warning)
            }
            text += part
        }
        return text
    }
}
