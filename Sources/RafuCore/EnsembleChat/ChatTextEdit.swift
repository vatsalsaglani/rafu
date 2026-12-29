import Foundation

/// One change of a text: `range` of the old text became `length` new units. All
/// numbers are UTF-16 units, as in the text field.
public struct ChatTextEdit: Equatable, Sendable {
    public let range: NSRange
    public let length: Int

    public init(range: NSRange, length: Int) {
        self.range = range
        self.length = length
    }

    /// The smallest single change that makes `new` from `old`.
    public init(from old: String, to new: String) {
        let old = Array(old.utf16)
        let new = Array(new.utf16)
        let shorter = min(old.count, new.count)
        var start = 0
        while start < shorter, old[start] == new[start] { start += 1 }
        var end = 0
        while end < shorter - start, old[old.count - 1 - end] == new[new.count - 1 - end] {
            end += 1
        }
        range = NSRange(location: start, length: old.count - end - start)
        length = new.count - end - start
    }

    /// Where a place of the old text is in the new one.
    ///
    /// - Parameter movesAtEdge: A text that goes in at the place comes before it
    ///   (true) or after it (false).
    public func moved(_ index: Int, movesAtEdge: Bool) -> Int {
        if movesAtEdge, index >= NSMaxRange(range) { return index + length - range.length }
        if index <= range.location { return index }
        if index >= NSMaxRange(range) { return index + length - range.length }
        return range.location
    }

    public func moved(_ place: NSRange, movesAtEdge: Bool) -> NSRange {
        let start = moved(place.location, movesAtEdge: movesAtEdge)
        let end = moved(NSMaxRange(place), movesAtEdge: movesAtEdge)
        return NSRange(location: start, length: max(0, end - start))
    }

    /// `text` with the spaces that it needs between the words around `range`.
    ///
    /// - Parameter endsWithSpace: Adds a space also at the end of the draft, so
    ///   that the user can write on.
    public static func spaced(
        _ text: String, replacing range: NSRange, in draft: String, endsWithSpace: Bool
    ) -> String {
        let source = draft as NSString
        let before = source.substring(to: range.location).last
        let after = source.substring(from: NSMaxRange(range)).first
        let opens = before.map { $0.isWhitespace || "([{“‘\"'/".contains($0) } ?? true
        let closes = after.map { !$0.isLetter && !$0.isNumber && !"[(@“".contains($0) }
        let start = opens || text.first?.isWhitespace != false ? "" : " "
        let end = (closes ?? !endsWithSpace) || text.last?.isWhitespace != false ? "" : " "
        return start + text + end
    }
}
