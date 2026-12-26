# ADR 0072: The interface text size and the density of all windows

- **Status:** Accepted (2026-12-26) on the user's explicit direction. Built in
  Round 4 of the look and feel work, merged on `main` 2026-12-27 (`b735be60`).
- **Date:** 2026-12-26

## Context

The user asked for a text size and a spacing option for Rafu's own interface:
labels, rows, tabs, panels and chrome. macOS has no system text size that an app
can read (there is no Dynamic Type on the Mac), thus SwiftUI gives no value to
follow. Rafu already had separate options for the text the user reads and
writes: the code size, the terminal size, the chat size and the note size.

## Decision

**One scale in the environment.** `RafuInterfaceTextSize` has Standard (1),
Large (1.15) and Larger (1.31). Each window root applies `rafuTypeScope()`, which
puts the scale in `\.rafuTypeScale` and the density in `\.rafuDensity`. Nothing
else reads the settings for the size.

**Views ask for a scaled value, they do not multiply.** The helpers are
`.font(.rafu(..))` for text, `.rafuFrame(..)` for a box that holds text or an
icon, `@RafuScaled` for a length a view needs outside a frame, and
`@RafuRowHeight` for the height of a row.

**Standard and Compact draw the same pixels as before.** At scale 1
`RafuFont.resolved` returns exactly the system font that the call names, and
`rafuScaled` returns the same length. Picture comparison proves it.

**Density has two steps, Compact and Comfortable.** `RafuDensity` holds the
lowest height of each row kind for both steps. The height of a full row grows
with the text, and it is never lower than the height of its own text lines plus
4 pt (`RafuDensity.height(_:scale:)`).

**Windows only.** The notch, the Dynamic Island activity, the floating bar,
the menu bar item and the voice orb keep their own sizes; the user agreed to
this on 2026-12-26. The content of a board card also stays at scale 1, because
the board's own zoom already scales that text.

**The reading sizes stay separate.** Code, terminal, chat and note sizes remain
their own options and the interface scale does not change them.

## Alternatives not taken

- **SwiftUI Dynamic Type** (`@ScaledMetric`, `dynamicTypeSize`). macOS has no
  system text size behind it, so the user would have no way to set it.
- **Scaling the whole window as a picture** (a `scaleEffect` at the root). It
  makes the text soft, it breaks pointer coordinates, and the window chrome,
  which AppKit draws, would not follow.

## Limits

- System pop-up menus and segmented pickers keep the macOS size; AppKit draws
  them and they do not take an inherited font.
- The permission guide keeps its own size.

## Related code, references, and phases

`Sources/RafuApp/Support/RafuTypeScale.swift`, `RafuMetrics.swift` (`RafuDensity`),
`Sources/RafuApp/Appearance/AppearanceBuiltOptions.swift`;
`Tests/RafuAppTests/TypeScale/`;
[`text-sizes-and-motion-level.md`](../references/text-sizes-and-motion-level.md);
the phase document [`look-and-feel.md`](../plans/phases/look-and-feel.md).
