import RafuCore
import SwiftUI

/// The quote icon of a whole native view, or of one of its rows. A press shows
/// the same bar of three actions as a drag over text does (`ChatSelectionBar`),
/// anchored to the icon with a popover, because a view has no text range for the
/// bar to float over. A number in the place of the icon means that the view, or
/// the row, is already in the message; a press on it opens the comment again.
struct ChatViewQuoteAffordance: View {
    let place: ChatQuotePlace
    let title: String
    /// False for the head of a view: the icon is the size of the source and copy
    /// icons beside it. True for a row: small enough that it never makes a row
    /// with one line of text taller than it was.
    var isCompact = false
    @Environment(\.chatReplyQuoting) private var quoting
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        if let quoting {
            content(model: quoting.model)
        }
    }

    @ViewBuilder
    private func content(model: ChatScreenModel) -> some View {
        Group {
            if let number = model.quoteNumber(at: place) {
                numberButton(number, model: model)
            } else {
                iconButton(model: model)
            }
        }
        .popover(isPresented: isOpen(model)) { popoverContent(model) }
    }

    private func iconButton(model: ChatScreenModel) -> some View {
        let size: CGFloat = isCompact ? 14 : 20
        let iconSize: CGFloat = isCompact ? 7 : 10
        return Button {
            model.toggleViewBar(place)
        } label: {
            Image(systemName: "quote.bubble")
                .resizable().scaledToFit()
                .frame(width: iconSize, height: iconSize)
        }
        .buttonStyle(
            RafuIconButtonStyle(
                isActive: model.selection.viewBar == place, size: size, iconSize: iconSize)
        )
        .help(title)
        .accessibilityLabel(title)
    }

    private func numberButton(_ number: Int, model: ChatScreenModel) -> some View {
        let size: CGFloat = isCompact ? 13 : 16
        return Button {
            model.openComment(of: number)
        } label: {
            Text(number, format: .number.grouping(.never))
                .font(.rafu(isCompact ? 8 : 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(theme.palette.onAccent)
                .padding(.horizontal, isCompact ? 2 : 3)
                .frame(minWidth: size, minHeight: size)
                .background(Capsule(style: .circular).fill(theme.palette.accent))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("Quote \(number): open the comment")
        .accessibilityLabel("Quote \(number) in the message")
        .accessibilityHint("Opens the comment")
    }

    private func isOpen(_ model: ChatScreenModel) -> Binding<Bool> {
        Binding(
            get: { model.selection.viewBar == place || model.selection.card?.place == place },
            set: { isPresented in
                guard !isPresented else { return }
                if model.selection.viewBar == place { model.selection.viewBar = nil }
                if model.selection.card?.place == place { model.closeComment() }
            })
    }

    @ViewBuilder
    private func popoverContent(_ model: ChatScreenModel) -> some View {
        if let card = model.selection.card, card.place == place {
            ChatCommentCard(card: card, model: model)
        } else {
            ChatSelectionBar(model: model)
        }
    }
}

/// The quote icon of one row of a view: while the pointer is anywhere on the row
/// (`chatViewQuoteRow()`), and also with the keyboard focus (a real button, so Tab and VoiceOver reach it as any other
/// control does). Its space is always there, so a row never grows or moves;
/// only its opacity changes. Nothing shows for a kind with no rows to quote, or
/// past the last row.
struct ChatViewRowQuoteButton: View {
    let index: Int
    @Environment(\.chatReplyQuoting) private var quoting
    @Environment(\.chatView) private var view
    @Environment(\.isChatViewRowHovered) private var isHovered
    @FocusState private var isFocused: Bool

    var body: some View {
        if let quoting, let text = view.quoteRow?(index) {
            let place = ChatQuotePlace.ofView(quoting.spot, rowIndex: index, words: text)
            let isQuoted = quoting.model.quoteNumber(at: place) != nil
            ChatViewQuoteAffordance(place: place, title: "Quote Row \(index + 1)", isCompact: true)
                .focused($isFocused)
                .opacity(isHovered || isFocused || isQuoted ? 1 : 0.01)
                .chatViewQuoteFlash((quoting.model, place))
        }
    }
}

extension EnvironmentValues {
    @Entry var isChatViewRowHovered = false
}

private struct ChatViewQuoteRowModifier: ViewModifier {
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .environment(\.isChatViewRowHovered, isHovered)
            .contentShape(.rect)
            .onHover { isHovered = $0 }
    }
}

extension View {
    /// Marks the row that holds a `ChatViewRowQuoteButton`: its icon shows while
    /// the pointer is on any part of the row.
    func chatViewQuoteRow() -> some View { modifier(ChatViewQuoteRowModifier()) }

    /// Flashes once when `model.selection.hot` names the quote at `place`: the
    /// user pressed its row above the message field. Nil: the view has no quote
    /// icon, so nothing can be hot.
    func chatViewQuoteFlash(_ active: (model: ChatScreenModel, place: ChatQuotePlace)?)
        -> some View
    {
        let isHot =
            active.flatMap { model, place in
                model.quoteNumber(at: place).map { model.selection.hot == $0 }
            } ?? false
        return modifier(ChatViewQuoteFlashModifier(isHot: isHot))
    }
}

private struct ChatViewQuoteFlashModifier: ViewModifier {
    let isHot: Bool
    @State private var opacity = 0.0
    @Environment(\.rafuTheme) private var theme
    @Environment(\.rafuReduceMotion) private var reduceMotion
    @Environment(\.rafuMotionAllowed) private var motionAllowed

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(theme.palette.focusRing, lineWidth: 2)
                    .opacity(opacity)
                    .allowsHitTesting(false)
            }
            .onChange(of: isHot) {
                guard ChatMotion.isOn(reduceMotion: reduceMotion, motionAllowed: motionAllowed)
                else {
                    opacity = isHot ? 1 : 0
                    return
                }
                guard isHot else { return }
                opacity = 1
                withAnimation(.easeOut(duration: 0.9)) { opacity = 0 }
            }
    }
}
