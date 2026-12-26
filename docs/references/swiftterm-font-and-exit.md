# SwiftTerm: changing the font, and what an exit reports

- Applies to: `Sources/RafuApp/Terminal/RafuTerminalView.swift`,
  `Terminal/WorkspaceTerminalController.swift`, `Canvas/Adapters/CanvasTerminalCard.swift`.
- Last verified: 2026-12-26, macOS 27.3, on `main` at `2889a35c`. Found while building the separate terminal
  text size.

## Rule or observed behaviour

**SwiftTerm's `font` setter does three things, not one.** On a view that has a size it resizes the grid — and
it counts the columns below the scroller too, so the next layout resizes a second time — it sends a **soft
reset**, which drops the modes a running program set, and it **clears the selection**, because SwiftTerm
clears the selection on every write.

**The zero-size way gives one resize and no reset.** With no size the setter only measures the cells, so
`RafuTerminalView.changeFont(to:)` sets the frame to `.zero`, sets the font, sets the frame back, and lets
the frame change do the one correct resize. It returns at once when the font is equal, and it restores the
top visible row afterwards, because long lines wrap at another column and the number of lines changes.

**Never set the font on a focus change.** The glass spike found this first: a focus change that sets the
terminal font again clears the selection of the same drag. A focus change may change only the alpha of the
background.

**The exit code is the raw `waitpid` status.** SwiftTerm reports the status, not the code: `exit 3` arrives
as 768. The low seven bits are a signal number, the next byte is the exit code
(`CanvasCardHeaderParts.exitCode(waitStatus:)`, which reports a signal as 128 plus its number, as a shell
does).

**A host view that updates after an exit starts a new shell unless its mount permission is false.** Mounting
the terminal surface starts the shell, and SwiftUI calls `updateNSView` again for many reasons. The card
therefore passes `\.terminalSurfaceCanMount`, which is false once the pane status is `.exited`; after an exit
only the user starts a shell, with Restart.

## Why it matters

Each of the three is a silent data loss for the person at the keyboard: a lost selection mid-drag, a program
that loses its screen modes, or a shell that comes back from the dead and overwrites the exit the user wanted
to read.

## Reproduction or evidence

The soft reset and the double resize are read from SwiftTerm's setter and recorded in the doc comment of
`changeFont(to:)`. The 768 status was verified on 2026-11-29 with a pty child (see
[`agent-terminals.md`](agent-terminals.md)).

## Verification

```bash
./script/test.sh --no-parallel
```
plus a hand check: change the terminal text size while an agent runs, and drag-select while the card takes
and loses the keyboard.

## Related code, ADRs, and phases

[`terminal-signals-and-shell-catalog.md`](terminal-signals-and-shell-catalog.md),
[`frosted-window-base.md`](frosted-window-base.md); the decision record about one Terminal Group editor tab
with bounded panes (ADR 0023); the phase document [`look-and-feel.md`](../plans/phases/look-and-feel.md).
