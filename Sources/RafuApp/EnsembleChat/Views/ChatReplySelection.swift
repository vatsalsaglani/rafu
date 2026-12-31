import AppKit
import RafuCore
import SwiftUI

/// One run of text in a reply of the chat.
nonisolated struct ChatReplySpot: Hashable, Sendable {
    let card: CanvasCardID
    let row: ChatRow.ID
    /// The place in `ChatRow.parts`.
    var part = 0
    /// The place in `ChatReplyTextRun.runs(of:)`.
    var run = 0
}

/// A piece of the text of a reply. It is right only while the text there is the
/// same: an agent can write a reply again.
nonisolated struct ChatQuotePlace: Hashable, Sendable {
    let spot: ChatReplySpot
    let range: NSRange
    /// The characters of the text view in `range`.
    let words: String
}

extension ChatQuotePlace: ChatRedactedDescription {
    var redactedSummary: String { "ChatQuotePlace(\(range.length) characters)" }
}

extension ChatQuotePlace {
    /// A whole native view, or one of its rows, has no range of letters: `range`
    /// only tells the two apart, and from a run of text, so that a place never
    /// matches one of another kind by accident.
    ///
    /// - Parameter rowIndex: nil for the whole view.
    static func ofView(_ spot: ChatReplySpot, rowIndex: Int? = nil, words: String)
        -> ChatQuotePlace
    {
        let range =
            rowIndex.map { NSRange(location: $0, length: 1) } ?? NSRange(location: -1, length: 0)
        return ChatQuotePlace(spot: spot, range: range, words: words)
    }
}

/// The colour behind a piece of a reply: a quote of the message.
nonisolated struct ChatQuoteMark: Equatable, Sendable {
    let number: Int
    let place: ChatQuotePlace
    /// The card of the quote is open, or the pointer is over its row.
    var isHot = false
}

/// What the user selected in a reply of one chat, the marks of the quotes, and the
/// open card for a comment. In memory only, and never in a log.
@Observable
@MainActor
final class ChatReplySelection {
    /// The card below a piece of text.
    struct Card: Hashable {
        /// Nil: the message does not have the quote yet.
        let number: Int?
        let place: ChatQuotePlace?
        /// The text to quote, when there is no number.
        let newText: String?
    }

    /// The text that the bar is about. Nil while the user drags.
    private(set) var selected: ChatQuotePlace?
    /// The user did something with the selection, so the bar is gone. The selection
    /// stays.
    private(set) var isBarHidden = false
    /// The block with the frame, while the user selects with the keys.
    private(set) var block: ChatQuotePlace?
    /// The native view, or one of its rows, whose quote icon shows the bar now.
    /// Nil once an action runs, or the card opens over it.
    var viewBar: ChatQuotePlace?
    var card: Card?
    /// Where the quotes of the message are, by number.
    var places: [Int: ChatQuotePlace] = [:]
    /// The quote with the stronger colour.
    var hot: Int?

    /// The comment in the open card. The card goes away with its row, but not the
    /// words of the user.
    @ObservationIgnored var comment = ""
    @ObservationIgnored private(set) weak var owner: ChatReplyTextView?
    @ObservationIgnored private var isClearing = false
    @ObservationIgnored private let views = NSHashTable<ChatReplyTextView>.weakObjects()
    /// The quote that the chat shows as soon as its text is there.
    @ObservationIgnored private var wanted: (place: ChatQuotePlace, since: Date)?
    /// A row that comes later than this does not move the chat.
    private static let wantedTime: TimeInterval = 3
    /// The last places of quotes, so that a message that comes back has its marks.
    @ObservationIgnored private var known: [(text: String, place: ChatQuotePlace)] = []
    private static let knownLimit = 40

    // MARK: The selection

    /// - Parameter isDone: The user does not drag any more.
    func changed(in view: ChatReplyTextView, isDone: Bool) {
        // The other text gives its selection up here, and says so.
        guard !isClearing else { return }
        let place = view.selectedPlace
        if view !== owner {
            // A click in another text, and a selection there, end the old one.
            guard isDone || place != nil else { return }
            let old = owner
            owner = place == nil ? nil : view
            clear(old)
        } else if place == nil {
            owner = nil
        }
        let shown = isDone ? place : nil
        if selected != shown { selected = shown }
        if isBarHidden { isBarHidden = false }
        if block != nil { block = nil }
    }

    /// The bar, the card or a number is over the text.
    var hasFloat: Bool { selected != nil && !isBarHidden || card != nil || !places.isEmpty }

    func hideBar() {
        if !isBarHidden { isBarHidden = true }
        if block != nil { block = nil }
    }

    func clear() {
        let old = owner
        owner = nil
        clear(old)
        if selected != nil { selected = nil }
        if block != nil { block = nil }
    }

    private func clear(_ view: ChatReplyTextView?) {
        isClearing = true
        view?.clearSelection()
        isClearing = false
    }

