// A hand-written approximation of the idle session recap of `grok` 2.0.21
// (100 columns), from a screenshot, not a pty capture: the recap rows and the
// frame label are approximate. The bottom rows (input row with the
// `Build anything` placeholder and the scrollback hint row) are the same as
// the captured scrollback focus screens of 2.0.13 at 60 and 70 columns.

enum GrokRecapScreenFixtures {
    /// 100 columns, after the automatic idle session recap.
    static let recap100: [String] = [
        "  main ~/Projects/demo                                                    48k / 256k │ [Dashboard]",
        "     Worked for 1m 12s",
        "",
        "     ◆ Recap",
        "     You asked for a fix to the link state; the patch is in and the tests",
        "     pass. Next: review the diff.",
        "",
        "  ╭──────────────────────────────────────────────────────────────────────────────────────────────╮",
        "  │ ❯ Build anything                                                                             │",
        "  ╰─────────────────────────────────────────────────────────────────────── Auto · always-approve ─╯",
        "  Ctrl+e:expand thinking  │  Space:prompt                                                [unified]",
    ]
}
