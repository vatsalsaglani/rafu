import RafuCore
import SwiftUI

/// Something over the text of a reply: it scrolls with the text and moves nothing.
nonisolated struct ChatReplyFloat: Equatable, Identifiable {
    enum Kind: Hashable {
        case bar, card, block
        case number(Int)
    }

    let kind: Kind
    /// The bounds of the text view.
    let bounds: Anchor<CGRect>
    /// The first and the last line of the text that it is about, in `bounds`.
    let first: CGRect
    let last: CGRect

    var id: Kind { kind }
}

nonisolated struct ChatReplyFloatKey: PreferenceKey {
    static let defaultValue: [ChatReplyFloat] = []

    static func reduce(value: inout [ChatReplyFloat], nextValue: () -> [ChatReplyFloat]) {
        value += nextValue()
    }
}

/// Tells the column where the bar, the card and the numbers of one text go. It draws
/// nothing itself: the next row would be over it.
struct ChatReplyFloats: View {
    let quoting: ChatReplyQuoting
    let marks: [ChatQuoteMark]
    let box: ChatReplyTextBox

    private var items: [(kind: ChatReplyFloat.Kind, place: ChatQuotePlace)] {
        let selection = quoting.model.selection
        var items = marks.map { (ChatReplyFloat.Kind.number($0.number), $0.place) }
        if let block = selection.block { items.append((.block, block)) }
        if let place = selection.selected, !selection.isBarHidden { items.append((.bar, place)) }
        if let card = selection.card, let place = card.place { items.append((.card, place)) }
        return items.filter { $0.1.spot == quoting.spot }
    }

    var body: some View {
        let items = items
        if !items.isEmpty {
            // The view can come after the first drawing.
            let _ = box.revision
            GeometryReader { geometry in
                Color.clear.anchorPreference(key: ChatReplyFloatKey.self, value: .bounds) {
                    bounds in
                    items.compactMap { item in
                        guard let view = box.view, view.has(item.place) else { return nil }
                        let frames = view.frames(of: item.place.range, width: geometry.size.width)
                        guard let first = frames.first, let last = frames.last else { return nil }
                        let isBlock = item.kind == .block
                        return ChatReplyFloat(
                            kind: item.kind, bounds: bounds,
                            first: isBlock ? frames.reduce(first) { $0.union($1) } : first,
                            last: last)
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// The layer over all rows of the chat.
struct ChatReplyFloatLayer: View {
    let floats: [ChatReplyFloat]
    let model: ChatScreenModel
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        GeometryReader { geometry in
            ChatReplyFloatLayout(visible: geometry.bounds(of: .scrollView)) {
                ForEach(floats) { float in
                    let origin = geometry[float.bounds].origin
                    content(float)
                        .layoutValue(
                            key: ChatReplyFloatPlace.self,
                            value: ChatReplyFloatPlace(
                                kind: float.kind, left: origin.x,
                                first: float.first.offsetBy(dx: origin.x, dy: origin.y),
                                last: float.last.offsetBy(dx: origin.x, dy: origin.y)))
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ float: ChatReplyFloat) -> some View {
        switch float.kind {
        case .bar: ChatSelectionBar(model: model).zIndex(2)
        case .card:
            if let card = model.selection.card {
                ChatCommentCard(card: card, model: model).id(card).zIndex(3)
            }
        case .number(let number): ChatQuoteNumberButton(number: number, model: model).zIndex(1)
        case .block:
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(theme.palette.focusRing, lineWidth: 2)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

nonisolated struct ChatReplyFloatPlace: LayoutValueKey, Equatable {
    static let defaultValue: ChatReplyFloatPlace? = nil
    let kind: ChatReplyFloat.Kind
    /// The left edge of the text.
    let left: CGFloat
    let first: CGRect
    let last: CGRect
}

/// Puts the bar above the selection, the card below it and the numbers in the margin.
nonisolated struct ChatReplyFloatLayout: Layout {
    /// The part of the rows that the user sees.
    let visible: CGRect?
    static let gap: CGFloat = 6
    static let edge: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()
    ) {
        let area = CGRect(origin: .zero, size: bounds.size)
        var numbersEnd = -CGFloat.infinity
        let sorted = subviews.compactMap { view in view[ChatReplyFloatPlace.self].map { (view, $0) }
        }
        .sorted { $0.1.first.minY < $1.1.first.minY }
        for (view, place) in sorted {
            var frame = CGRect.zero
            switch place.kind {
            case .block: frame = place.first.insetBy(dx: -5, dy: -4)
            case .number:
                let size = view.sizeThatFits(.unspecified)
                // Two numbers at one line go below each other.
                let y = max(place.first.midY - size.height / 2, numbersEnd)
                numbersEnd = y + size.height + 1
                frame = CGRect(origin: CGPoint(x: place.left - size.width - 5, y: y), size: size)
            case .bar, .card:
                let size = view.sizeThatFits(
                    ProposedViewSize(width: area.width - 2 * Self.edge, height: nil))
                frame = CGRect(
                    origin: Self.origin(
                        size, isBar: place.kind == .bar, first: place.first, last: place.last,
                        area: area, visible: visible ?? area), size: size)
            }
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size))
        }
    }

    /// - Parameters:
    ///   - area: The rows. A press outside them does not come to the bar.
    ///   - visible: The part of `area` that the user sees.
    static func origin(
        _ size: CGSize, isBar: Bool, first: CGRect, last: CGRect, area: CGRect, visible: CGRect
    ) -> CGPoint {
        let seen = visible.intersection(area).isNull ? area : visible.intersection(area)
        let above = first.minY - size.height - gap
        let below = last.maxY + gap
        let fitsAbove = above >= seen.minY + edge
        let fitsBelow = below + size.height <= seen.maxY - edge
        let isAbove = isBar ? fitsAbove || !fitsBelow : !fitsBelow && fitsAbove
        var y = isAbove ? above : below
        // The text is in view, so the bar and the card are too.
        if last.maxY > seen.minY, first.minY < seen.maxY {
            y = max(min(y, seen.maxY - size.height - edge), seen.minY + edge)
        }
        let right = max(edge, area.width - size.width - edge)
        let x = isAbove ? first.minX : isBar ? last.maxX - size.width : last.minX
        return CGPoint(x: max(edge, min(x, right)), y: y)
    }
}
