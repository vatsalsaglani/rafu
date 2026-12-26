# ADR 0068: Appearance options, the three looks, and "the macOS setting wins"

- Status: Accepted (2026-12-26; the contracts and Round 1 of the look-and-feel plan are on `main`;
  hand checks open)
- Date: 2026-12-26
- Deciders: the user (all five recommendations of the look-and-feel plan accepted on 2026-12-26)

## Context

The look-and-feel plan turns six prototypes into real options. Six prototypes, more than twenty option
keys and a Customize page need one store, one place where the value in effect is decided, and one rule
that keeps an update from changing a user's app under them. Without that rule each lane would read
`UserDefaults` in its own way, a half-built option would still be offered on the page, and a look that
writes many keys at once could not be undone in one step.

## Decision

1. **One store and one pure resolver.** `AppearanceSettings` is one `@Observable` store on `UserDefaults`
   with the key prefix `appearance.`. `AppearanceResolver` is pure: the stored value plus the macOS
   settings give the value in effect and a reason text. No view reads a raw key.
2. **A missing key means the behaviour of today.** An update therefore changes nothing by itself.
3. **The built list is the switch.** Only an option in `AppearanceBuiltOptions.list` has any effect;
   every other option gives today's behaviour, also when a look sets it or a value is stored, and the
   Customize page does not show its row. An option joins the list in the same change that makes it work.
4. **Three looks as value sets.** Quiet, Rafu and Playful are sets of values, not a second mechanism.
   A look never changes theme, interface text size or density. Edit ▸ Undo restores every key a look
   wrote in one step.
5. **The macOS setting wins, and the row says so.** Reduce Transparency and Increase Contrast force the
   solid window surface; Reduce Motion gives Calm at most. The resolver returns the reason, and the row
   on the Customize page shows it, so the user is never left with a control that seems not to work.
6. **An option is read at the window root and passed in the environment.** A hosted view never reads the
   global store, because the Customize live preview must show a different value in the same process. A
   lane that adds an option also marks its view with `.previewPart(...)`.
7. **Only a new install starts with the Rafu look.** A new install needs both signs: the app copy's
   defaults domain is empty AND its Application Support folder does not exist. Each doubt gives the
   appearance of today, shown on the page as "Custom". A person who installs a version in which no look
   option is built yet keeps the appearance they know when a later update brings the first one.
8. **One visible change at all defaults.** Icons in place of button text are not an option: the user asked
   for them everywhere, so they change for every user.

## Alternatives considered

- **One key for each view, read where it is used.** Rejected: the live preview could not show two values in
  one process, and no single place could apply the macOS settings.
- **Looks as a mode that overrides the keys.** Rejected: a user who changes one option inside a look needs
  a plain stored value and one Undo step, not a layered override.
- **Give every installed copy the Rafu look.** Rejected by the user: an update must not change a working
  app under its user.
- **Show every option on the Customize page and let a half-built one do nothing.** Rejected: a control that
  does nothing is a defect report waiting to happen.

## Consequences

- Each lane has two steps to remember (the built list and the environment read) and one test line to add.
- Nothing in the plan can ship half-way by accident: an option that is not in the list is invisible.
- The first-install check must run before the migrations and before AppKit touch the defaults domain,
  because they write to it.
- The reason text makes the macOS accessibility settings visible instead of silent.

## Revisit trigger

A second store for appearance (a per-workspace or per-window override), an option that must change the
theme, or a look that needs to write a key outside the `appearance.` prefix.

## Related material

- [`appearance-options.md`](../references/appearance-options.md),
  [`customize-live-preview.md`](../references/customize-live-preview.md),
  [`text-sizes-and-motion-level.md`](../references/text-sizes-and-motion-level.md)
- The phase document [`look-and-feel.md`](../plans/phases/look-and-feel.md)
- The record about the optional frosted window base (ADR 0038), the record about one quiet navigator with
  an icon strip (ADR 0002) and the record about the navigator edge, Zen mode and the number keys (ADR 0043),
  each amended on 2026-12-26
- `Sources/RafuApp/Appearance/`, `Sources/RafuApp/Settings/Customize/`
