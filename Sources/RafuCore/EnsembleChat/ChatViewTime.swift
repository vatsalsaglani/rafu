/// A duration as an agent writes it: `66.4 ms`, `1.2s`, `41 sec`, `2m 13s`,
/// `1 min 5 s`, `0:41`. Rafu shows it as written, so this only says if the text
/// has one clear meaning as a time.
enum ChatViewTime {
    /// From the longest unit to the shortest one.
    private static let units: [[String]] = [
        ["h", "hr", "hrs", "hour", "hours"],
        ["m", "min", "mins", "minute", "minutes"],
        ["s", "sec", "secs", "second", "seconds"],
        ["ms", "msec", "msecs", "millisecond", "milliseconds"],
        ["µs", "μs", "us", "microsecond", "microseconds"],
        ["ns", "nanosecond", "nanoseconds"],
    ]

    static func isTime(_ text: String) -> Bool {
        var text = text[...]
        // "~41 s" and "<1 s" are clear too.
        if text.first == "~" || text.first == "<" {
            text = text.dropFirst().drop { $0 == " " }
        }
        return isClock(text) || hasUnits(text)
    }

    /// `0:41`, `12:05.3` and `1:02:33`. The first part can be large.
    private static func isClock(_ text: Substring) -> Bool {
        text.wholeMatch(of: /[0-9]{1,4}(:[0-5][0-9]){1,2}(\.[0-9]{1,9})?/) != nil
    }

    /// Numbers with their units, each unit shorter than the one before it. Only the
    /// last number can have a part after the point.
    private static func hasUnits(_ text: Substring) -> Bool {
        var rest = text
        var last = -1
        while !rest.isEmpty {
            let pattern = /([0-9]{1,12}|[0-9]{1,3}(?:,[0-9]{3}){1,3})(\.[0-9]{1,9})? ?([A-Za-zµμ]+)/
            guard let match = rest.prefixMatch(of: pattern),
                // "5 M" can be five million.
                let name = Optional(match.3.count == 1 ? String(match.3) : match.3.lowercased()),
                let unit = units.firstIndex(where: { $0.contains(name) }),
                unit > last
            else { return false }
            rest = rest[match.range.upperBound...]
            if rest.isEmpty { return true }
            guard match.2 == nil else { return false }
            last = unit
            if rest.first == " " { rest = rest.dropFirst() }
            if rest.isEmpty { return false }
        }
        return false
    }
}
