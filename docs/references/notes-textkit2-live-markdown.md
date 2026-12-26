# TextKit 2 traps in an Ensemble note

- Applies to: the note text view on an Ensemble board
  (`Sources/RafuApp/Canvas/Notes/`), and any other TextKit 2 `NSTextView` Rafu
  hosts.
- Last verified: Round 3 of the look and feel work, merged on `main`
  2026-12-27.

## Rule or observed behavior

1. **A TextKit 2 `NSTextView` does not tell its delegate about Undo and Redo.**
   `textDidChange` and the should-change callbacks do not run for an undo or a
   redo of a text change. Code that keeps anything in step with the text (the
   live-Markdown hiding, the saved note, a picture reference) must be driven
   from another place, not from the delegate alone.
2. **Never end the undo group that AppKit opened.** Calling
   `endUndoGrouping` on the group AppKit has already begun around a typing
   change stops the app.
3. **The older accessibility setter does not go through the newer overrides.**
   The legacy `accessibilitySetValue(_:forAttribute:)` path reaches the text
   storage without the newer `accessibility…` overrides, so a hidden sign was
   written back into the note as a word joiner until that setter was prevented.
   A view that shows one text and stores another must block the old setter too.
4. **`sizeToFit` can give a height that is too small.** The viewport layout may
   not have run yet, so ask for the layout first — call `layoutViewport()` —
   and only then scroll to a range or measure a height.

## Why it matters

Each one gives a fault that is hard to see in a review: state that is out of step
after an Undo, an app that stops, word joiners in a note that an agent then
reads, and a scroll that stops short of the caret.

## Reproduction or evidence

The four are stated in the source of `Sources/RafuApp/Canvas/Notes/`. The word
joiner in the stored note was seen before the old setter was prevented. No
timing or memory number was taken.

## Verification

- `./script/test.sh` (parallel) and `./script/test.sh --no-parallel`; the Round 3
  test counts belong to the coordinator's run on `main`.
- Hand checks still owed: VoiceOver and a Japanese or Chinese input method in
  live mode, an agent that writes while the user types, and Undo then close and
  reopen a note (see the phase plan).

## Related code, ADRs, and phases

- The decision record about live Markdown in notes and picture storage
  (ADR 0071).
- Phase: [`look-and-feel.md`](../plans/phases/look-and-feel.md).
- Code: `Sources/RafuApp/Canvas/Notes/`.
