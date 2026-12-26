# Reading text sizes and the motion level in a view

- Applies to: every view in `Sources/RafuApp` that sets a text size for code, a terminal, chat or a note, and
  every animation.
- Last verified: 2026-12-26, macOS 27.3, on `main` at `2889a35c`. Round 1, text sizes and motion.

## Rule or observed behaviour

**Reading text sizes: `\.rafuTextSizes`.** `RafuTextSizes` holds `code` (`nil` = the size of the theme),
`terminal` (`nil` = the same size as code) and `reading` (`AppearanceReadingTextSize`). The window root sets
it in `rafuTypeScope()`. `rafuTheme(_:)` puts the code and terminal sizes **into the theme**, so a view that
already reads `theme.editorFontSize` or `theme.terminalFontSize` needs no new code. Chat and notes read the
reading size with `.font(.rafuReading(14))`. `AppearanceReadingTextSize.size(_:body:)` keeps the proportion
of a heading: Standard changes nothing, and at the other sizes all body text takes the points of the option
while a heading scales by `points / body`.

These are **not** the interface text size. `\.rafuTypeScale` (`Font.rafu(_:)`) scales labels and chrome;
`\.rafuTextSizes` scales what the user reads and writes. One does not change the other.

**Reading the motion level: `\.rafuMotionLevel`, and `\.rafuReduceMotion` in place of
`\.accessibilityReduceMotion`.** A view must read `\.rafuReduceMotion`, which is
`accessibilityReduceMotion || rafuMotionLevel != .full`, because the plain accessibility value does not know
the motion option. `RafuMotionLevel.limited(reduceMotion:)` gives Calm at most under Reduce Motion;
`once(_:reduced:)` animates one discrete change (Calm gives a short fade, Off gives none); `.rafuAnimateOnce`
is the view form, and a root without `rafuMotionScope()` still obeys Reduce Motion. A loop never calls
`allowsLoop(gateOpen:)` itself — it reads `\.rafuMotionAllowed` and shows its still pose on `false`, and
`RafuMotionLevelTests` fails on a new loop that does not. Outside a view, `RafuMotionLevel.isReduced` gives
the same answer. Keyboard actions never animate, at any level.

**A borderless menu label loses its font silently.** Text in the label of a `.borderlessButton` menu loses
font, weight and colour under `Font.rafu(_:)`, and the compiler says nothing. Write
`.font(.rafu(11), scale: typeScale)` there, and check every new menu label by eye — a menu cannot be drawn
off-screen (see [`offscreen-view-pictures.md`](offscreen-view-pictures.md)).

**The two older endless animations obey the level since commit `cc1f5c66`:** the dot on the board links and the
sparkle in the model picker.

## Why it matters

Three separate size systems and two Reduce Motion sources are the kind of thing a new lane gets wrong once
each. Reading the wrong one looks correct in the app and wrong in the live preview, because the preview is
the only place where two different values exist in one process.

## Reproduction or evidence

`Tests/RafuAppTests/Appearance/RafuTextSizesTests.swift` and `RafuMotionLevelTests.swift`.

## Verification

```bash
./script/test.sh --filter "RafuTextSizesTests|RafuMotionLevelTests"
```

## Related code, ADRs, and phases

`Sources/RafuApp/Support/RafuTextSizes.swift`, `RafuMotionLevel.swift`, `RafuTypeScale.swift`,
`ChatMotion.swift`; [`motion-gate-and-idle-cpu.md`](motion-gate-and-idle-cpu.md),
[`appearance-options.md`](appearance-options.md); the phase document
[`look-and-feel.md`](../plans/phases/look-and-feel.md).
