/// The part of the rows that the chat draws: the newest ones, and earlier ones
/// when the user scrolls up.
///
/// The column is a `VStack`, because a `LazyVStack` draws nothing at all after
/// the end of a turn, when many rows become one and a tall reply comes
/// (docs/references/chat-reply-views-and-message-field.md). A `VStack` lays out
/// each row, so it must not get all rows of a long chat.
nonisolated struct ChatRowWindow: Equatable {
    static let page = 40
    /// With more rows than this, the window gets small again at the end.
    static let most = 80

    /// The first row that shows. Nil before the first rows.
    private var first: ChatRow.ID?
    /// How many rows showed last, for when `first` goes into a group.
    private var count = page

    func start(in rows: [ChatRow]) -> Int {
        if let first, let index = rows.firstIndex(where: { $0.id == first }) { return index }
        return max(0, rows.count - count)
    }

    /// The rows changed. While the user reads above the end, no row goes away.
    mutating func update(rows: [ChatRow], isAtEnd: Bool) {
        var start = start(in: rows)
        if isAtEnd, rows.count - start > Self.most { start = rows.count - Self.page }
        set(start, in: rows)
    }

    mutating func showEarlier(in rows: [ChatRow]) {
        set(max(0, start(in: rows) - Self.page), in: rows)
    }

    mutating func show(_ row: ChatRow.ID, in rows: [ChatRow]) {
        guard let index = rows.firstIndex(where: { $0.id == row }), index < start(in: rows)
        else { return }
        // Some rows above it, so that it can be in the middle.
        set(max(0, index - Self.page / 4), in: rows)
    }

    private mutating func set(_ start: Int, in rows: [ChatRow]) {
        first = rows.indices.contains(start) ? rows[start].id : nil
        count = max(rows.count - start, Self.page)
    }
}
