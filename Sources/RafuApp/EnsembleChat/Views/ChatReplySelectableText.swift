import AppKit
import RafuCore
import SwiftUI

extension EnvironmentValues {
    /// Draws the text of a reply with TextKit 2, so that the user can select across
    /// its paragraphs. Off until the actions on a selection are ready.
    @Entry var chatSelectableReplies = ChatSelectableReplies.isOn
}

nonisolated enum ChatSelectableReplies {
    #if DEBUG
        /// For Rafu Lightning: `defaults write <its id> debug.chatSelectableReplies -bool YES`,
        /// then start it again.
        static let isOn = UserDefaults.standard.bool(forKey: "debug.chatSelectableReplies")
    #else
        static let isOn = false
    #endif
}

/// The Markdown of a reply with one text view for each run of text. A table and a
/// picture stay with MarkdownUI.
struct ChatReplySelectableText: View {
    let text: String
    var files: ChatSharedSource?
    @State private var reader = Reader()
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuTextSizes) private var sizes
    @Environment(\.openURL) private var openURL

    /// Keeps the runs, so that a new drawing of the row does not read the text again.
    private final class Reader {
        private var last: (text: String, runs: [ChatReplyTextRun])?

        func runs(of text: String) -> [ChatReplyTextRun] {
            if let last, last.text == text { return last.runs }
            let runs = ChatReplyTextRun.runs(of: text)
            last = (text, runs)
            return runs
        }
    }

    var body: some View {
        let runs = reader.runs(of: text)
        let size = sizes.reading.size(15, body: 15)
        VStack(alignment: .leading, spacing: 0) {
            // The runs have no id, and a reply only gets more of them.
            ForEach(runs.indices, id: \.self) { index in
                let run = runs[index]
                Group {
                    if run.isText {
                        ChatReplyTextSurface(
                            markdown: run.markdown, size: size, theme: theme,
                            openLink: { openURL($0) })
                    } else {
                        ChatReplyText(text: run.markdown, files: files)
                            .environment(\.chatSelectableReplies, false)
                    }
                }
                .padding(
                    .top, index == 0 ? 0 : ((run.startsWithHeading ? 1.5 : 1) * size).rounded())
            }
        }
    }
}

/// One `ChatReplyTextView`. Its height comes only from `sizeThatFits`, for the width
/// that SwiftUI gives, and never from a later change of the frame.
struct ChatReplyTextSurface: NSViewRepresentable {
    let markdown: String
    let size: CGFloat
    let theme: RafuTheme
    let openLink: (URL) -> Void

    /// Keeps the text and its heights.
    final class Coordinator {
        private var shown: (markdown: String, style: ChatReplyTextStyle, code: SyntaxHighlighter)?
        private var heights: [CGFloat: CGFloat] = [:]
        private var below: CGFloat = 0

        func show(_ surface: ChatReplyTextSurface, in view: ChatReplyTextView) {
            view.openLink = surface.openLink
            let theme = surface.theme
            let style = ChatReplyTextStyle(
                size: surface.size, text: NSColor(theme.palette.textPrimary),
                link: NSColor(theme.palette.info), rule: .separatorColor)
            if let shown, shown.markdown == surface.markdown, shown.style == style,
                shown.code.matches(theme: theme, fileExtension: "", fileName: "")
            {
                return
            }
            let builder = ChatReplyTextBuilder(style: style) { code, language in
                // `build` calls it here, on the main actor.
                nonisolated(unsafe) var colors: NSAttributedString?
                MainActor.assumeIsolated {
                    colors = TreeSitterCodeSyntaxHighlighter.attributedString(
                        code: code, language: language, theme: theme)
                }
                return colors
            }
            view.show(builder.build(surface.markdown))
            shown = (
                surface.markdown, style, SyntaxHighlighter(theme: theme, fileExtension: "")
            )
            heights = [:]
            // The point below the last line that SwiftUI has and TextKit does not.
            below = view.textStorage.map(ChatReplyFonts.extra(belowLast:)) ?? 0
        }

        func height(_ width: CGFloat, of view: ChatReplyTextView) -> CGFloat {
            if let height = heights[width] { return height }
            let height = view.height(width: width) + below
            heights[width] = height
            return height
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> ChatReplyTextView { ChatReplyTextView.make() }

    func updateNSView(_ view: ChatReplyTextView, context: Context) {
        context.coordinator.show(self, in: view)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsView: ChatReplyTextView, context: Context
    ) -> CGSize? {
        context.coordinator.show(self, in: nsView)
        let proposed = proposal.width ?? .infinity
        let width = proposed.isFinite ? max(proposed, Self.leastWidth) : Self.idealWidth
        return CGSize(width: width, height: context.coordinator.height(width, of: nsView))
    }

    /// A stack asks for the size at the width 0 too, which is a layout with one letter
    /// on each line.
    private static let leastWidth: CGFloat = 60
    private static let idealWidth: CGFloat = 620
}
