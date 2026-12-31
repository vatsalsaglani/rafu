import Foundation

// The plain lines of a view: what "Copy as text" gives and what VoiceOver
// reads. No state is told by a colour or an icon only.

extension ChatViewBlock {
    public var plainText: String {
        var lines: [String] = title.map { [$0] } ?? []
        func dash(_ text: String?) -> String { text.map { " - " + $0 } ?? "" }
        switch content {
        case .facts(let facts):
            for fact in facts {
                var line = fact.label + (fact.value.isEmpty ? "" : ": \(fact.value)")
                if let mark = fact.mark, mark != .good { line += " (\(mark.word(in: kind)))" }
                lines.append(line)
            }
        case .tests(let result):
            var counts: [String] = []
            for (count, word) in [
                (result.failed, "failed"), (result.passed, "passed"), (result.skipped, "skipped"),
            ] {
                if let count { counts.append("\(Self.grouped(count)) \(word)") }
            }
            if let time = result.time { counts.append(time) }
            if !counts.isEmpty { lines.append(counts.joined(separator: ", ")) }
            for failure in result.failures {
                let word =
                    switch failure.mark {
                    case .failed: "Failed: "
                    case .attention: "Check: "
                    case let mark?: mark.word(in: kind) + ": "
                    case nil: ""
                    }
                lines.append(
                    word + failure.name
                        + dash(failure.message) + (failure.place.map { " (\($0))" } ?? ""))
            }
        case .steps(let steps):
            for (index, step) in steps.enumerated() {
                let state = step.mark.map { "[\($0.word(in: kind))] " } ?? ""
                lines.append("\(index + 1). \(state)\(step.text)\(dash(step.note))")
            }
        case .files(let files):
            for file in files {
                var line = (file.mark.map { $0.word(in: kind) + " " } ?? "") + file.path
                if let added = file.added, added > 0 { line += " +\(added)" }
                if let removed = file.removed, removed > 0 { line += " -\(removed)" }
                lines.append(line + dash(file.note))
            }
        case .compare(let comparison):
            for row in comparison.rows {
                let cells = zip(comparison.heads, row.cells).dropFirst()
                    .map { "\($0) \($1)" }.joined(separator: "; ")
                lines.append(
                    row.cells[0] + (row.isRecommended ? " (recommended)" : "") + ": " + cells)
            }
        case .chart(let chart):
            lines += chart.bars.map { "\($0.label): \($0.text)" }
        case .timeline(let events):
            for event in events {
                var line =
                    (event.time.isEmpty ? "" : event.time + "  ") + event.title + dash(event.note)
                if let mark = event.mark, mark == .failed || mark == .attention {
                    line += " (\(mark.word(in: kind)))"
                }
                lines.append(line)
            }
        case .choice(let answers):
            for answer in answers {
                lines.append(
                    "\(answer.id)) \(answer.label)\(dash(answer.note))"
                        + (answer.isRecommended ? " (recommended)" : ""))
            }
        case .link(let links):
            lines += links.map { "\($0.title): \($0.target)\(dash($0.note))" }
        case .show(let files):
            func words(_ count: Int, _ noun: String) -> String? {
                count > 0 ? "\(count) \(noun)\(count == 1 ? "" : "s")" : nil
            }
            let sounds = files.count { ChatMediaKind(path: $0.path) == .sound }
            let videos = files.count { ChatMediaKind(path: $0.path) == .video }
            let others = files.count - sounds - videos
            let count = [words(sounds, "sound"), words(videos, "video"), words(others, "file")]
                .compactMap(\.self).joined(separator: ", ")
            lines = ["Shown: " + (title.map { "\($0), " } ?? "") + count]
        case .view:
            // The name means nothing to the user.
            lines = [title.map { "View: " + $0 } ?? "View"]
        }
        return lines.joined(separator: "\n")
    }

    /// The text of one row of the view, with the title before it so that the
    /// agent knows the place. Nil: there is no such row (the title line, the
    /// counts of a test run, or past the end). Only the kinds with rows have one.
    public func plainText(ofRow index: Int) -> String? {
        let lines = plainText.split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        var offset = title == nil ? 0 : 1
        // The counts are above the failed tests here, and no row of the view.
        if case .tests(let result) = content {
            offset = lines.count - result.failures.count
        }
        guard index >= 0, lines.indices.contains(index + offset) else { return nil }
        let head = title ?? kind.name
        let row = lines[index + offset]
        return row.isEmpty ? head : "\(head): \(row)"
    }

    /// `8,609`, the same on each Mac.
    private static func grouped(_ number: Int) -> String {
        var digits = String(number)
        var index = digits.count - 3
        while index > 0 {
            digits.insert(",", at: digits.index(digits.startIndex, offsetBy: index))
            index -= 3
        }
        return digits
    }
}

extension ChatReplyPart {
    public var plainText: String {
        switch self {
        case .text(let text): text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .view(let block, _): block.plainText
        case .notAView(let source, _, _): source
        }
    }
}

extension [ChatReplyPart] {
    /// The whole reply as plain text, in order.
    public var plainText: String {
        map(\.plainText).joined(separator: "\n\n")
    }
}
