import AppKit
import RafuCore

/// What the user can do with a selected text of a reply. Each action writes a draft in
/// the message field. Only the user sends it.
nonisolated enum ChatQuoteAction: CaseIterable, Sendable {
    case add, comment, ask

    var title: String {
        switch self {
        case .add: "Add to Chat"
        case .comment: "Comment"
        case .ask: "Ask About This"
        }
    }

    /// In the Edit menu, which has no selection beside it.
    var menuTitle: String {
        switch self {
        case .add: "Add Selection to Chat"
        case .comment: "Comment on Selection"
        case .ask: "Ask About Selection"
        }
    }

    var icon: RafuGlyph {
        switch self {
        case .add: "plus.bubble"
        case .comment: "pencil"
        case .ask: "questionmark.circle"
        }
    }

    /// The key while the frame is around a block.
    var key: String {
        switch self {
        case .add: "Q"
        case .comment: "C"
        case .ask: "A"
        }
    }
}

extension ChatScreenModel {
    static let numbersReason = "This message cannot have more quotes. Send it first."
    static let quoteFileReason =
        "Rafu could not save the quote as a file, so it is not in the message."

    /// The text of a drag-selected run, or of a view whose quote icon is pressed.
    /// Never both at once.
    private struct ActiveQuote {
        let place: ChatQuotePlace
        let text: String
        let isView: Bool
    }

    private var activeQuote: ActiveQuote? {
        if let selected = selection.selected, let text = selection.selectedText {
            return ActiveQuote(place: selected, text: text, isView: false)
        }
        if let viewBar = selection.viewBar {
            return ActiveQuote(place: viewBar, text: viewBar.words, isView: true)
        }
        return nil
    }

    /// Text of a reply is selected, or a quote icon of a view is pressed.
    var canQuote: Bool { activeQuote != nil }

    /// The number of the quote at `place`, when the view or the row there is
    /// already in the message.
    func quoteNumber(at place: ChatQuotePlace) -> Int? {
        quotes.quotes.map(\.number).first { selection.places[$0] == place }
    }

    /// Opens, or closes, the bar at a view's quote icon. Closes a comment card
    /// there too, and a drag selection elsewhere, the same as a new one does.
    func toggleViewBar(_ place: ChatQuotePlace) {
        selection.clear()
        if selection.card?.place == place { closeComment() }
        selection.viewBar = selection.viewBar == place ? nil : place
    }

    func perform(_ action: ChatQuoteAction) {
        guard let active = activeQuote else { return }
        let place = active.place
        let text = active.text
        // The same text a second time is the same quote.
        let number = quoteNumber(at: place)
        switch action {
        case .add, .ask:
            let isAsk = action == .ask
            // First the keyboard, so that the change is an undo step.
            if isAsk { focusField() }
            if let number {
                flashQuote(number)
            } else {
                guard let quote = makeQuote(text, at: place) else { return }
                insertTag(quote.tag)
                land()
            }
            if active.isView {
                selection.viewBar = nil
            } else if isAsk {
                selection.clear()
            } else {
                selection.hideBar()
            }
        case .comment:
            if active.isView { selection.viewBar = nil }
            if let number {
                selection.clear()
                openComment(of: number)
            } else {
                openCard(
                    .init(number: nil, place: place, newText: text), comment: "")
                selection.clear()
            }
        }
    }

    private func makeQuote(_ text: String, at place: ChatQuotePlace?) -> ChatQuote? {
        guard let quote = quotes.next(text) else {
            attachmentNotice = Self.numbersReason
            return nil
        }
        if let place { selection.remember(place, for: quote) }
        quotes.add(quote, in: draft)
        if !ChatQuoteLine.canBeInLine(text) { saveQuote(quote.number) }
        return quote
    }

    /// The message field shows that a quote came in.
    private func land() {
        quoteLanding += 1
        var words = AttributedString("The quote is in the message field. It is not sent.")
        words.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(words).post()
    }

    // MARK: Comments

    /// Opens the card of a quote that is in the message.
    func openComment(of number: Int) {
        guard quotes.quotes.contains(where: { $0.number == number }) else { return }
        openCard(
            .init(number: number, place: selection.places[number], newText: nil),
            comment: quotes.comment(of: number, in: draft))
    }

    private func openCard(_ card: ChatReplySelection.Card, comment: String) {
        guard card != selection.card else { return }
        // The words in the card that is open now go in the message, and not away.
        if let open = selection.card {
            let old = open.number.map { quotes.comment(of: $0, in: draft) } ?? ""
            if !selection.comment.allSatisfy(\.isWhitespace), selection.comment != old {
                writeComment(selection.comment, of: open)
            }
        }
        selection.comment = comment
        selection.card = card
    }

    /// The number that the quote of the card has, or gets.
    func number(of card: ChatReplySelection.Card) -> Int { card.number ?? quotes.nextNumber }

