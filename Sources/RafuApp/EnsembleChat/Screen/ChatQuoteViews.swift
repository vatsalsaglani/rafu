import RafuCore
import SwiftUI

/// The three actions at a selection in a reply. None of them sends.
struct ChatSelectionBar: View {
    let model: ChatScreenModel
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let hasKeys = model.selection.block != nil
        HStack(spacing: 2) {
            ForEach(ChatQuoteAction.allCases, id: \.self) { action in
                RafuIconButton(
                    action.title, icon: action.icon, tooltip: action.title,
                    shortcut: hasKeys ? action.key : nil, size: 27, iconSize: 13.5
                ) { model.perform(action) }
                .padding(.trailing, hasKeys ? 7 : 0)
                .overlay(alignment: .bottomTrailing) {
                    if hasKeys {
                        Text(action.key)
                            .font(.rafu(9, weight: .bold, design: .monospaced))
                            .foregroundStyle(theme.palette.textPrimary)
                            .padding(.trailing, 2)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .padding(3)
        .chatFloatSurface(radius: 10, isStill: hasKeys)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selected text")
    }
}

/// The number of a quote, in the margin at its text. A press opens its comment.
struct ChatQuoteNumberButton: View {
    let number: Int
    let model: ChatScreenModel
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Button {
            model.openComment(of: number)
        } label: {
            ChatQuoteNumber(number: number, isRound: true)
                .padding(1.5)
                .background(Capsule(style: .circular).fill(theme.palette.editorBackground))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Quote \(number): open the comment")
        .accessibilityLabel("Quote \(number) in the message")
        .accessibilityHint("Opens the comment")
    }
}

/// `1` on the accent colour.
struct ChatQuoteNumber: View {
    let number: Int
    var isRound = false
    /// In a sent message the number is quiet.
    var isQuiet = false
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        Text(number, format: .number.grouping(.never))
            .font(.rafu(10.5, weight: .bold, design: .monospaced))
            .foregroundStyle(isQuiet ? theme.palette.textPrimary : theme.palette.onAccent)
            .padding(.horizontal, 3)
            .rafuFrame(minWidth: 16, minHeight: 16)
            .background(
                RoundedRectangle(cornerRadius: isRound ? 8 : 5, style: .continuous)
                    .fill(theme.palette.accent.opacity(isQuiet ? 0.2 : 1)))
    }
}

/// The comment below the selected text. Return puts the quote and the comment in the
/// message field; Escape changes nothing.
struct ChatCommentCard: View {
    let card: ChatReplySelection.Card
    let model: ChatScreenModel
    @State private var text: String
    @State private var handle = ChatMessageFieldHandle()
    @State private var isFocused = false
    @Environment(\.rafuTheme) private var theme

    init(card: ChatReplySelection.Card, model: ChatScreenModel) {
        self.card = card
        self.model = model
        _text = State(initialValue: model.selection.comment)
    }

    var body: some View {
        let palette = theme.palette
        let field = RoundedRectangle(cornerRadius: 7, style: .continuous)
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                ChatQuoteNumber(number: model.number(of: card))
                Text(model.start(of: card))
                    .font(.rafu(11.5))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .accessibilityElement(children: .combine)
            ChatMessageField(
                text: $text, prompt: "Write a comment", handle: handle, label: "Comment",
                press: { key in
                    switch key {
                    case .submit:
                        model.putComment(text)
                        return true
                    case .escape:
                        model.closeComment()
                        return true
                    case .up, .down, .tab: return false
                    }
                },
                take: { _ in false }, focusChanged: { isFocused = $0 }, dropChanged: { _ in }
            )
            .padding(.horizontal, 7)
            .padding(.vertical, 5)
            .rafuFrame(minHeight: 46, alignment: .top)
            .background(field.fill(palette.editorBackground))
            .overlay(
                field.strokeBorder(isFocused ? palette.accent : palette.borderSubtle)
                    .allowsHitTesting(false))
            HStack(spacing: 2) {
                Text("Return puts it in the message")
                    .font(.rafu(11))
                    .foregroundStyle(palette.textMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityHidden(true)
                Spacer(minLength: 2)
                if card.number != nil {
                    RafuIconButton(
                        "Remove the comment", icon: "trash",
                        tooltip: "Remove the quote and its comment", size: 24, iconSize: 11
                    ) { model.removeComment() }
                } else {
                    RafuIconButton(
                        "Close", icon: "xmark", tooltip: "Close with no change", shortcut: "Esc",
                        size: 24, iconSize: 10
                    ) { model.closeComment() }
                }
                Button {
                    model.putComment(text)
                } label: {
                    Image(systemName: "checkmark")
                        .font(.rafu(11, weight: .bold))
                        .foregroundStyle(palette.onAccent)
                        .rafuFrame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(palette.accent)
                        )
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Put in the message (Return)")
                .accessibilityLabel("Put in the message")
            }
        }
        .padding(EdgeInsets(top: 7, leading: 8, bottom: 6, trailing: 8))
        .rafuFrame(width: 248)
        .chatFloatSurface(radius: 10)
        // Not the text below it.
        .contentShape(.rect)
        .onTapGesture { handle.focus() }
        .onAppear { handle.focus() }
        .onChange(of: text) { model.selection.comment = text }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Comment on quote \(model.number(of: card))")
        .accessibilityAddTraits(.isModal)
    }
}

/// The quotes of the message, above the text field: the number and the start of each.
struct ChatQuoteStrip: View {
    let model: ChatScreenModel
    /// False on the board: the reply is not there.
    let canShow: Bool
    let focusField: () -> Void
    private static let mostRows = 4
    @RafuScaled(27) private var rowHeight

    var body: some View {
        let quotes = model.quotes.quotes
        let rows = VStack(spacing: 4) {
            ForEach(quotes, id: \.number) { quote in
                ChatQuoteRow(
                    quote: quote, isHot: model.selection.hot == quote.number,
                    show: canShow && model.selection.places[quote.number] != nil
                        ? { model.showQuote(quote.number) } : nil,
                    remove: {
                        model.removeQuote(quote)
                        if model.quotes.quotes.isEmpty { focusField() }
                    }
                )
                .onHover { model.pointAtQuote(quote.number, isOver: $0) }
            }
        }
        Group {
            if quotes.count > Self.mostRows {
                // Half of a row more shows that the list goes on.
                ScrollView { rows }
                    .frame(height: (rowHeight + 4) * (CGFloat(Self.mostRows) + 0.5))
            } else {
                rows
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quotes in this message")
    }
}

private struct ChatQuoteRow: View {
    let quote: ChatQuote
    let isHot: Bool
    /// Nil: the chat does not know its place.
    let show: (() -> Void)?
    let remove: () -> Void
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        HStack(spacing: 6) {
            if let show {
                Button(action: show) { words.contentShape(.rect) }
                    .buttonStyle(.plain)
                    .help("Show in the reply")
                    .accessibilityHint("Shows the text in the reply")
            } else {
                words
            }
            RafuIconButton(
                "Remove quote \(quote.number)", icon: "xmark",
                tooltip: "Remove from the message", size: 20, iconSize: 8.5, action: remove)
        }
        .padding(.leading, 5)
        .padding(.trailing, 1)
        .rafuFrame(minHeight: 27)
        .background(shape.fill(theme.palette.editorBackground))
        .overlay(
            shape.strokeBorder(isHot ? theme.palette.accent : theme.palette.borderSubtle)
                .allowsHitTesting(false))
    }

    private var words: some View {
        HStack(spacing: 6) {
            ChatQuoteNumber(number: quote.number)
            ChatQuoteWords(quote: quote)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ChatQuoteWords.spoken(quote))
    }
}

/// The start of a quote, and "File" for one that goes as a file.
private struct ChatQuoteWords: View {
    let quote: ChatQuote
    @Environment(\.rafuTheme) private var theme

    static func spoken(_ quote: ChatQuote) -> String {
        [quote.name, quote.start(), quote.filePath == nil ? nil : "as a file"]
            .compactMap(\.self).joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: 6) {
            if quote.filePath != nil {
                HStack(spacing: 3) {
                    Image(systemName: "doc.text").font(.rafu(10))
                    Text(quote.text == nil ? "Text in a file" : "File")
                        .fontWeight(.semibold)
                }
                .foregroundStyle(theme.palette.textPrimary)
                .fixedSize()
                .help("A long quote goes to the agent as a file")
            }
            if let start = quote.start() {
                Text(start)
                    .foregroundStyle(theme.palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .font(.rafu(12))
    }
}

/// The quotes of a sent message, below its bubble.
struct ChatSentQuotes: View {
    let quotes: [ChatQuote]
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        VStack(alignment: .trailing, spacing: 3) {
            // A sent line does not change its quotes.
            ForEach(quotes, id: \.number) { quote in
                HStack(spacing: 6) {
                    ChatQuoteNumber(number: quote.number, isQuiet: true)
                    ChatQuoteWords(quote: quote)
                }
                .padding(.leading, 4)
                .padding(.trailing, 8)
                .padding(.vertical, 2)
                .background(shape.fill(theme.palette.elevatedBackground))
                .overlay(
                    shape.strokeBorder(theme.palette.borderSubtle).allowsHitTesting(false)
                )
                .help(quote.start(600) ?? "")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ChatQuoteWords.spoken(quote))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quotes")
    }
}

// MARK: Parts

private struct ChatFloatSurface: ViewModifier {
    let radius: CGFloat
    /// A key opened it, so it has no motion.
    let isStill: Bool
    @State private var isShown = false
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let isOn =
            !isStill && ChatMotion.isOn(reduceMotion: reduceMotion, motionAllowed: motionAllowed)
        let isVisible = isShown || !isOn
        content
            .background(
                shape.fill(theme.palette.elevatedBackground)
                    .shadow(color: .black.opacity(theme.isDark ? 0.42 : 0.14), radius: 9, y: 5)
            )
            .overlay(shape.strokeBorder(theme.palette.borderStrong).allowsHitTesting(false))
            .opacity(isVisible ? 1 : 0)
            .offset(y: isVisible ? 0 : 3)
            .onAppear {
                if isOn {
                    withAnimation(.easeOut(duration: 0.14)) { isShown = true }
                } else {
                    isShown = true
                }
            }
    }
}

extension View {
    fileprivate func chatFloatSurface(radius: CGFloat, isStill: Bool = false) -> some View {
        modifier(ChatFloatSurface(radius: radius, isStill: isStill))
    }

    /// A line around the message field for a moment, when a quote comes into it.
    func chatQuoteLanding(_ landing: Int) -> some View {
        modifier(ChatQuoteLanding(landing: landing))
    }
}

private struct ChatQuoteLanding: ViewModifier {
    let landing: Int
    @State private var opacity = 0.0
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed

    func body(content: Content) -> some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: RafuMetrics.radiusPanel, style: .continuous)
                    .strokeBorder(theme.palette.accent, lineWidth: 2)
                    .opacity(opacity)
                    .allowsHitTesting(false)
            )
            .onChange(of: landing) {
                guard ChatMotion.isOn(reduceMotion: reduceMotion, motionAllowed: motionAllowed)
                else { return }
                opacity = 1
                withAnimation(.easeOut(duration: 0.5)) { opacity = 0 }
            }
    }
}
