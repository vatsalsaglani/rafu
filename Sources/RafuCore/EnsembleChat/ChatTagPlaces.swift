import Foundation

/// Edits of a message that has tags, such as `[Image 1]` and `[Quote 1]`. The
/// places are ranges of UTF-16 units, from the start to the end.
enum ChatTagPlaces {
    /// `range`, made larger so that no end of it is inside a tag.
    static func widened(_ range: NSRange, places: [NSRange]) -> NSRange {
        places.reduce(range) { result, place in
            let isInside =
                result.length == 0
                ? result.location > place.location && result.location < NSMaxRange(place)
                : NSIntersectionRange(result, place).length > 0
            guard isInside else { return result }
            // A text does not take the place of a tag that is not selected.
            return result.length == 0
                ? NSRange(location: NSMaxRange(place), length: 0) : NSUnionRange(result, place)
        }
    }

    /// `text` without these tags, and with no double space there.
    static func removing(_ places: [NSRange], from text: String) -> String {
        var result = text as NSString
        for place in places.reversed() {
            var range = place
            let isAfterSpace =
                range.location == 0
                || result.substring(to: range.location).last?.isWhitespace == true
            if isAfterSpace, result.substring(from: NSMaxRange(range)).first == " " {
                range.length += 1
            }
            result = result.replacingCharacters(in: range, with: "") as NSString
        }
        return result as String
    }
}
