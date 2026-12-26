# ADR 0070: Fun mode

- Status: Accepted (2026-12-26; the effort controls are built and merged on `main` in Round 2 of the
  look-and-feel plan; the Fun mode places are Round 3)
- Date: 2026-12-26
- Deciders: the user (look-and-feel plan, accepted 2026-12-26)

## Decision

1. **Fun mode is an option, off by default** (`funMode`). The Playful look turns it on; the Quiet and Rafu
   looks do not.
2. **It never changes what a control does.** A Fun mode control writes the same value as the plain one:
   the gear lever, the dial and the stitches are other drawings of the effort rail, not other behaviour.
   Tests cover the draft and apply rules once, for both forms.
3. **The one exception is the guard on Fast.** A cover on the Codex Fast switch shows **only in Fun mode**: the first try
   to go to a faster speed only lifts the cover, the second one changes the speed, and Return never passes through
   it. This form is the proposal of the implementor; the user was asked for an opinion and has not answered yet.
4. **No endless motion.** Each Fun mode drawing has an end and obeys the motion level, so a board at rest
   adds no processor load. A haptic at a stop is one system call and runs with Fun mode off as well.
5. **A Fun mode idea needs a real sample before it is built.** The dots beside Ultra for "Codex can start
   subagents" are not built, because the app has no such text and no real Codex session has shown it.

## Alternatives considered

- **Fun mode on by default.** Rejected: a lever in place of a slider is a surprise in a tool people use
  every day.
- **Fun mode changes the values as well (more stops, another scale).** Rejected: then each test and each
  agent command would have two meanings.
- **The guard on Fast for everybody.** Rejected as a step in the way of a normal change; in Fun mode the
  lever can slip, so there the guard earns its place.

## Consequences

- The resolver hides the plain effort control while Fun mode is on, and the Fun control while it is off,
  so exactly one row shows on the Customize page.
- Each new Fun drawing must state where its motion ends.
- The Fun mode places (usage ring as a rev counter, the stitch on a card, the sewn check mark after a
  commit) are a later, small lane.

## Revisit trigger

A Fun mode drawing that must change a value, an animation with no end, or a second guard that shows only
in Fun mode.

## Related material

- The record about appearance options and the three looks (ADR 0068)
- [`appearance-options.md`](../references/appearance-options.md),
  [`text-sizes-and-motion-level.md`](../references/text-sizes-and-motion-level.md),
  [`macos-popover-corner-radius.md`](../references/macos-popover-corner-radius.md),
  [`motion-gate-and-idle-cpu.md`](../references/motion-gate-and-idle-cpu.md)
- `Sources/RafuApp/Support/EffortControls/`, `Sources/RafuApp/Support/RafuModelPickerPopover.swift`
- The phase document [`look-and-feel.md`](../plans/phases/look-and-feel.md)
