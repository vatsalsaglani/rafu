# Glass terminal cards (Bent screen and Real frost)

- Applies to: the looks of an Ensemble terminal card that has no keyboard focus
  (`Sources/RafuApp/Canvas/Views/CanvasCardGlass.swift`,
  `CanvasCardGlassTints.swift`, `CanvasBoardMotion.swift`,
  `Sources/RafuApp/Canvas/Adapters/CanvasTerminalCard.swift`,
  `WorkspaceTerminalController.applyTheme`)
- Last verified: Round 3 of the look and feel work, merged on `main`
  2026-12-27. Speed check 2026-12-27 (Release, commit `7db86a8f`): see "Measured
  speed".

## Measured speed (2026-12-27)

In a Release build with 12 live terminals, Flat, Glass slab, Bent screen, Real
frost and frost at rest are equal within the noise for typing, memory, processor
use at rest and WindowServer. All stay in the product. The pan and zoom frame
limit (8.3 ms) failed for all styles, also Flat. A slow frame can hide a
difference, so Real frost stays "at rest" until a new measurement. Numbers: the
phase plan, "Result: glass, bent and frost speed".

## Rule or observed behavior

1. **A gradient in a custom shape costs a bitmap of the whole card.** Core
   Animation has no layer for a gradient in a path of its own, so SwiftUI makes
   an off-screen bitmap of the whole card for each such fill and each such line.
   A rectangle cut with a mask does not. Rule for this code: a gradient is
   always a rectangle plus a mask, and a path always has one flat colour. The
   first bent version broke the rule and a board with twelve terminals used 260
   to 290 MB more memory than with Flat cards.
2. **The live terminal has no mask.** A curve as a mask over the terminal is a
   mask pass on every frame. The terminal ends above the curve instead
   (`CanvasCardMetrics.bentBodyInset`), and `CanvasCardClip` gives a bent card
   the plain rectangle.
3. **A focus change writes only the background opacity.** `applyTheme` keeps one
   signature of theme, background and font size plus the alpha. When only the
   alpha differs it writes `nativeBackgroundColor` and nothing else: a write of
   the font can clear the selection of the very drag that gave the card the
   keyboard, and a write of the palette (`installColors`) drops the colours a
   program set.
4. **SwiftTerm paints the strip below the last row itself.** A second paint
   there makes a darker band. `TerminalMarginFillView` and `setMarginFill` are
   therefore no longer called anywhere; this corrects the opposite statement in
   [`frosted-window-base.md`](frosted-window-base.md).

## Why it matters

Items 1 and 2 are the difference between a board that pans and one that does
not. Item 3 is why the look may not be built as "re-apply the theme on focus".
Item 4 is a visible seam at the bottom of every frosted terminal.

## Reproduction or evidence

- The 260 to 290 MB more is from the first bent version with twelve terminal
  cards, before the gradient rule. With the rule, a test counts the bitmaps with
  6 and 12 terminals at 50, 100 and 200 %: no style adds one compared to Flat.
  The memory of the merged version is in "Measured speed".
- The darker band: `CanvasCardBoardTests.frostPaint`.
- Items 1 to 4 are stated in the source comments of the files above.

## Verification

- `./script/test.sh` (parallel) and `./script/test.sh --no-parallel`. The test
  counts for the Round 3 run belong to the coordinator's run on `main`.
- Hand checks: the real blur in a dark and a light theme, the change from slab
  to frost after a pan, and a selection by drag into a frosted card (see the
  phase plan).

## Related code, ADRs, and phases

- The decision record about the frosted window base (ADR 0038), amendment of
  2026-12-27: a terminal card with Real frost is not opaque.
- The decision record about the appearance options and the three looks
  (ADR 0068).
- Phase: [`look-and-feel.md`](../plans/phases/look-and-feel.md).
- Reference: [`frosted-window-base.md`](frosted-window-base.md).
