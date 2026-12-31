import AppKit
import SwiftUI

@testable import RafuApp

/// Invented replies for the text view of the chat.
enum ChatReplyTextSamples {
    /// All that a run of text can have.
    static let long = """
        ## What I changed

        The loom now reads the **warp plan** before it starts, so a wrong thread count stops the run early. The rule is in [the weave notes](https://example.com/weave), and the check is in `check(plan:reed:)`.

        1. Read the plan from `plan.toml`.
        2. Compare the thread count with the reed. The reed has a fixed number of dents, so one wrong thread moves each pattern to the side.
           - A difference of *one* is a warning.
           - A larger difference stops the run.
             - The operator sees which half of the reed is wrong.
        3. Write the result to the log.

        ```swift
        func check(plan: Plan, reed: Reed) throws {
            // Each dent holds the same number of threads.
            let count = reed.dents * reed.perDent
            guard plan.threads == count else { throw LoomError.count(plan.threads, count) }
        }
        ```

        ### Old plans

        > A note from the plan: the old plans have no reed entry, so the loom takes the number of dents from the last run and *writes* it to the plan.

        - The tests pass.
        - One open point stays: the selvedge threads are not in the count.

        The next step is the **second** shuttle. Tell me when the new reed is on the loom.
        """

    static let small: [String] = [
        "One line.",
        "Two paragraphs of a reply.\n\nThis is the second one, and it is long enough that it must wrap at each of the widths of this test, two times or more at the small one.",
        "# One\n\nText\n\n## Two\n\n### Three\n\n#### Four\n\n##### Five\n\n###### Six\n\nEnd",
        "- one\n- two\n  - inner\n    - deep\n      - deeper\n- three",
        "- one\n\n- two\n\n  a second paragraph\n\n- three",
        "Before\n\n9. nine\n10. ten\n11. eleven, with a text that is long enough to wrap at the small width of this test\n\nAfter",
        "1. one\n   ```swift\n   let a = 1\n   ```\n2. two\n\n   > quoted",
        "- [ ] open\n- [x] done\n\nAfter",
        "> one\n>\n> two\n> > inner\n\nAfter",
        "> - a list in a quote\n> - two\n\n1. > a quote in a list\n2. b",
        "```\nplain\n\n  code\n```\n\nAfter `code` **bold `code`** *it* ~~old~~.",
        "Above\n\n***\n\nBelow",
        "Soft\nbreak and hard  \nbreak, a<br>tag and <b>html</b>.",
        "<div>\nhtml\n</div>\n\nAfter",
        "- ## A heading in a list\n- text\n\nAfter",
        "Text\n- list with no empty line\n- two\n\n    indented code",
    ]

    /// About 18,000 bytes.
    static let veryLong = Array(repeating: long, count: 12).joined(separator: "\n\n")
}

@MainActor
enum ChatReplyTextRig {
    static func rig(
        _ text: String, isSelectable: Bool, width: CGFloat,
        theme: RafuTheme = RafuThemeCatalog.indigo,
        reading: AppearanceReadingTextSize = .standard, padding: CGFloat = 0
    ) -> ChatViewRig {
        ChatViewRig(
            width: width, theme: theme, reading: reading,
            ChatReplyText(text: text).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(padding)
                .environment(\.chatSelectableReplies, isSelectable))
    }

    static func textViews(in view: NSView) -> [ChatReplyTextView] {
        if let view = view as? ChatReplyTextView { return [view] }
        return view.subviews.flatMap(textViews)
    }
}
