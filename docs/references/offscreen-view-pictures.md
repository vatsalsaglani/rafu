# Off-screen pictures of SwiftUI views in a test

- Applies to: any test or script that draws an app view without a visible screen — the look-and-feel
  comparison pictures, `Tests/RafuAppTests/AppearancePreview/`, and the type-scale picture check.
- Last verified: 2026-12-26, macOS 27.3, on `main` at `2889a35c`.

## Rule or observed behaviour

The pattern is an `NSWindow` that never shows, an `NSHostingView` as its content view,
`layoutSubtreeIfNeeded()`, then `view.cacheDisplay(in:to:)` into an `NSBitmapImageRep`
(`PreviewRig.draw` in `Tests/RafuAppTests/AppearancePreview/PreviewSandbox.swift`). Four limits of that
path, each found while making the comparison pictures:

1. **`cacheDisplay` draws a SwiftUI shadow upside down and leaves a blur out.** A picture is therefore not
   proof for a shadow or for any blurred layer. Check those by eye, or count layers instead (see
   [`canvas-card-draw-cost.md`](canvas-card-draw-cost.md)).
2. **A SwiftUI timeline does not advance in a view with no window on screen.** One view cannot give a second
   frame of an animation. To picture a motion, build a **new view for each frame** with the state that frame
   needs.
3. **A native menu cannot be drawn.** `NSMenu` renders in its own window, so a menu, a popover from a menu
   and a menu label never appear in a picture. A borderless menu label must be checked by eye (it is also
   the label that loses font and colour silently; see
   [`text-sizes-and-motion-level.md`](text-sizes-and-motion-level.md)).
4. **A SwiftUI `List` resets the inherited font.** Text in a `List` with no explicit `.font` does not take
   the font of its container, so a picture of a list looks unchanged while every other area changed. Give
   such text `.rafu(.body)`.

A selection drawn by the native highlight is also invisible to `cacheDisplay`; that is recorded in
[`sidebar-list-selection-style.md`](sidebar-list-selection-style.md).

## Why it matters

The look-and-feel plan makes the picture the contract ("the app looks like the prototype"), and the
type-scale check claims "0 changed pixels at Standard". Both claims are only as good as what the bitmap can
hold. A reviewer who does not know these four limits reads a missing shadow or an unchanged list as a pass.

## Reproduction or evidence

`PreviewRig` (same file) draws the Appearance page at 1 and 2 pixels for each point and is the rig behind
`CustomizeLivePreviewTests` and `CustomizePictures`.

## Verification

```bash
./script/test.sh --filter CustomizeLivePreviewTests
```

## Related code, ADRs, and phases

`Tests/RafuAppTests/AppearancePreview/`, `Sources/RafuApp/Support/RafuPreviewPart.swift`; the phase document
[`look-and-feel.md`](../plans/phases/look-and-feel.md).
