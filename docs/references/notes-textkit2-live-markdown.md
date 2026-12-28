# TextKit 2 traps in an Ensemble note

- Applies to: the note text view on an Ensemble board
  (`Sources/RafuApp/Canvas/Notes/`), and any other TextKit 2 `NSTextView` Rafu
  hosts.
- Last verified: Round 3 of the look and feel work, merged on `main`
  2026-12-27. Rules 5 to 8: 2026-12-28 (macOS 27.3).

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
5. **A panel with a search field must take the keys, and give them back.** The
   slash menu is a child panel that never becomes key, so the text view gets each
   key. The icon list and the cover gallery become key (`takesKeys`). When such a
   panel closes while it is key, call `makeKey()` on its parent window before
   `orderOut`: the text view is still the first responder there, and the user
   types on. Do not do that when another window has the keys.
6. **Undo of a value that is not in the text needs a step in the undo manager of
   the text view.** Command-Z goes to the note while the note has the keys. A
   change of the text and of the card in one action must be inside `asOneStep`.
   At the end of an Undo, compare the texts: a step that holds only the cover is
   not an edit of the text.
7. **The last paragraph has other rules for its space.** TextKit 2 gives no
   `paragraphSpacing` to the last paragraph when no line break follows it. When a
   line break ends the text, the fragment of the last paragraph also holds the empty
   line below. So a box that is placed from `layoutFragmentFrame.maxY` is wrong in
   both cases. Take the lower edge from the last text line that has characters, plus
   the space (`CanvasNoteLiveFragment.ownHeight`), and give the space as
   `bottomMargin` when no line break follows. `NSTextView` leaves that margin out of
   its height: `CanvasNoteTextView.endSpace` adds it to the inset.
8. **A part of a line can be one unit without a change of the text.** A link to an
   agent or a card has an attachment on its first character, and the other
   characters are hidden, so each offset stays the same. Three delegate calls make it
   one unit: the change of the selection moves the caret out of it, and the delete
   commands take the whole range.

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
