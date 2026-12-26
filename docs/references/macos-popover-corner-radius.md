# The corner of a macOS popover

- Applies to: any view that must meet the edge of an `NSPopover` exactly (the model picker, the Fun mode
  effort control).
- Last verified: macOS 27.3, 2026-12-26. Measured on macOS 27 only; no other system was checked.

## Rule or observed behaviour

A popover on macOS 27.3 has a corner radius of **20 pt**. A view that draws to the edge of a popover must
use that value; a smaller radius leaves a light wedge in each corner and a larger one is clipped.

## Why it matters

The Fun mode effort control fills the popover to its edge. With the wrong radius the corners of the
drawing and the corners of the window do not agree, and the fault only shows on a real popover, not in an
off-screen picture.

## Reproduction or evidence

Reported by the implementor of the effort controls, measured on 27.3 (2026-12-26; see the comment in
`EffortControlInput.swift`). How it was measured is not recorded; the user still checks it on the real popover.
The value is a measurement of this system, not a documented API constant.

## Verification

Open the model picker in Rafu Lightning with Fun mode on and look at the four corners of the control
against the popover edge.

## Related code, ADRs, and phases

`Sources/RafuApp/Support/RafuModelPickerPopover.swift`,
`Sources/RafuApp/Support/EffortControls/`; the record about Fun mode (ADR 0070); the phase document
[`look-and-feel.md`](../plans/phases/look-and-feel.md).
