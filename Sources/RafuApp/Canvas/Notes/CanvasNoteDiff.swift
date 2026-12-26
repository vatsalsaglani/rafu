import Foundation

/// The lines that differ between two versions of a note, and the smallest
/// replacement of whole lines that makes the second one.
nonisolated struct CanvasNoteDiff: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        let isAdded: Bool
        let text: String
    }

    /// Only the lines that differ. A changed line has its old and its new text
    /// one below the other.
    let lines: [Line]
    let changed: Int
    let added: Int
    let removed: Int
    /// Lines of the new text that are new or changed.
    let freshLines: IndexSet
    /// In the old text, UTF-16.
    let range: NSRange
    let replacement: String

    /// More lines than this are not compared one by one.
    static let maximumLines = 3_000

    init(from old: String, to new: String) {
        let before = Self.split(old)
        let after = Self.split(new)
        var start = 0
        while start < before.count, start < after.count, before[start] == after[start] {
            start += 1
        }
        var end = 0
        while end < before.count - start, end < after.count - start,
            before[before.count - 1 - end] == after[after.count - 1 - end]
        {
            end += 1
        }
        let oldPart = Array(before[start..<(before.count - end)])
        let newPart = Array(after[start..<(after.count - end)])
        let head = before[..<start].reduce(0) { $0 + $1.utf16.count }
        range = NSRange(location: head, length: oldPart.reduce(0) { $0 + $1.utf16.count })
        replacement = newPart.joined()

        var goes = Set<Int>()
        var comes = Set<Int>()
        if oldPart.count + newPart.count <= Self.maximumLines {
            // A last line that only gets its line break is not a change.
            let old = oldPart.map { $0.trimmingCharacters(in: .newlines) }
            let new = newPart.map { $0.trimmingCharacters(in: .newlines) }
            for change in new.difference(from: old) {
                switch change {
                case .remove(let offset, _, _): goes.insert(offset)
                case .insert(let offset, _, _): comes.insert(offset)
                }
            }
        } else {
            goes = Set(oldPart.indices)
            comes = Set(newPart.indices)
        }
        var lines: [Line] = []
        var counts = (changed: 0, added: 0, removed: 0)
        var fresh = IndexSet()
        var (left, right) = (0, 0)
        while left < oldPart.count || right < newPart.count {
            var hunk: (old: [String], new: [String]) = ([], [])
            while goes.contains(left) {
                hunk.old.append(oldPart[left])
                left += 1
            }
            while comes.contains(right) {
                hunk.new.append(newPart[right])
                fresh.insert(start + right)
                right += 1
            }
            if hunk.old.isEmpty, hunk.new.isEmpty {
                left += 1
                right += 1
                continue
            }
            let old = hunk.old.map(Self.shown).filter { !$0.isEmpty }
            let new = hunk.new.map(Self.shown).filter { !$0.isEmpty }
            for index in 0..<max(old.count, new.count) {
                if index < old.count { lines.append(Line(isAdded: false, text: old[index])) }
                if index < new.count { lines.append(Line(isAdded: true, text: new[index])) }
            }
            let pairs = min(old.count, new.count)
            counts.changed += pairs
            counts.added += new.count - pairs
            counts.removed += old.count - pairs
        }
        self.lines = lines
        changed = counts.changed
        added = counts.added
        removed = counts.removed
        freshLines = fresh
    }

    var isEmpty: Bool { range.length == 0 && replacement.isEmpty }

    /// "2 lines change, 1 line is new."
    var sentence: String {
        func part(_ count: Int, _ one: String, _ many: String) -> String? {
            count == 0 ? nil : count == 1 ? "1 line \(one)" : "\(count) lines \(many)"
        }
        let parts = [
            part(changed, "changes", "change"), part(added, "is new", "are new"),
            part(removed, "goes away", "go away"),
        ].compactMap { $0 }
        return parts.isEmpty ? "Only empty lines change." : parts.joined(separator: ", ") + "."
    }

    /// "added 1 line" or "changed 3 lines", after the name of the agent.
    var deed: String {
        let total = changed + added + removed
        guard total > 0 else { return "changed empty lines" }
        let verb = changed + removed == 0 ? "added" : (changed + added == 0 ? "removed" : "changed")
        return "\(verb) \(total == 1 ? "1 line" : "\(total) lines")"
    }

    /// Each line with its line break.
    private static func split(_ text: String) -> [String] {
        let units = Array(text.utf16)
        return CanvasNoteMarkdown.lines(in: units).map {
            String(decoding: units[$0.start..<$0.end], as: UTF16.self)
        }
    }

    private static func shown(_ line: String) -> String {
        line.trimmingCharacters(in: .newlines).trimmingSpacesAtEnd
    }
}

nonisolated extension String {
    fileprivate var trimmingSpacesAtEnd: String {
        var text = self[...]
        while text.last?.isWhitespace == true { text.removeLast() }
        return String(text)
    }
}
