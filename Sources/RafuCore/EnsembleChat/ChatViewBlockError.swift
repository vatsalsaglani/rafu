import Foundation

/// The rule that a `rafu` block broke. The block then stays text.
///
/// For a log, use `category`: it never holds text of the reply. `message` is
/// for the user and can hold the word that Rafu does not know.
public enum ChatViewBlockError: Error, Equatable, Sendable {
    case noEndLine
    case tooManyViews
    case blockTooLarge
    case noKind
    case badFirstLine
    case unknownKind(String)
    case unknownLook(String)
    case titleTooLarge
    case choiceWithoutTitle
    case emptyLine
    case tooFewRows(minimum: Int)
    case tooManyRows(maximum: Int)
    case controlCharacter
    case rowNotAtLeftEdge
    case emptyCell
    case cellTooLarge
    case markNotPermitted(ChatViewMark, ChatViewKind)
    case markMissing(ChatViewKind)
    case cellCount(ChatViewKind, found: Int)
    case headRowHasMark(ChatViewKind)
    case secondMarkedRow(ChatViewKind)
    case repeatedLabel
    case badTestCounts
    case noPassedOrFailedCount
    case failureWithoutMark
    case moreNamedFailuresThanCount
    case pathOutsideProject
    case badFileCounts
    case unevenRows(cells: Int)
    case badNumber
    case mixedUnits
    case numberBelowZero
    case badAnswerID
    case repeatedAnswerID
    case badLinkTarget
    case badShownPath
    case badPair
    case badViewName

    /// The reason in words.
    public var message: String {
        switch self {
        case .noEndLine: "The block has no end line."
        case .tooManyViews:
            "A reply can have \(ChatViewLimits.viewsPerReply) views. This block is one more."
        case .blockTooLarge: "The block has more than 4,096 bytes."
        case .noKind: "The first line must name the kind of view."
        case .badFirstLine:
            "The first line must be a kind, then a look if you want one (tint, card or flat), "
                + "then a colon, a space and a title if you want one."
        case .unknownKind(let word): "Rafu does not know the kind \"\(Self.short(word))\"."
        case .unknownLook(let word):
            "Rafu does not know the look \"\(Self.short(word))\". Permitted: tint, card, flat."
        case .titleTooLarge: "The title has more than \(ChatViewLimits.titleBytes) bytes."
        case .choiceWithoutTitle: "A choice must have its question as the title."
        case .emptyLine: "A block must not have an empty line."
        case .tooFewRows(let minimum):
            minimum == 1
                ? "This kind needs a row."
                : "This kind needs \(minimum) rows or more. Use a sentence for less."
        case .tooManyRows(let maximum):
            "This kind permits \(maximum) \(maximum == 1 ? "row" : "rows")."
        case .controlCharacter: "A line has a control character."
        case .rowNotAtLeftEdge: "A row must start at the left edge."
        case .emptyCell: "A row has an empty cell."
        case .cellTooLarge: "A cell has more than \(ChatViewLimits.cellBytes) bytes."
        case .markNotPermitted(let mark, let kind):
            "The mark \"\(mark.rawValue)\" has no meaning in \(kind.name.lowercased()). "
                + "Permitted: \(Self.marks(of: kind))."
        case .markMissing(let kind):
            "Each row of \(kind.name.lowercased()) starts with one of the marks "
                + "\(Self.marks(of: kind)) and a space."
        case .cellCount(let kind, let found):
            "A row of \(kind.name.lowercased()) has \(Self.cells(of: kind)) cells. "
                + "This row has \(found)."
        case .headRowHasMark(let kind):
            kind == .tests
                ? "The first row gives the counts. It has no mark."
                : "The first row gives the column heads. It has no mark."
        case .secondMarkedRow(let kind):
            switch kind {
            case .steps: "Only one step can be the step in work."
            case .choice: "Only one answer can have the mark for \"recommended\"."
            default: "Only one row can have the mark for \"recommended\"."
            }
        case .repeatedLabel: "Two rows have the same label."
        case .badTestCounts:
            "The first row gives the counts, for example: 412 passed | 1 failed | 3 skipped | 41 s."
        case .noPassedOrFailedCount:
            "The first row must give the number that passed or failed."
        case .failureWithoutMark:
            "A row below the counts is one failed test. It starts with x and a space."
        case .moreNamedFailuresThanCount:
            "The block names more failed tests than its count of failed tests."
        case .pathOutsideProject: "A path is relative to the project and has no \"..\"."
        case .badFileCounts: "The second cell gives the counts, for example +42 -7."
        case .unevenRows(let cells): "Each row must have \(cells) cells, as the first row."
        case .badNumber:
            "The second cell is a number, with or without a unit of at most "
                + "\(ChatViewLimits.unitCharacters) characters."
        case .mixedUnits: "All rows must have the same unit."
        case .numberBelowZero: "This chart shows no number below zero."
        case .badAnswerID:
            "The first cell is an id: at most \(ChatViewLimits.answerIDBytes) letters, digits, "
                + "\"-\" or \"_\", with no space."
        case .repeatedAnswerID: "Two answers have the same id."
        case .badLinkTarget: "The second cell is an https address, or a path in the project."
        case .badShownPath: "The first cell is the path of a file on this Mac."
        case .badPair:
            "The mark \"~\" is for exactly two pictures: before and after."
        case .badViewName: "The second line is not a name that Rafu gave to a view."
        }
    }

