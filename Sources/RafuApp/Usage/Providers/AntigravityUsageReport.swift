import Foundation

/// Why the hidden `agy -p /usage` run gave no usage. Only the case name is
/// logged; never the output text.
nonisolated enum AntigravityCLIUsageError: Error, Sendable, Equatable {
    /// No `agy` in the curated search path.
    case notFound
    /// The run did not end inside the time limit.
    case timeout
    /// The run ended with this exit code (not 0).
    case failed(Int32)
    /// The output was not a complete, valid usage report.
    case badOutput
    /// The output says that `agy` is not signed in.
    case notSignedIn
    /// The private run folder is not a real, private, empty folder.
    case unsafeFolder

    /// The word that the single log line of a run uses.
    var logState: String {
        switch self {
        case .notFound: "not-found"
        case .timeout: "timeout"
        case .failed: "failed"
        case .badOutput: "bad-output"
        case .notSignedIn: "not-signed-in"
        case .unsafeFolder: "unsafe-folder"
        }
    }
}

/// The strict parser of the `agy -p /usage` output (agy 1.5.20, 1.5.32). Each
/// line is four tab-separated fields:
///
///     <model group> TAB <Weekly|Five Hour> Limit Remaining TAB <N>% TAB <ISO-8601 reset>
///
/// The reset field may be empty (agy 1.5.32) or the epoch (agy 1.5.20); both
/// mean that `agy` knows no reset time.
///
/// The output form is not a vendor contract, so the parser refuses the whole
/// report when one line is in doubt: a wrong number is worse than no number.
/// The percent is the part that REMAINS; `UsageWindow.percent` is the used part.
nonisolated enum AntigravityUsageReport {
    static let maximumBytes = 4 * 1_024
    static let maximumLines = 8
    static let maximumGroupLength = 40

    private static let fiveHourLimit = "Five Hour Limit Remaining"
    private static let weeklyLimit = "Weekly Limit Remaining"

    /// A reset at or before this date (for example `1970-01-01T00:00:00Z`)
    /// means that `agy` knows no reset time.
    static let earliestRealReset = Date(timeIntervalSince1970: 946_684_800)  // 2000-01-01

    private enum Limit: Equatable {
        case fiveHour, weekly
    }

    private struct Line {
        let group: String
        let limit: Limit
        let remaining: Double
        let resetsAt: Date?
    }

    /// The four windows of a valid report, in this order: for each group in
    /// the order of first sight, the five-hour window and then the weekly one.
    static func windows(from data: Data) throws(AntigravityCLIUsageError) -> [UsageWindow] {
        guard data.count <= maximumBytes, let raw = String(data: data, encoding: .utf8) else {
            throw .badOutput
        }
        let text = stripEscapeSequences(raw).replacingOccurrences(of: "\r", with: "")
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

        let parsed = lines.map(parseLine)
        let good = parsed.compactMap { $0 }
        if good.isEmpty {
            throw signedOutText(text) ? .notSignedIn : .badOutput
        }
        guard good.count == lines.count, (1...maximumLines).contains(good.count) else {
            throw .badOutput
        }

        var groups: [String] = []
        var byKey: [String: Line] = [:]
        for line in good {
            let key = "\(line.group)\t\(line.limit == .fiveHour ? "5h" : "7d")"
            guard byKey[key] == nil else { throw .badOutput }
            byKey[key] = line
            if !groups.contains(line.group) { groups.append(line.group) }
        }

        var windows: [UsageWindow] = []
        for group in groups {
            let label = displayLabel(for: group)
            if let line = byKey["\(group)\t5h"] {
                windows.append(window(line, label: label + " 5h", minutes: 300))
            }
            if let line = byKey["\(group)\t7d"] {
                windows.append(window(line, label: label + " 7d", minutes: 10_080))
            }
        }
        return windows
    }

    /// "Gemini Models" → "Gemini", "Claude and GPT models" → "Claude and GPT";
    /// another group shows as its cleaned text.
    static func displayLabel(for group: String) -> String {
        switch group {
        case "Gemini Models": "Gemini"
        case "Claude and GPT models": "Claude and GPT"
        default: group
        }
    }

    private static func window(_ line: Line, label: String, minutes: Int) -> UsageWindow {
        UsageWindow(
            label: label,
            percent: 100 - line.remaining,
            tokens: nil,
            resetsAt: line.resetsAt,
            windowMinutes: minutes)
    }

    private static func parseLine(_ line: String) -> Line? {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard fields.count == 4 else { return nil }

        let group = fields[0]
        guard !group.isEmpty, group.count <= maximumGroupLength,
            !group.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }

        let limit: Limit
        switch fields[1] {
        case fiveHourLimit: limit = .fiveHour
        case weeklyLimit: limit = .weekly
        default: return nil
        }

        guard let remaining = parsePercent(fields[2]) else { return nil }
        // agy 1.5.32 leaves the reset field empty when it knows no reset time.
        // An empty field is "no reset"; any other text must be a valid date.
        let resetsAt: Date?
        if fields[3].isEmpty {
            resetsAt = nil
        } else {
            guard let date = UsageDateParsing.parseISO8601Fractional(fields[3]) else { return nil }
            resetsAt = date > earliestRealReset ? date : nil
        }
        return Line(group: group, limit: limit, remaining: remaining, resetsAt: resetsAt)
    }

    /// `<digits>[.<digits>]%`, from 0 to 100.
    private static func parsePercent(_ field: String) -> Double? {
        guard field.hasSuffix("%") else { return nil }
        let number = field.dropLast()
        let parts = number.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count),
            parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
            parts[0].count <= 3,
            let value = Double(number), (0...100).contains(value)
        else { return nil }
        return value
    }

    /// Only chooses the logged state; the signed-out text is not verified.
    private static func signedOutText(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("authentication required") || lower.contains("sign in")
            || lower.contains("not logged in")
    }

    /// Removes ANSI CSI (`ESC [ … final`) and OSC (`ESC ] … BEL` or
    /// `ESC ] … ESC \`) sequences, and any other `ESC x` pair.
    static func stripEscapeSequences(_ text: String) -> String {
        guard text.unicodeScalars.contains("\u{1B}") else { return text }
        var result = String.UnicodeScalarView()
        var scalars = text.unicodeScalars.makeIterator()
        while let scalar = scalars.next() {
            guard scalar == "\u{1B}" else {
                result.append(scalar)
                continue
            }
            guard let kind = scalars.next() else { break }
            switch kind {
            case "[":
                while let next = scalars.next() {
                    if (0x40...0x7E).contains(next.value) { break }
                }
            case "]":
                var previousWasEscape = false
                while let next = scalars.next() {
                    if next == "\u{07}" || (previousWasEscape && next == "\\") { break }
                    previousWasEscape = next == "\u{1B}"
                }
            default:
                break
            }
        }
        return String(result)
    }
}