    /// The view is gone, or it has another text.
    func lost(_ view: ChatReplyTextView) {
        guard view === owner, view.window == nil || view.selectedPlace == nil else { return }
        clear()
    }

    /// The text to quote, as a copy gives it.
    var selectedText: String? {
        guard let selected, let owner, owner.has(selected) else { return nil }
        return owner.plainText(in: selected.range)
    }

    // MARK: The marks

    func marks(of quotes: ChatMessageQuotes, at spot: ChatReplySpot) -> [ChatQuoteMark] {
        var marks = quotes.quotes.compactMap { quote in
            places[quote.number].flatMap { place in
                place.spot == spot
                    ? ChatQuoteMark(
                        number: quote.number, place: place,
                        isHot: hot == quote.number || card?.number == quote.number)
                    : nil
            }
        }
        if let card, card.newText != nil, let place = card.place, place.spot == spot {
            marks.append(ChatQuoteMark(number: quotes.nextNumber, place: place, isHot: true))
        }
        return marks
    }

    func remember(_ place: ChatQuotePlace, for quote: ChatQuote) {
        places[quote.number] = place
        guard let text = quote.text else { return }
        known.removeAll { $0.text == text }
        known.append((text, place))
        if known.count > Self.knownLimit { known.removeFirst() }
    }

    func knownPlace(of quote: ChatQuote) -> ChatQuotePlace? {
        known.last { $0.text == quote.text }?.place
    }

    // MARK: The views

    func add(_ view: ChatReplyTextView) {
        views.add(view)
        guard let wanted, view.quoting?.spot == wanted.place.spot,
            Date().timeIntervalSince(wanted.since) < Self.wantedTime
        else { return }
        // In a later turn: the view has no size yet.
        Task { [weak self, weak view] in
            guard let view, view.window != nil, view.scroll(to: wanted.place) else { return }
            self?.wanted = nil
        }
    }

    /// Scrolls to a place.
    ///
    /// - Returns: False when the chat does not have its row now. The place then shows
    ///   when the row comes.
    func scroll(to place: ChatQuotePlace) -> Bool {
        let view = views.allObjects.first { $0.quoting?.spot == place.spot && $0.window != nil }
        guard let view else {
            wanted = (place, Date())
            return false
        }
        wanted = nil
        view.scroll(to: place)
        return true
    }

    /// The texts of the replies from the top to the bottom of the chat.
    private var shownViews: [ChatReplyTextView] {
        views.allObjects.filter { $0.window != nil && !$0.blocks.isEmpty }
            // The coordinates of a window go up.
            .sorted { $0.top > $1.top }
    }

    // MARK: The keys

    /// Puts the frame on the last block of the newest reply.
    ///
    /// - Returns: False when no reply has text.
    @discardableResult
    func startBlocks() -> Bool {
        guard let view = shownViews.last, let last = view.blocks.last else { return false }
        view.window?.makeFirstResponder(view)
        select(last, from: last, in: view)
        return true
    }

    /// Moves the frame, or makes the selection larger. The selection stays in one text.
    func moveBlock(by step: Int, isLarger: Bool) {
        guard let block, let owner else { return }
        let blocks = owner.blocks
        guard let head = blocks.firstIndex(of: block.range),
            let selection = selected?.range
        else { return }
        let next = head + step
        if blocks.indices.contains(next) {
            // The end of the selection that does not move.
            let isUp = block.range.location == selection.location
            let anchor =
                blocks.first {
                    isUp
                        ? NSMaxRange($0) == NSMaxRange(selection)
                        : $0.location == selection.location
                } ?? block.range
            select(blocks[next], from: isLarger ? anchor : blocks[next], in: owner)
        } else if !isLarger {
            let views = shownViews
            guard let index = views.firstIndex(where: { $0 === owner }),
                views.indices.contains(index + step)
            else { return }
            let view = views[index + step]
            guard let range = step < 0 ? view.blocks.last : view.blocks.first else { return }
            view.window?.makeFirstResponder(view)
            select(range, from: range, in: view)
        }
    }

    private func select(_ head: NSRange, from anchor: NSRange, in view: ChatReplyTextView) {
        view.setSelectedRange(NSUnionRange(anchor, head))
        block = view.place(of: head)
        if let block { view.scroll(to: block, isSmall: true) }
    }
}

/// What a text of a reply needs for quotes.
struct ChatReplyQuoting: Equatable {
    let model: ChatScreenModel
    var spot: ChatReplySpot

    static func == (first: Self, second: Self) -> Bool {
        first.model === second.model && first.spot == second.spot
    }

    /// The marks of the message in this text.
    var marks: [ChatQuoteMark] { model.selection.marks(of: model.quotes, at: spot) }
}

extension EnvironmentValues {
    /// Nil: the text has no bar and no marks.
    @Entry var chatReplyQuoting: ChatReplyQuoting?
}
