# Appearance options and the three looks

- Applies to: `Sources/RafuApp/Appearance/`, every lane of the look-and-feel plan, and each view that must
  show an option in the Customize live preview.
- Last verified: 2026-12-26, on `main` at `2889a35c` (macOS 27.3). Round 1 of the look-and-feel plan.

## Rule or observed behaviour

**How to add an option.** Two steps, in the same change that makes the option work:

1. Add the case to `AppearanceBuiltOptions.list` (`Appearance/AppearanceBuiltOptions.swift`). An option that
   is not in that set always gives the behaviour of today, also when a look sets it or a value is stored, and
   the Customize page does not show its row.
2. Read `AppearanceSettings.shared.effective.<value>` **at the window root** and put it in the environment.
   A hosted view never reads the global store, because the live preview must be able to show another value.

The built list after Round 1 is: `codeFontSize`, `terminalFontSize`, `readingTextSize`, `motion`,
`boardCards`, `boardFocus`, `boardUnfocusedTerminals`, `sidebarStyle`, `sidebarPinned`, `sidebarMark`,
`sidebarChatAgents`.

**The values as built.** Each option is one key with the prefix `appearance.`; a missing key means the
behaviour of today, so an update changes nothing. The defaults and value sets are in the shared-contracts
table of [`../plans/phases/look-and-feel.md`](../plans/phases/look-and-feel.md); the three looks (Quiet,
Rafu, Playful) are value sets in `AppearanceLook.swift`, and a look never changes theme, text sizes or
density.

**Reading an option in a view.** The window root makes one value type for each area and puts it in the
environment:

- `\.rafuSidebar` carries `WorkbenchSidebarAppearance` (style, pinned, mark, chat agents).
- `\.rafuTextSizes` carries `RafuTextSizes` (code, terminal, reading); `rafuTheme(_:)` also puts the code and
  terminal sizes into the theme, so a theme reader needs no other code.
- `\.rafuMotionLevel` carries `RafuMotionLevel`, already limited by Reduce Motion.

**The resolver.** `AppearanceResolver` is pure: a stored value plus the macOS settings give the value in
effect and a reason text ("macOS setting wins"). Reduce Transparency and Increase Contrast force the solid
window surface; Reduce Motion gives Calm at most.

**A new install gets the Rafu look; nobody else does.** `AppearanceFirstLaunch.isNewInstall` needs **both**
signs: the app copy's defaults domain is empty AND its Application Support folder does not exist. Every
earlier version wrote window frames and Rafu keys to that domain, so an update can never show both signs.
`app.lastLaunchedVersion` alone is not enough, because an update from a version before that key has none.
Each doubt gives the appearance of today. `run` must be the first code of the app that uses the defaults,
because the migrations and AppKit write to the same domain. With no built option that a look sets, `run`
stores nothing, so a person who installs such a version keeps the appearance they know when a later update
brings the first look option.

## Why it matters

The whole plan ships behind one switch: with all defaults the app must look as it does today. The built list
is that switch, and the two first-install signs are the only thing that keeps an update from changing a
user's appearance under them.

## Reproduction or evidence

- `Tests/RafuAppTests/Appearance/AppearanceSettingsTests.swift` covers the resolver, the looks, Undo and
  Reset.
- `AppearanceFirstLaunch.isNewInstall(storedKeys:hasSupportFolder:)` is pure and tested with both signs.

## Verification

```bash
./script/test.sh --no-parallel
```

## Related code, ADRs, and phases

`Sources/RafuApp/Appearance/`, `Sources/RafuApp/Settings/Customize/`; the decision record about appearance
options and the three looks (ADR 0068); the phase document
[`look-and-feel.md`](../plans/phases/look-and-feel.md).
