import Foundation

/// The kinds of view that an agent can write in a `rafu` block of a reply.
/// The raw value is the word on the first line of the block. A word that is not
/// here stays text.
public enum ChatViewKind: String, CaseIterable, Sendable {
    case facts, tests, steps, files, compare, chart, timeline, choice, link, show, view

    /// The name in words, for VoiceOver and for the reason of a wrong block.
    public var name: String {
        switch self {
        case .facts: "Facts"
        case .tests: "Test result"
        case .steps: "Steps"
        case .files: "Changed files"
        case .compare: "Comparison"
        case .chart: "Chart"
        case .timeline: "Timeline"
        case .choice: "Choice"
        case .link: "Link"
        case .show: "Pictures, sounds and files"
        case .view: "View"
        }
    }
}

/// The look that the agent asks for. The user's setting can win over it.
public enum ChatViewLook: String, CaseIterable, Sendable {
    case tint, card, flat
}

/// The mark at the start of a row. The same mark means the same in each kind.
public enum ChatViewMark: Character, CaseIterable, Sendable {
    case good = "+"
    case failed = "x"
    case attention = "!"
    case now = ">"
    case notYet = "-"
    case changed = "~"

    /// The mark in words. A kind can have its own word: a `+` step is "done"
    /// and a `+` file is "added".
    public func word(in kind: ChatViewKind) -> String {
        switch (kind, self) {
        case (.steps, .good): "done"
        case (.files, .good): "added"
        case (.files, .notYet): "removed"
        case (_, .good): "good"
        case (_, .failed): "failed"
        case (_, .attention): "attention"
        case (_, .now): "now"
        case (_, .notYet): "not yet"
        case (_, .changed): "changed"
        }
    }
}

/// The limits of the notation. A size is in bytes of UTF-8.
public enum ChatViewLimits {
    /// A longer reply is plain text, as a whole.
    public static let replyBytes = 24_000
    /// Block 7 and later of one reply stay text. A wrong block counts too.
    public static let viewsPerReply = 6
    /// The lines between the two fence lines, with one byte for each line break.
    public static let blockBytes = 4_096
    /// The most rows of any kind. Each kind has its own range too.
    public static let rowsPerBlock = 48
    /// The skill asks for this size. A longer cell shows whole, up to `longCellBytes`.
    public static let cellBytes = 200
    public static let longCellBytes = 600
    /// A path of a `show` row: a temporary folder can have a long one.
    public static let pathBytes = ChatAttachmentLimits.pathBytes
    /// The skill asks for this size. A longer title shows, up to `longTitleBytes`.
    public static let titleBytes = 80
    public static let longTitleBytes = 240
    /// Agents write a word there, such as `worktrees` or `remove`.
    public static let unitCharacters = 24
    public static let answerIDBytes = 24
    /// The largest count of tests or lines, so that a total cannot overflow.
    public static let largestCount = 1_000_000_000
}

/// One view that a reply describes: the words and numbers of the agent, after
/// they passed all rules. It holds no action, colour, icon or size.
public struct ChatViewBlock: Equatable, Sendable {
    /// Nil when the block names no look. Nothing chooses a default here.
    public let look: ChatViewLook?
    /// Nil when the block has no title. A choice always has one: its question.
    public let title: String?
    public let content: Content
    /// What the reader repaired. Empty for a block that follows all rules.
    public var repairs: [ChatViewRepair] = []

    public var kind: ChatViewKind {
        switch content {
        case .facts: .facts
        case .tests: .tests
        case .steps: .steps
        case .files: .files
        case .compare: .compare
        case .chart: .chart
        case .timeline: .timeline
        case .choice: .choice
        case .link: .link
        case .show: .show
        case .view: .view
        }
    }

    /// The rows of the view. Each list has the order that the agent wrote.
    public enum Content: Equatable, Sendable {
        case facts([Fact])
        case tests(TestResult)
        case steps([Step])
        case files([FileChange])
        case compare(Comparison)
        case chart(Chart)
        case timeline([Event])
        case choice([Answer])
        case link([Link])
        /// Files to show in the reply. No path was examined.
        case show([Shown])
        /// A rich view that the agent made with the tool `reply_view`. Only
        /// `ChatViewStore` knows if it exists for this conversation.
        case view(name: ChatViewName)
    }

    public struct Fact: Equatable, Sendable {
        public let mark: ChatViewMark?
        public let label: String
        /// Empty for a row that is only a text.
        public let value: String
    }

    public struct TestResult: Equatable, Sendable {
        /// Nil when the block does not give the count. Without `passed` and `failed`,
        /// the block names tests.
        public let passed: Int?
        public let failed: Int?
        public let skipped: Int?
        /// The duration as written, for example `41 s`, `66.4 ms` or `2m 13s`.
        public let time: String?
        /// The tests that the block names.
        public let failures: [TestFailure]

