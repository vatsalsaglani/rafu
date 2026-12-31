import Foundation
import Testing

@testable import RafuCore

/// The rows are from a recording of Claude Code 2.1.358 (2026-12-31, 90
/// columns), with invented text for the account and the folder.
@Suite("The input box of Claude Code")
struct ClaudePromptScreenTests {
    private static func rule(_ width: Int = 90) -> String { String(repeating: "─", count: width) }

    /// The placeholder comes after a no-break space.
    private static func box(
        _ input: String = "❯\u{a0}Try \"fix typecheck errors\"", width: Int = 90,
        below: [String] = ["  ⏵⏵ auto mode on (shift+tab to cycle)"]
    ) -> [String] {
        [rule(width), input, rule(width)] + below
    }

    private static let welcome = [
        "", " ▐▛███▜▌   Claude Code v2.1.358", "▝▜█████▛▘  A model", "  ▘▘ ▝▝    ~/project", "",
        "▎ Channels (experimental) messages from server:rafu inject directly in this session ·",
        "▎ restart without --dangerously-load-development-channels to stop",
    ]

    /// The program moves the cursor over the gaps, so their cells are NUL.
    private static let warning = [
        rule(),
        "\0\0WARNING:\0Loading\0development\0channels", "",
        "\0\0--dangerously-load-development-channels\0is\0for\0local\0channel\0development\0only.\0Do\0not",
        "\0\0use\0this\0option\0to\0run\0channels\0you\0have\0downloaded\0off\0the\0internet.", "",
        "\0\0Please\0use\0--channels\0to\0run\0a\0list\0of\0approved\0channels.", "",
        "\0\0Channels:\0server:rafu", "",
        "\0\0❯\01.\0I\0am\0using\0this\0for\0local\0development", "\0\0\0\02.\0Exit", "",
        "\0\0enter\0to\0confirm\0·\0esc\0to\0cancel",
    ]

    private static let trust = [
        rule(), " Accessing workspace:", "", " /Users/example/project", "",
        " Quick safety check: Is this a project you created or one you trust?", "",
        " ❯ 1. Yes, I trust this folder", "   2. No, exit", "",
        " Enter to confirm · Esc to cancel",
    ]

    @Test("The box shows after the start, with blank rows around it")
    func start() {
        let blank = Array(repeating: "", count: 24)
        #expect(ClaudePromptScreen.showsInputBox(Self.welcome + blank + Self.box()))
        // The rows of the user's picture: bypass mode and an empty prompt.
        let bypass = ["  ⏵⏵ bypass permissions on (shift+tab to cycle) · ← 3 agents", "", ""]
        #expect(ClaudePromptScreen.showsInputBox(Self.welcome + Self.box("❯ ", below: bypass)))
        #expect(ClaudePromptScreen.showsInputBox(Self.box("❯", below: [])))
    }

    /// Recorded with `claude --name` on 2026-12-31. The name goes to the right
    /// end of the upper line, with one `─` after it.
    @Test("The name of the conversation in the upper line")
    func named() {
        for name in ["Parser review of the week", "修正 🧶", String(repeating: "long ", count: 16)] {
            let line = String(repeating: "─", count: 88 - name.count) + " " + name + " ─"
            #expect(
                ClaudePromptScreen.showsInputBox(
                    Self.welcome + [line] + Self.box().dropFirst()))
        }
        // The name is never in the lower line, and text alone is no line.
        #expect(!ClaudePromptScreen.showsInputBox([Self.rule(), "❯ ", "─── a name of a chat ─"]))
        #expect(
            !ClaudePromptScreen.showsInputBox(
                ["A row of text that is long enough"] + Self.box().dropFirst()))
    }

    @Test("Cells that were never written count as spaces")
    func nulCells() {
        let rows = Self.box(
            "❯\0write\0a\0test\0\0", below: ["\0\0⏵⏵\0auto\0mode\0on\0\0\0"])
        #expect(
            ClaudePromptScreen.showsInputBox(
                [Self.rule() + "\0\0", rows[1], Self.rule() + "\0", rows[3], "\0\0"]))
    }

    @Test("Text in the box is no matter", arguments: [60, 90, 200])
    func text(width: Int) {
        #expect(ClaudePromptScreen.showsInputBox(Self.box("❯ fix the parser", width: width)))
        #expect(ClaudePromptScreen.showsInputBox(Self.box("❯ 12 tests fail", width: width)))
    }

    @Test("The channel warning and the folder question are no box")
    func questions() {
        #expect(CanvasChannelPrompt.matches(Self.warning))
        #expect(!ClaudePromptScreen.showsInputBox(Self.warning))
        #expect(CanvasChannelPrompt.isFolderTrust(Self.trust))
        #expect(!ClaudePromptScreen.showsInputBox(Self.trust))
    }

    @Test("A list with options between two lines is no box")
    func optionList() {
        let options = [
            "❯ 1. Resume from summary (instant, recommended)", "  2. Resume full session as-is",
        ]
        #expect(!ClaudePromptScreen.showsInputBox([Self.rule()] + options + [Self.rule()]))
        #expect(!ClaudePromptScreen.showsInputBox(Self.box(options[0])))
        #expect(!ClaudePromptScreen.showsInputBox(Self.box("❯1. Yes")))
        let plain = ["❯ Resume from summary", "  Resume full session as-is"]
        #expect(!ClaudePromptScreen.showsInputBox([Self.rule()] + plain + [Self.rule()]))
    }

    @Test("A box in the text of a conversation is no input box")
    func quotedBox() {
        let approval = [
            Self.rule(), " Bash command", "", "   swift test", "", " Do you want to proceed?",
            " ❯ 1. Yes", "   2. No", "", " Esc to cancel",
        ]
        #expect(!ClaudePromptScreen.showsInputBox(Self.box("❯ quoted", below: []) + approval))
        // The question has no line of its own.
        #expect(
            !ClaudePromptScreen.showsInputBox(
                Self.box("❯ quoted", below: []) + approval.dropFirst()))
        #expect(!ClaudePromptScreen.showsInputBox(Self.box("❯ quoted", below: ["❯ Yes", "  No"])))
        let text = (1...9).map { "  Line \($0) of the reply" }
        #expect(!ClaudePromptScreen.showsInputBox(Self.box("❯ quoted", below: text)))
        // A reply has a margin.
        #expect(!ClaudePromptScreen.showsInputBox(Self.box(below: []).map { "  " + $0 }))
    }

    @Test("Other screens are no box")
    func others() {
        #expect(!ClaudePromptScreen.showsInputBox([]))
        #expect(!ClaudePromptScreen.showsInputBox(Self.welcome))
        #expect(!ClaudePromptScreen.showsInputBox(["$ claude --resume"]))
        #expect(!ClaudePromptScreen.showsInputBox(Self.box(width: 19)))
        #expect(!ClaudePromptScreen.showsInputBox([Self.rule(), "> hello", Self.rule()]))
        #expect(!ClaudePromptScreen.showsInputBox([Self.rule(), "❯ a", "  b", Self.rule()]))
    }
}
