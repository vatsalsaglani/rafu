# Styled Markdown notes: drawing, copying and menus

- Applies to: `Sources/RafuApp/Canvas/Notes/`, `Canvas/Adapters/CanvasNoteEditor.swift`,
  `CanvasNoteReadView.swift`.
- Last verified: 2026-12-26, macOS 27.3, on `main` at `b891a74a` (notes step 1 of the look-and-feel plan).

## Rule or observed behaviour

1. **`.markdownTheme` must be the outermost modifier.** A theme applied below another modifier on the
   same view does not reach the Markdown body.
2. **A `TextRenderer` box takes its side space from kerning.** The inset of a drawn box (a code span, a
   callout mark) is made with kerning on the first and last character, not with added spaces, so copied
   text holds no extra characters.
3. **TextKit 2 positions are estimates until layout has run from the start of the text.** A position read
   before that is an estimate, so any geometry a command needs must wait for layout from the beginning.
4. **A conversion through `NSView` already includes the SwiftUI `scaleEffect`.** The board scales its
   content with one `scaleEffect`; a point converted through the view hierarchy therefore needs no second
   multiplication by the board zoom.
5. **The note menus are child panels that take no focus.** The slash menu, the `@` list and the format bar
   are child `NSPanel`s, because the board's own click monitor ignores events in another window; a panel
   that took the focus would also take the keys from the note.

## Why it matters

Each rule is invisible in the source: a theme that silently does nothing, copied text with stray
characters, a command that places a block at a wrong position, a menu that is placed twice as far from
the caret as the pointer, and a menu that takes the keys from the text view.

## Reproduction or evidence

Reported by the implementor of notes step 1. Checked on `main`: `.markdownTheme(.basic)` is the last
modifier in `CanvasNoteReadView.swift`. The other rules were not reproduced separately. Comparison pictures:
`docs/plans/look-and-feel/comparisons/notes-*.png`.

## Verification

```bash
./script/test.sh
./script/test.sh --no-parallel
```

Round 2 on `main`: the parallel and the serial mode both pass, each with 1,777 and 6,130 tests.

## Related code, ADRs, and phases

[`canvas-interaction.md`](canvas-interaction.md) (note Read and Edit modes, board key gating),
[`offscreen-view-pictures.md`](offscreen-view-pictures.md); the phase document
[`look-and-feel.md`](../plans/phases/look-and-feel.md) (notes step 2 brings live Markdown, covers, icons
and pictures).
