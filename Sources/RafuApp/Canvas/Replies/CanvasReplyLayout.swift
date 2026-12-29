import Foundation

/// The sizes of the reply stack, from the prototype, and what folds when there is
/// no room. Pure.
nonisolated enum CanvasReplyLayout {
    /// The top row of a sheet, which is all of a slip.
    static let rowHeight = 32.0
    /// The slip of the messages between two agents is smaller.
    static let pairRowHeight = 26.0
    static let gap = 6.0
    static let slipRadius = 12.0
    static let sheetRadius = 16.0
    /// Above the small button, when the field is hidden.
    static let foldedWidth = 440.0
    static let sideMargin = 20.0
    /// The space that stays free above the stack.
    static let topMargin = 14.0
    /// The part of the board that the text of a sheet can take.
    static let sheetPart = 0.44
    static let sheetMaximum = 400.0
    /// The reply groups in view. The older ones are in one "+ N more agents" slip.
    static let shownAgents = 4
    /// One agent in the list of the folded slips, and in the digest.
    static let listRowHeight = 30.0

    static func gap(_ mode: CanvasReplyMode) -> Double { mode == .flow ? gap : 4 }

    static func radius(_ mode: CanvasReplyMode, isOpen: Bool) -> Double {
        guard mode == .flow else { return 10 }
        return isOpen ? sheetRadius : slipRadius
    }

    /// The field gets wider with the type scale, so the stack does also.
    static func width(boardWidth: Double, showsField: Bool, scale: Double = 1) -> Double {
        let widest = (showsField ? Double(CanvasMessageField.width) : foldedWidth) * scale
        return max(0, min(widest, boardWidth - 2 * sideMargin))
    }

    /// The most height of the text of the open sheet. A longer text scrolls.
    static func bodyLimit(boardHeight: Double) -> Double {
        max(0, min(sheetPart * boardHeight, sheetMaximum))
    }

    struct Arrangement: Equatable, Sendable {
        /// In the order of the stack: the first one is next to the field.
        let shown: [CanvasReplyGroup.ID]
        /// The slips of the messages between agents, above `shown`.
        let pairs: [CanvasReplyGroup.ID]
        /// The agents in the "+ N more agents" slip.
        let foldedCount: Int
        /// The pairs in the same slip.
        let foldedPairs: Int
        let height: Double
        /// The most height of the list of the folded slips. A longer list scrolls.
        let listLimit: Double

        var folds: Bool { foldedCount + foldedPairs > 0 }
    }

    /// The messages between agents fold first, then the oldest replies. The open
    /// object, a question and a problem never fold, and one reply always shows.
    ///
    /// - Parameters:
    ///   - pairs: The pairs that can be in view, oldest first.
    ///   - waitingPairs: The pairs that wait for a place.
    ///   - open: The open sheet, or the open pair.
    ///   - fieldHeight: What the message field and its margin take at the bottom.
    ///   - scale: The type scale of the user.
    static func arrange(
        _ groups: [CanvasReplyGroup], pairs: [CanvasReplyGroup.ID] = [], waitingPairs: Int = 0,
        open: CanvasReplyGroup.ID?, boardHeight: Double, fieldHeight: Double, scale: Double = 1
    ) -> Arrangement {
        let row = rowHeight * scale
        let slip = row + gap
        let room = boardHeight - fieldHeight - topMargin
        // The limit and not the height of the text now, so that no slip folds
        // while the sheet opens.
        let sheet = open == nil ? 0 : bodyLimit(boardHeight: boardHeight)
        var shown = groups.map(\.id)
        var folded = 0
        var shownPairs = pairs
        var foldedPairs = waitingPairs
        func height() -> Double {
            (shown + shownPairs).reduce(sheet + (folded + foldedPairs > 0 ? slip : 0)) {
                height, id in
                // A command or a notice can have some lines. A problem has its
                // reason and a button.
                let more =
                    switch id.kind {
                    case .reply: 0.0
                    case .pair: pairRowHeight / rowHeight - 1
                    case .question: 1.0
                    case .problem: 2.0
                    }
                return height + slip + more * row
            }
        }
        while height() > room, let newest = shownPairs.last(where: { $0 != open }) {
            shownPairs.removeAll { $0 == newest }
            foldedPairs += 1
        }
        while true {
            let replies = shown.filter { $0.kind == .reply }
            guard replies.count > shownAgents || height() > room, replies.count > 1,
                let oldest = replies.first(where: { $0 != open })
            else { break }
            shown.removeAll { $0 == oldest }
            folded += 1
        }
        let listRow = listRowHeight * scale
        return Arrangement(
            shown: shown, pairs: shownPairs, foldedCount: folded, foldedPairs: foldedPairs,
            height: height(),
            listLimit: min(max(2.5 * listRow, room - height()), 8 * listRow))
    }
}
