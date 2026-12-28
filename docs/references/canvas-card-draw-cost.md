# What an Ensemble card costs to draw

- Applies to: `Sources/RafuApp/Canvas/Views/CanvasCardDecor.swift`, `CanvasCardLook.swift`,
  `CanvasCardViews.swift`, and any later card style (Bent screen, Real frost).
- Last verified: 2026-12-26, macOS 27.3, on `main` at `2889a35c`. Round 1, terminal cards.

## Rule or observed behaviour

**A border stroked with a gradient makes a bitmap of the whole card; a one-colour border does not.** Core
Animation cannot draw a gradient stroke in a shape layer, so SwiftUI rasterises the view. On a board with 12
cards that is 12 full-card bitmaps. The Glass slab therefore uses one-colour `strokeBorder` lines plus
separate gradient **fills** for the rims, and the bright line at the top is a layer of its own
(`CanvasGlassSlab`). The same rule holds for any later style: never rasterise a card, and never make a
picture of a live terminal.

**The test bounds what it returns, and the whole number is the bound.**
`CanvasCardBoardTests.bitmaps(scale:)` builds a board of 12 live terminals at 0.5, 1 and 2, walks the layer
tree, keeps only the layers that hold content (`layer.contents != nil`), and returns their sizes in bytes.
It asserts three things: the flat board has more than 12 such layers (so the test really sees the
terminals), the slab adds no further bitmap layer, and the slab's total bytes stay within 1 MiB of flat.
Setting `RAFU_CARD_LAYERS` in the environment also prints the layer kinds and `phys_footprint`. A sibling
test, "The slab adds no mask and no blur of what lies behind", counts `CABackdropLayer`s and masked layers
and requires the slab to match flat exactly.

**The board uses 33 pt for the card header in its click test, and the drawn header is 30 pt.**
`CanvasCardLook.headerHeight` is 30 and `CanvasCardLook.bodyTop` is 33: the 3 pt below the header belong to
the body. `CanvasBodyClick.headerHeight` stays 33.0, so the rules for a click and a scroll in the body did
not change with the new card look.

## Why it matters

The plan's budgets are zero added processor use at rest on a board of 12 terminals and no bitmap of a live
terminal. A gradient border is one line of code that breaks both, with no warning and no visible difference.
The glass test board's trial numbers point the same way: Bent was always the slowest and used about 260 to
290 MB more than Flat, Glass slab and Real frost about 90 to 110 MB more. The final measurement on the real
cards (2026-12-27) found no memory difference between the styles beyond the noise (see
[`glass-terminal-cards.md`](glass-terminal-cards.md), "Measured speed").

## Reproduction or evidence

```bash
RAFU_CARD_LAYERS=1 swift test --filter "CanvasCardBoardTests"
```

## Verification

```bash
./script/test.sh --filter CanvasCardBoardTests
```

## Related code, ADRs, and phases

[`canvas-interaction.md`](canvas-interaction.md) (board click, 33-unit header),
[`frosted-window-base.md`](frosted-window-base.md), [`ensemble-memory-profile.md`](ensemble-memory-profile.md);
the decision record about the optional frosted window base (ADR 0038); the phase document
[`look-and-feel.md`](../plans/phases/look-and-feel.md).