    /// The start of the quoted text, for the head of the card.
    func start(of card: ChatReplySelection.Card) -> String {
        let quote =
            card.newText.flatMap { ChatQuote(number: number(of: card), text: $0) }
            ?? quotes.quotes.first { $0.number == card.number }
        return quote?.start(80) ?? "Text in a file"
    }

    /// Return in the card: the quote and the comment go on a line of their own in the
    /// message field, or the comment of a quote there changes.
    func putComment(_ comment: String) {
        guard let card = selection.card else { return }
        selection.card = nil
        focusField()
        writeComment(comment, of: card)
        land()
    }

    private func writeComment(_ comment: String, of card: ChatReplySelection.Card) {
        let words = comment.split(whereSeparator: \.isNewline).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        if let number = card.number {
            return changeDraft { [quotes] in quotes.settingComment(words, of: number, in: $0) }
        }
        guard let text = card.newText, let quote = makeQuote(text, at: card.place) else { return }
        changeDraft { draft in
            let line = quote.tag + " " + words
            if draft.allSatisfy(\.isWhitespace) { return line }
            return draft + (draft.last?.isNewline == true ? "" : "\n") + line
        }
    }

    /// Escape in the card. The message does not change.
    func closeComment() {
        guard selection.card != nil else { return }
        selection.card = nil
        focusField()
    }

    /// Takes the quote of the open card and its comment out of the message.
    func removeComment() {
        guard let card = selection.card,
            let quote = quotes.quotes.first(where: { $0.number == card.number })
        else { return closeComment() }
        closeComment()
        changeDraft { [quotes] in quotes.removingComment(of: quote, from: $0) }
    }

    // MARK: Quotes

    /// Takes the tag out of the text. The comment is text of the user, and stays.
    func removeQuote(_ quote: ChatQuote) {
        changeDraft { [quotes] in quotes.removing(quote, from: $0) }
        attachmentNotice = nil
    }

    /// Shows the text of a quote in the reply.
    func showQuote(_ number: Int) {
        guard let place = selection.places[number] else { return }
        if openCardID != place.spot.card { open(place.spot.card) }
        if !selection.scroll(to: place) { show(place.spot.row) }
        flashQuote(number)
    }

    func pointAtQuote(_ number: Int, isOver: Bool) {
        if isOver {
            selection.hot = number
        } else if selection.hot == number {
            selection.hot = nil
        }
    }

    private func flashQuote(_ number: Int) {
        selection.hot = number
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1_200))
            if self?.selection.hot == number { self?.selection.hot = nil }
        }
    }

    // MARK: Files

    /// Saves the text of a quote as a file. The message cannot go before that.
    @discardableResult
    func saveQuote(_ number: Int) -> Task<Void, Never> {
        guard let quote = quotes.given.first(where: { $0.number == number }),
            quote.filePath == nil, let text = quote.text
        else { return Task {} }
        store.keepFiles(of: self)
        addingCount += 1
        return Task { [store] in
            let path = try? await store.save(quote: text)
            addingCount -= 1
            // The message can be another one now.
            guard quotes.given.contains(quote) else { return }
            if let path, quotes.save(number, at: path) { return }
            removeQuote(quote)
            attachmentNotice = Self.quoteFileReason
        }
    }

    /// The line is too long: the longest quote in it goes as a file. The composer calls
    /// it again while the line stays too long.
    func shortenLine() {
        guard addingCount == 0,
            let longest = quotes.quotes.filter({ $0.filePath == nil })
                .max(by: { ($0.text?.utf8.count ?? 0) < ($1.text?.utf8.count ?? 0) }),
            // A path is about as long as this.
            (longest.text?.utf8.count ?? 0) > 160
        else { return }
        saveQuote(longest.number)
    }

    // MARK: Keys

    /// The frame for a selection with no pointer.
    func selectInNewestReply() {
        guard selection.startBlocks() else { return }
        var words = AttributedString(Self.blockHelp)
        words.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(words).post()
    }

    static let blockHelp =
        "The last part of the newest reply is selected. Use Up and Down to move, Shift to select more. Q adds it to the chat, C comments, A asks. Escape goes back to the message field."

    /// The keys while the frame is around a block. Escape ends each selection.
    ///
    /// - Returns: False when the text view gets the key.
    func pressInReply(_ event: NSEvent, isShift: Bool) -> Bool {
        if event.keyCode == 53 {
            guard selection.selected != nil else { return false }
            selection.clear()
            focusField()
            return true
        }
        guard selection.block != nil else { return false }
        switch event.keyCode {
        case 126: selection.moveBlock(by: -1, isLarger: isShift)
        case 125: selection.moveBlock(by: 1, isLarger: isShift)
        default:
            let key = event.charactersIgnoringModifiers?.uppercased()
            guard let action = ChatQuoteAction.allCases.first(where: { $0.key == key })
            else { return false }
            perform(action)
            // With the keys only, the next one is for the message.
            if action == .add {
                selection.clear()
                focusField()
            }
        }
        return true
    }
}