    /// The name of the case only: safe for a log.
    public var category: String {
        switch self {
        case .noEndLine: "noEndLine"
        case .tooManyViews: "tooManyViews"
        case .blockTooLarge: "blockTooLarge"
        case .noKind: "noKind"
        case .badFirstLine: "badFirstLine"
        case .unknownKind: "unknownKind"
        case .unknownLook: "unknownLook"
        case .titleTooLarge: "titleTooLarge"
        case .choiceWithoutTitle: "choiceWithoutTitle"
        case .emptyLine: "emptyLine"
        case .tooFewRows: "tooFewRows"
        case .tooManyRows: "tooManyRows"
        case .controlCharacter: "controlCharacter"
        case .rowNotAtLeftEdge: "rowNotAtLeftEdge"
        case .emptyCell: "emptyCell"
        case .cellTooLarge: "cellTooLarge"
        case .markNotPermitted: "markNotPermitted"
        case .markMissing: "markMissing"
        case .cellCount: "cellCount"
        case .headRowHasMark: "headRowHasMark"
        case .secondMarkedRow: "secondMarkedRow"
        case .repeatedLabel: "repeatedLabel"
        case .badTestCounts: "badTestCounts"
        case .noPassedOrFailedCount: "noPassedOrFailedCount"
        case .failureWithoutMark: "failureWithoutMark"
        case .moreNamedFailuresThanCount: "moreNamedFailuresThanCount"
        case .pathOutsideProject: "pathOutsideProject"
        case .badFileCounts: "badFileCounts"
        case .unevenRows: "unevenRows"
        case .badNumber: "badNumber"
        case .mixedUnits: "mixedUnits"
        case .numberBelowZero: "numberBelowZero"
        case .badAnswerID: "badAnswerID"
        case .repeatedAnswerID: "repeatedAnswerID"
        case .badLinkTarget: "badLinkTarget"
        case .badShownPath: "badShownPath"
        case .badPair: "badPair"
        case .badViewName: "badViewName"
        }
    }

    /// A word of the agent in a message can be as long as a block.
    private static func short(_ word: String) -> String {
        word.count <= 24 ? word : String(word.prefix(24)) + "…"
    }

    private static func marks(of kind: ChatViewKind) -> String {
        kind.rules.marks.map { String($0.rawValue) }.joined(separator: " ")
    }

    private static func cells(of kind: ChatViewKind) -> String {
        let cells = kind.rules.cells
        return cells.lowerBound == cells.upperBound
            ? "\(cells.lowerBound)" : "\(cells.lowerBound) to \(cells.upperBound)"
    }
}

extension ChatViewBlockError: ChatRedactedDescription {
    public var redactedSummary: String { "ChatViewBlockError.\(category)" }
}