        /// True when the count of failed tests is more than the block names.
        public var hasUnnamedFailures: Bool {
            (failed ?? 0) > failures.count { $0.mark == .failed }
        }
    }

    public struct TestFailure: Equatable, Sendable {
        /// Nil when the agent wrote none.
        public let mark: ChatViewMark?
        public let name: String
        public let message: String?
        public let place: String?
    }

    public struct Step: Equatable, Sendable {
        /// Nil when the agent wrote none: the state is not known.
        public let mark: ChatViewMark?
        public let text: String
        public let note: String?
    }

    public struct FileChange: Equatable, Sendable {
        /// `good` (added), `changed` or `notYet` (removed). Nil when the agent wrote
        /// none.
        public let mark: ChatViewMark?
        /// Absolute, from the home folder, or relative to the folder of the agent, and
        /// a line can follow. The file was not examined; a host must apply its own
        /// path rule before it opens it.
        public let path: String
        public let added: Int?
        public let removed: Int?
        public let note: String?
    }

    public struct Comparison: Equatable, Sendable {
        /// The column heads. Each row has the same number of cells.
        public let heads: [String]
        public let rows: [ComparisonRow]
    }

    public struct ComparisonRow: Equatable, Sendable {
        public let isRecommended: Bool
        public let cells: [String]
    }

    public struct Chart: Equatable, Sendable {
        /// The one unit of all values. Nil when the values have none.
        public let unit: String?
        public let bars: [Bar]
    }

    public struct Bar: Equatable, Sendable {
        public let label: String
        /// Zero or more, and finite.
        public let value: Double
        /// The value as written, with its unit.
        public let text: String
    }

    public struct Event: Equatable, Sendable {
        public let mark: ChatViewMark?
        /// Empty when the row has no time.
        public let time: String
        public let title: String
        public let note: String?
    }

    public struct Answer: Equatable, Sendable {
        /// ASCII letters, digits, `-` and `_`, unique in the view.
        public let id: String
        public let label: String
        public let note: String?
        /// At most one answer of a choice.
        public let isRecommended: Bool
    }

    public struct Link: Equatable, Sendable {
        public let title: String
        /// An `https://` address, or a path as in `FileChange`.
        public let target: String
        public let note: String?
        public let destination: Destination
    }

    public struct Shown: Equatable, Sendable {
        /// Absolute, from the home folder (`~/`), a `file:` address, or relative to
        /// the project.
        public let path: String
        public let caption: String?
        /// One of the two pictures to compare. Two rows have it, or none.
        public let isInPair: Bool
    }

    public enum Destination: Equatable, Sendable {
        case web, file
    }
}

// Each value here holds text of a reply, so printing it shows none of it.

extension ChatViewBlock: ChatRedactedDescription {
    public var redactedSummary: String { "ChatViewBlock(\(kind.rawValue))" }
}
extension ChatViewBlock.Content: ChatRedactedDescription {
    public var redactedSummary: String { "ChatViewBlock.Content" }
}
extension ChatViewBlock.Fact: ChatRedactedDescription {
    public var redactedSummary: String { "ChatViewBlock.Fact" }
}
extension ChatViewBlock.TestResult: ChatRedactedDescription {
    public var redactedSummary: String {
        "ChatViewBlock.TestResult(\(failures.count) named)"
    }
}
extension ChatViewBlock.TestFailure: ChatRedactedDescription {
    public var redactedSummary: String { "ChatViewBlock.TestFailure" }
}
extension ChatViewBlock.Step: ChatRedactedDescription {
    public var redactedSummary: String { "ChatViewBlock.Step" }
}
extension ChatViewBlock.FileChange: ChatRedactedDescription {
    public var redactedSummary: String { "ChatViewBlock.FileChange" }
}
extension ChatViewBlock.Comparison: ChatRedactedDescription {
    public var redactedSummary: String { "ChatViewBlock.Comparison(\(rows.count) rows)" }
}
extension ChatViewBlock.ComparisonRow: ChatRedactedDescription {
    public var redactedSummary: String { "ChatViewBlock.ComparisonRow" }
}
extension ChatViewBlock.Chart: ChatRedactedDescription {
    public var redactedSummary: String { "ChatViewBlock.Chart(\(bars.count) bars)" }
}
extension ChatViewBlock.Bar: ChatRedactedDescription {
    public var redactedSummary: String { "ChatViewBlock.Bar" }
}
extension ChatViewBlock.Event: ChatRedactedDescription {
    public var redactedSummary: String { "ChatViewBlock.Event" }
}
extension ChatViewBlock.Answer: ChatRedactedDescription {
    public var redactedSummary: String { "ChatViewBlock.Answer" }
}
extension ChatViewBlock.Shown: ChatRedactedDescription {
    public var redactedSummary: String { "ChatViewBlock.Shown" }
}
extension ChatViewBlock.Link: ChatRedactedDescription {
    public var redactedSummary: String { "ChatViewBlock.Link" }
}
