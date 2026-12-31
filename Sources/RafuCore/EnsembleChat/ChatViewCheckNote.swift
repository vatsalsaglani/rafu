import Foundation

/// The note that tells an agent which `rafu` blocks of its last reply Rafu could
/// not draw. The `Stop` hook gives it, and so does the button "Ask to fix".
///
/// It holds the number of a block, the number of a line and Rafu's own words. It
/// never holds text of the agent.
public enum ChatViewCheckNote {
    /// A block that Rafu cannot draw.
    struct Fault: Equatable {
        /// 1 is the first `rafu` block of the reply.
        let block: Int
        /// The line after the fence line, from 1.
        let line: Int?
        let reason: ChatViewBlockError
    }

    static let maximumBytes = 1_024

    private static let lead = "Rafu could not draw a view block of your last reply."
    private static let end = "Do not write the rest of your reply again."

    /// The note for a reply. Nil when there is nothing that the agent can correct.
    public static func text(for reply: String) -> String? {
        let faults = faults(in: reply)
        guard !faults.isEmpty else { return nil }
        let long = text(faults, hasRules: true)
        return long.utf8.count <= maximumBytes ? long : text(faults, hasRules: false)
    }

    static func faults(in reply: String) -> [Fault] {
        var block = 0
        return ChatReplySplitter.parts(of: reply).compactMap { part in
            switch part {
            case .text: return nil
            case .view:
                block += 1
                return nil
            case .notAView(let source, let reason, let line):
                block += 1
                switch reason {
                // No other text of this block would help.
                case .tooManyViews: return nil
                // It took the rest of the reply. A corrected block in its place
                // would hide that text.
                case .noEndLine where hasTextAfterBlankLine(source): return nil
                default:
                    return Fault(
                        block: block, line: line.flatMap { $0 > 0 ? $0 : nil }, reason: reason)
                }
            }
        }
    }

    private static func text(_ faults: [Fault], hasRules: Bool) -> String {
        let blocks = faults.map { fault in
            "Block \(fault.block)" + (fault.line.map { ", line \($0)" } ?? "")
                + (hasRules ? ": " + fault.reason.rule : ".")
        }
        let request =
            faults.count == 1
            ? "Write only the corrected rafu block now, complete, with no other text."
            : "Write only the \(faults.count) corrected rafu blocks now, complete, in the same "
                + "order, with no other text."
        return ([lead] + blocks + [request, end]).joined(separator: " ")
    }

    private static func hasTextAfterBlankLine(_ source: String) -> Bool {
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        let blank = lines.firstIndex { $0.allSatisfy(\.isWhitespace) }
        return blank.map { lines[$0...].contains { !$0.allSatisfy(\.isWhitespace) } } ?? false
    }

    /// The numbers of the blocks that a note names. Nil when the text is no note.
    public static func blocks(in text: String) -> [Int]? {
        guard text.utf8.count <= 2 * maximumBytes else { return nil }
        // A terminal can break a typed line.
        let text = ChatPendingReconciler.normalized(text)
        guard text.hasPrefix(lead), text.hasSuffix(end) else { return nil }
        let numbers = text.matches(of: /\ Block ([0-9]{1,3})(?:, line [0-9]{1,5})?[:.]/)
            .compactMap { Int($0.1) }
        // They rise, as the note wrote them.
        guard !numbers.isEmpty, zip(numbers, numbers.dropFirst()).allSatisfy({ $0 < $1 }) else {
            return nil
        }
        return numbers
    }
}
