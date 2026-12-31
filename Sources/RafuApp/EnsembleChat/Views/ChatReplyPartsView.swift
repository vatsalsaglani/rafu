import MarkdownUI
import RafuCore
import SwiftUI

/// A reply with views: its text and its blocks, in the order of the reply.
struct ChatReplyPartsView: View {
    let parts: [ChatReplyPart]
    /// With `.off`, a block shows as the text of the agent. Its pictures in Markdown
    /// stay pictures.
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
    /// The files of the reply. Nil shows the words of a `show` block.
    var files: ChatSharedSource?
    var blocks: [Int: ChatReplyFiles.Block] = [:]
    /// The `show` blocks whose files the chat shows already, above the reply.
    var shownAbove: Set<Int> = []
    /// The views that Rafu asked the agent to write again.
    var viewCheck: ChatViewCheckState?
    /// The agent writes the wrong views again now.
    var isWritingAgain = false
    /// Nil: no button.
    var askToFix: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The parts have no id, and one reply never changes its order.
            ForEach(parts.indices, id: \.self) { index in
                part(parts[index], at: index)
                    .transformEnvironment(\.chatReplyQuoting) { $0?.spot.part = index }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reply of \(agentName)")
    }

    @ViewBuilder
    private func part(_ part: ChatReplyPart, at index: Int) -> some View {
        switch part {
        case .text(let text):
            ChatReplyText(text: text, files: files).textSelection(.enabled)
        case .view(_, let source) where views == .off,
            .notAView(let source, _, _) where views == .off:
            ChatReplyText(text: source).textSelection(.enabled)
        case .view(let block, let source):
            if shownAbove.contains(index) {
                ChatShownAboveLine(title: block.title)
            } else if let files, let shown = blocks[index] {
                ChatSharedFilesRow(
                    source: files, range: shown.range, title: block.title,
                    droppedCount: shown.droppedCount)
            } else if let row = rich?(block, source, views.look(for: block.look), index) {
                row
            } else {
                ChatViewBlockView(
                    block, source: source,
                    firstSource: viewCheck?.firstText(ofBlock: number(index)),
                    look: views.look(for: block.look), agentName: agentName,
                    program: program, choice: choice(block), isNew: isNew, openLink: openLink,
                    openFile: openFile, choose: choose.map { choose in { choose($0, block) } })
            }
        case .notAView(let source, let reason, let line):
            if isWritingAgain, isAsked(number(index), reason) {
                ChatViewWrittenAgain(source: source, agentName: agentName)
            } else {
                ChatWrongBlockView(
                    source: source,
                    reason: isWriting && reason == .noEndLine ? nil : reason.message, line: line,
                    isSecond: viewCheck?.firstText(ofBlock: number(index)) != nil,
                    agentName: agentName, askToFix: index == lastWrong ? askToFix : nil)
            }
        }
    }

    /// The number of a block in the reply, from 1.
    private func number(_ index: Int) -> Int {
        parts[...index].count { if case .text = $0 { false } else { true } }
    }

    /// The note does not name each wrong block: see `ChatViewCheckNote`.
    private func isAsked(_ block: Int, _ reason: ChatViewBlockError) -> Bool {
        if case .asked(let blocks)? = viewCheck { return blocks.contains(block) }
        return reason != .tooManyViews
    }

    /// One message is about all wrong blocks, so only the last one has the button.
    private var lastWrong: Int? {
        parts.lastIndex { if case .notAView = $0 { true } else { false } }
    }
}

/// A wrong block while the agent writes it again: one quiet line, because nothing
/// is for the user to do. The text is behind the source button.
private struct ChatViewWrittenAgain: View {
    let source: String
    let agentName: String
    @State private var isSourceShown = false
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTextSizes) private var sizes

    var body: some View {
        let palette = theme.palette
        let scale = ChatViewMetrics.scale(sizes)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        VStack(alignment: .leading, spacing: 4 * scale) {
            HStack(spacing: 6 * scale) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.chatView(9.5, weight: .medium))
                    .accessibilityHidden(true)
                Text("Rafu asked \(agentName) to write this view again.")
                    .chatViewText(11.5)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                ChatViewToolButton(
                    title: isSourceShown
                        ? "Hide the text" : "Show the text that \(agentName) wrote",
                    icon: .source, isActive: isSourceShown
                ) { isSourceShown.toggle() }
            }
            .foregroundStyle(palette.textSecondary)
            if isSourceShown {
                Text(source)
                    .chatViewCode(spacing: 0.3)
                    .foregroundStyle(palette.textPrimary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(EdgeInsets(top: 6, leading: 10, bottom: 6, trailing: 10))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.appBackground, in: shape)
        .overlay {
            shape.strokeBorder(palette.borderSubtle, lineWidth: 1).allowsHitTesting(false)
        }
        .frame(maxWidth: 620 * scale, alignment: .leading)
        .environment(\.chatView, ChatViewContext.scaled(scale))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("A view that \(agentName) writes again")
    }
}

/// The agent gave the same files with a tool, a few rows above.
private struct ChatShownAboveLine: View {
    let title: String?
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Label(title.map { "\($0): shown above" } ?? "Shown above", systemImage: "arrow.up")
            .font(.rafu(12))
            .foregroundStyle(theme.palette.textSecondary)
            .lineLimit(1)
    }
}

/// The pictures in the text of a reply: a group of its files, or the name of a
/// picture that Rafu does not load.
struct ChatReplyImageProvider: ImageProvider {
    let files: ChatSharedSource?
    let isPressable: Bool

    @ViewBuilder func makeImage(url: URL?) -> some View {
        if let url, let files, let range = ChatReplyPictures.range(of: url),
            range.upperBound <= files.shared.files.count
        {
            ChatSharedFileRows(source: files, range: range)
                .accessibilityElement(children: .contain)
        } else {
            AgentPictureLinkProvider(isPressable: isPressable).makeImage(url: url)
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
    /// The agent wrote the block a second time already.
    var isSecond = false
    var agentName = "the agent"
    /// Nil: no button.
    var askToFix: (() -> Void)?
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
                    Text(
                        isSecond
                            ? "\(agentName) wrote this again, and it is still not a view. \(reason)"
                            : "Not a view, so Rafu shows the text. \(reason)"
                    )
                    .chatViewText(11.5)
                    .foregroundStyle(palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(styled)
                .chatViewCode(spacing: 0.3)
                .foregroundStyle(palette.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let askToFix, reason != nil {
                Button("Ask to fix", action: askToFix)
                    .buttonStyle(RafuSecondaryButtonStyle(compact: true))
                    .help("Ask \(agentName) to write the view again")
                    .accessibilityHint("Asks \(agentName) to write the view again")
                    .padding(.top, 3 * scale)
            }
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
        .environment(\.chatView, .scaled(scale))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(reason == nil ? "A block that the agent writes now" : "A wrong block")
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

extension ChatViewContext {
    /// For the line height of a text outside a view.
    fileprivate static func scaled(_ scale: CGFloat) -> ChatViewContext {
        var context = ChatViewContext()
        context.scale = scale
        return context
    }
}
