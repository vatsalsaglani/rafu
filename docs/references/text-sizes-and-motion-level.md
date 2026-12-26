# Reading text sizes and the motion level in a view

- Applies to: every view in `Sources/RafuApp` that sets a text size (the interface size, or the size of code,
  a terminal, chat or a note), sets the height of a row, or animates.
- Last verified: 2026-12-27, macOS 27.3, on `main` at `b735be60`. Round 1 (text sizes and motion) and
  Round 4 (interface text size and density).

## Rule or observed behaviour

**The interface text size: `\.rafuTypeScale` and `\.rafuDensity`.** `rafuTypeScope()` at a window root sets
both from `AppearanceSettings`; nothing else reads the settings. Standard is 1, Large 1.15, Larger 1.31;
density is Compact or Comfortable. The rules are in the decision record about the interface text size and
density (ADR 0072).

Which helper to use:

| Need | Helper |
|---|---|
| Text | `.font(.rafu(13))`, `.font(.rafu(.headline))` |
| A box that holds text or an icon | `.rafuFrame(width:height:)` and the limits form |
| A hairline, a dot, a drawing, a window or pane size | the plain `.frame` |
| A length outside a frame | `@RafuScaled(22)` |
| The height of a row | `@RafuRowHeight(.fileTree)` |
| A row with no height of its own | `.rafuListRow()` |
| The text of a list row or a table cell | `.rafuListText()` |
| A section title or note in a system form | `.rafuFormHeader()`, `.rafuFormFooter()` |
| The label of one system button | `RafuButtonText("Save")` |
| A drawing with fixed coordinates | `.rafuScaledDrawing(size)` |
| Text that may need one more line | `.rafuLineLimit(2)` |
| A button or short word that must not be cut | `.rafuKeepsWidth()` |
| Wrapped text that a form would cut | `.rafuKeepsHeight()` |
| A name at the left and controls at the right | `RafuRowOrTwoLines` |

At scale 1 each helper gives exactly the value that the call names, so Standard with Compact draws the
earlier pixels. The height of a row is the larger of the scaled lowest height and the height of its own text
lines plus 4 pt (`RafuDensity.height(_:scale:)`).

**SwiftUI facts, verified on macOS 27.3:**

- A system button and a system picker **ignore an inherited font**. A font on the **label** of a button does
  work; a pop-up menu and a segmented picker keep the macOS size whatever you do.
- `List` **resets** the inherited font: a row with no `.font` call gets the system font again, whatever the
  parent set. Use `.rafuListText()`.
- A font on a `Form` **replaces the fonts of its headers and footers** too, not only of its rows. Put the
  header and footer fonts back with `.rafuFormHeader()` and `.rafuFormFooter()`.
- A link button at `.small` control size uses 11 pt **only when it inherits no font**. Any inherited font
  takes that size away.

**A modifier with `if scale == 1` around a whole form changes the identity of its content.** SwiftUI sees two
different view types in the two branches, so the `@State` of everything inside starts again when the user
changes the size. Keep such a branch around one small leaf, or make both branches the same type (apply the
style always and let it do nothing at scale 1). This is the rule for every new modifier of this shape.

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

For the interface size, `Tests/RafuAppTests/TypeScale/`: `RafuTypeScaleTests` compares the fixed table of
text styles with AppKit, `InterfaceSizeChangeTests` and `InterfaceSweepPictures` draw the sizes, and
`RafuTypeScaleSourceTests` reads the source of every file in `Sources/RafuApp` for the mistakes that the
compiler accepts and that a picture at Standard does not show: a fixed system font in a window view, a font
in the label of a borderless menu with no scale, a call for the monospaced system font, and a fixed height
that is lower than its text at Larger. Its list of the views that stay at scale 1 (the notch, the Dynamic
Island activity, the floating bar, the menu bar item, the voice orb, the board) is checked against the files
on disk.

**What the source scan cannot see:** a height that comes from a named constant or from another file. Only a
number written in the `.frame` call of the same view is measured, so a row sized through `RafuMetrics` or
through a value passed in is not checked. Verify those by picture or by hand.

## Verification

```bash
./script/test.sh --filter "RafuTextSizesTests|RafuMotionLevelTests"
./script/test.sh --filter "RafuTypeScale|InterfaceSize"
```

## Related code, ADRs, and phases

`Sources/RafuApp/Support/RafuTextSizes.swift`, `RafuMotionLevel.swift`, `RafuTypeScale.swift`,
`RafuMetrics.swift` (`RafuDensity`), `ChatMotion.swift`; the decision record about the interface text size
and density (ADR 0072); [`motion-gate-and-idle-cpu.md`](motion-gate-and-idle-cpu.md),
[`appearance-options.md`](appearance-options.md); the phase document
[`look-and-feel.md`](../plans/phases/look-and-feel.md).
