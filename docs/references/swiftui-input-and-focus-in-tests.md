# SwiftUI input, focus and draw counts in tests

- Applies to: tests that drive a SwiftUI gesture or button in an off-screen window
  (`Tests/RafuAppTests/` board, effort-control and note suites).
- Last verified: 2026-12-26, macOS 27.3, on `main` at `b891a74a` (Round 2 of the look-and-feel plan).

## Rule or observed behaviour

1. **A made-up mouse event drives nothing.** In an off-screen window a SwiftUI gesture or button
   receives no synthetic event, so a test cannot click it. The test calls the view's handler through a
   test hook instead, and a separate picture or layout test covers the drawing.
2. **`\.isFocused` is true for every button inside a focused `.focusable()` view.** When a container is
   `.focusable()` and holds several buttons, each button reads `\.isFocused` as true, so it cannot tell
   which one has the focus. Two ways out: put the focus overlay **outside** the focusable container, or
   give each button its own `@FocusState`.
3. **Count the view draws for each board, not for the process.** The suites run at the same time, so a
   global draw counter mixes boards. A per-board count is the only stable number.

## Why it matters

Each of the three cost a round in Round 2. Rule 1 makes a test that looks green prove nothing; rule 2
makes a focus ring appear on every button at once; rule 3 makes a draw-count test fail only under load,
which reads like a concurrency bug and is not one.

## Reproduction or evidence

Reported by the implementors of Round 2 (effort controls, notes step 1, board field and mascot); not
reproduced separately. See also
[`appkit-click-tracking-and-synthetic-events.md`](appkit-click-tracking-and-synthetic-events.md), which
records the same "no synthetic click" finding for AppKit, and
[`canvas-interaction.md`](canvas-interaction.md) for the headless gesture diagnostics.

## Verification

```bash
./script/test.sh
./script/test.sh --no-parallel
```

Round 2 on `main`: the parallel and the serial mode both pass, each with 1,777 and 6,130 tests.

## Related code, ADRs, and phases

`Sources/RafuApp/Support/EffortControls/`, `Sources/RafuApp/Canvas/Notes/`,
`Sources/RafuApp/Canvas/MessageField/`; the phase document
[`look-and-feel.md`](../plans/phases/look-and-feel.md).
