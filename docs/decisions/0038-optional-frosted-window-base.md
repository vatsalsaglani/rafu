# ADR 0038: Optional frosted window base

- **Status:** Accepted (2026-11-15) on the user's explicit direction. The user
  saw and approved the frost in a spike build (Indigo, tint 0.5), then asked
  for it to be a setting and for the frame gaps to be tightened.
- **Date:** 2026-11-15
- **Amends:**
  - [ADR 0012](0012-flat-workbench-chrome.md): the "no system materials /
    heavy translucency" rule and its Reduce Transparency sentence, through its
    own revisit clause
  - [ADR 0022](0022-recessed-workbench-deck.md),
    [ADR 0030](0030-framed-workbench-left-rail-and-detached-tabs.md),
    [ADR 0031](0031-card-header-tabs-and-themed-chrome.md): the "opaque tonal
    surfaces / no material, blur" clauses and "Reduce Transparency stays a
    no-op"
- **Amended 2026-11-15:** steps 2 and 3 landed (frosted deck, Ensemble nodes,
  editor and terminals; merge commit de54821). See "Amendment" below.
- **Retains:** theme authority, the unclipped deck, the two-shadow budget, and
  the rule that geometry is Rafu's. The editor and terminal are opaque only when
  the "Frost the editor and terminals" switch is off or the base is Solid (see
  the Amendment).
- **Amended 2026-11-15 (second):** Ensemble cards and board controls are opaque
  (`DeckLayer.boardCard`); only the board is frosted. See "Amendment 2026-11-15:
  Ensemble cards and board controls are opaque".
- **Amended 2026-12-27:** one exception to that rule — a terminal card with the
  Real frost look that lies over no other card blurs the board behind it. See
  "Amendment 2026-12-27: a terminal card with Real frost is not opaque".

## Context

The user wants the window frame (titlebar row, rail, sidebar, status bar, deck
gutter) to show a blurred desktop, as a choice. ADR 0012 had excluded system
materials and heavy translucency, and ADRs 0022, 0030 and 0031 repeated that
Reduce Transparency stays a no-op because nothing was translucent. The user has
also lifted the "no Liquid Glass" rule. A spike (a debug default,
`RafuFrostSpike`) tested the options on macOS 27.2 before this decision.

Spike findings (the screenshots are in a temporary folder, so the findings are
named here):

- A behind-window `NSVisualEffectView` blurs the real desktop. It needs no
  `isOpaque = false` on the window.
- `NSGlassEffectView`, SwiftUI `glassEffect`, and
  `containerBackground(.ultraThinMaterial, for: .window)` show no desktop on an
  opaque window. On a clear window `NSGlassEffectView` shows the desktop sharp
  and tinted, with no blur. Glass is therefore not a usable base.
- A SwiftUI `Material` blurs only what is inside the window.
- `followsWindowActiveState` flips the frost to a flat grey on every focus
  change, so the view uses `.active`. The user approved a frost that stays when
  the window is inactive.

## Decision

Add an opt-in **frosted window base**. Default is Solid, so a user who changes
nothing sees no translucency.

**Setting.** Settings > Appearance > Window:

- "Window background": Solid / Frosted (default Solid).
- "Frost": Subtle / Balanced / Strong. Disabled when the style is Solid or
  when it is forced Solid.
- UserDefaults keys `windowSurfaceStyle` and `windowSurfaceFrost`. The pure
  resolver `WindowSurfacePreference`
  (`Sources/RafuApp/Settings/WindowSurfacePreference.swift`) maps a missing or
  unknown style to Solid and a missing or unknown strength to Balanced.
- Reduce Transparency or Increase Contrast forces Solid. A footer in the
  setting says why.

**Mechanism.**

- One `NSVisualEffectView`: `.behindWindow`, material `.hudWindow`, state
  `.active`. It is mounted under `workbenchContent` only in Frosted, and never
  for the welcome window (`Sources/RafuApp/Views/WindowFrostBackdrop.swift`).
- One `appBackground` tint at the root, at the opacity of the chosen strength.
- `rafuFrameSurface(.app / .sidebar / .statusBar)` paints the token in Solid and
  nothing in Frosted, so the nested sidebar paints do not stack. Cost: a theme
  with a distinct `sidebarBackground` loses that difference in Frosted.
- Deck corners: four masked `.behindWindow` wedge views, each a 2r x 2r tile
  with an even-odd continuous-corner `maskImage` (cached), plus the existing
  masked wedge ZStack tinted with `appBackground.opacity(tint)`. The deck is
  never clipped.
- `NSWindow.backgroundColor` and `isOpaque` are unchanged.

**Tint table** (`appBackground` opacity over the blur):

| Strength | Dark | Light |
|---|---|---|
| Subtle | 0.62 | 0.86 |
| Balanced | 0.50 | 0.74 |
| Strong | 0.38 | 0.60 |

Balanced dark (0.50) is the value the user approved in the spike.

**Not changed.** Popups, sheets, the welcome window, and the notch HUD.
Reduce Transparency and Increase Contrast keep their existing jobs and add this
one. (Step 1 kept the editor and terminal opaque; the Amendment changes that.)

**Migration.** One time, in `RafuApplication.init()`: if the spike default
`RafuFrostSpike` is `"visualEffect"` and no style is set, the style becomes
Frosted (Balanced). All eight `RafuFrostSpike*` keys are then deleted. An
existing user choice is never overwritten.

**Later (step 3).** Done; see the Amendment. How the terminal alpha works is in
[`frosted-window-base.md`](../references/frosted-window-base.md).

## Amendment 2026-11-15: steps 2 and 3 (frosted deck, nodes, editor, terminals)

User requests: "if we can bring some amount of it in the middle part" and "the
same would apply to every ensemble component/node". Merge "frosted deck,
Ensemble nodes, editor and terminals", commit de54821. The step 1 clause
"Retains: an opaque editor and terminal" is removed.

**Setting.** Settings > Appearance > Window > "Frost the editor and terminals",
key `windowSurfaceFrostContent`, default On. Disabled when the base is Solid or
forced Solid. With the switch Off, or in Solid, content is opaque as before.

**Opacity table** (over the blurred desktop; the frame tint is unchanged from
step 1). "Content" is switch On / Off.

| Strength | Frame | Deck | Card | Content |
|---|---|---|---|---|
| Subtle dark | 0.62 | 0.90 | 0.96 | 0.90 / 1 |
| Balanced dark | 0.50 | 0.82 | 0.94 | 0.82 / 1 |
| Strong dark | 0.38 | 0.72 | 0.90 | 0.72 / 1 |
| Subtle light | 0.86 | 0.94 | 0.98 | 0.94 / 1 |
| Balanced light | 0.74 | 0.88 | 0.96 | 0.88 / 1 |
| Strong light | 0.60 | 0.80 | 0.93 | 0.80 / 1 |

**Rule: paint once.** In Frosted the deck card paints no base. Each region
paints its colour exactly once through `rafuDeckFill(color, layer)` or
`windowSurface.fill`, so translucent fills never stack. `DeckLayer` meanings:

- `deck`: tab shelf, breadcrumb, Ensemble board, empty states, guard banner.
- `content`: editor, terminal, Markdown preview, diff, image, video, agent
  session pane, blame.
- `card`: Ensemble cards and board controls. A card paints only the alpha still
  needed over the board: `layeredOpacity a = (target - base) / (1 - base)`. For
  example Balanced dark card is about 0.67 over the board.
- `cardContent`: editor-like content inside a card; clear when frosted.
- `pinned`: sticky headers.
- `underlay`: Solid only.
- `frostedBase`: Frosted only.

Split gaps use `rafuFrameSurface(.app)`.

**Shadow.** In Frosted only, the deck and Ensemble card shadow shapes are masked
to a ring outside the card (`rafuShadowOutsideOnly`: an even-odd rect-minus-
outline mask grown by reach = 2 x blur + y-offset). Solid has no mask.

**Ensemble nodes.** Every node kind uses the card shell's one fill. Read faces
paint nothing in Frosted (note read/compact face, Markdown file card, note
command row, generated view card). Editor-like faces follow the switch (note
editor `NSTextView`, Mermaid source editor, terminal claim placeholder). Board
chrome uses the card layer (tool palette, zoom capsule, notices, minimap, edge
labels, session links bar, silhouette, agent control capsule, restored-links and
refusal capsules, save-failure row). Shape fills were already translucent ink
tints. Strokes, text, selection and focus rings stay opaque. Web card chrome
follows the card; the `WKWebView` content stays opaque.

**Not changed.** Find panel, approval popover, Mermaid/diagram inner tiles,
Markdown code-block background in note cards, terminal exited strip.

**Contract for new code.** Every full-region fill in the deck or on the board
must use `rafuDeckFill` or `windowSurface.fill`, never a direct opaque
`.background(palette...)`. A new node kind must not paint a second card-role
fill. `FrostedDeckContractTests` enforces the main call sites.

**New Frosted-only costs (not measured).** One mask pass for the deck shadow,
one per visible card shadow, and SwiftTerm compositing a non-opaque layer.

## Amendment 2026-11-15: Ensemble cards and board controls are opaque

User report: a screenshot showed a card below another card through the upper
card (merge commit adb61a9, implementor commit b97bbb7). This amendment
supersedes the Amendment above for the `card` layer on the Ensemble board.

**Decision.**

- Ensemble cards and the floating board controls (tool palette, zoom capsule,
  notices, minimap, edge labels, session links bar, silhouette, agent control
  capsule) paint the new layer `DeckLayer.boardCard`. It paints 1 in Frosted and
  in Solid. Only the board (deck) is frosted.
- The card face content resolves as Solid, through
  `.environment(\.rafuWindowSurface, .solid)` on the face content in the card
  shell. Every node kind (note read and edit, file, view, Mermaid, image, web
  app, terminal) uses its known Solid path inside a card. A terminal in a card
  therefore has alpha 1. The header keeps `elevatedBackground`; the face shows
  `editorBackground`.
- The Frosted-only shadow ring mask (`rafuShadowOutsideOnly`) is removed from the
  card shell, and the card `shadowReach` constant with it. An opaque card hides
  its own shadow shape. The deck shadow ring is unchanged.
- `.card` stays. The tab-shelf fade and `.pinned` still use `Frost.cardOpacity`.

**Why.** A single layer with alpha `a` always shows `(1 - a)` of what is under
it. No alpha below 1 can hide a card below. With the old `card` value (about 0.67
over the board at Balanced dark) a lower card showed at about 33 %, and at 0.94
it would still show at 6 %. The visible cost of the fix is small: the Card column
of the opacity table above no longer applies to the board (target 0.94, so about
6 % of desktop).

**Rejected.** One behind-window `NSVisualEffectView` for each card. It gives up
to about 50 extra WindowServer blur regions on a 40-card board, each moved on
every pan and zoom frame; the one existing backdrop already costs 4 to 5 points
of WindowServer CPU (see Consequences). A pre-mixed colour at alpha
`cardOpacity` was also rejected, for the reason above.

**Changed in the Opacity table text above.** "Card" in the table is now the
value for the tab-shelf fade and `pinned` only. In the `DeckLayer` list, `card`
no longer covers Ensemble cards and board controls; `boardCard` does.
"New Frosted-only costs" no longer has a per-card shadow mask pass.

Nuances (a `dirtyRect` larger than the bounds, and the clip view opaque base):
[`frosted-window-base.md`](../references/frosted-window-base.md).

## Amendment 2026-12-26: the sidebar pill and the Glass slab stay on an opaque card

Round 1 of the look-and-feel plan built the sidebar pill and the first two card
styles. Neither decision text above changes, and the solid-card rule of the
2026-11-15 amendment still stands in full.

What the amendment records:

- **The sidebar pill and its card are opaque.** In the Float and Grow styles the
  pill and the panel card paint their layer at 1, in Frosted as in Solid, by the
  same reason as the Ensemble card: a layer at alpha `a` always shows `(1 - a)`
  of the editor or board under it, and the sidebar lies over live text.
- **Glass slab is a drawing on an opaque card, not translucency.** The style
  draws light and shade over a card that has no keyboard focus with gradient
  **fills** and two one-colour lines. It adds no blur layer, no mask and no
  bitmap — `CanvasCardBoardTests` fails if it does — so it needs no change to
  this decision. A border stroked with a gradient would rasterise the whole
  card; see
  [`canvas-card-draw-cost.md`](../references/canvas-card-draw-cost.md).
- **Real frost and Bent screen are still outside this amendment.** They are a
  later wave, and Real frost is the only card style that will need a change to
  this decision (frost at rest only, Glass slab while the board moves, a solid
  card where cards overlap).
- Reduce Transparency and Increase Contrast keep forcing the solid window
  surface; `WindowSurfacePreference` is unchanged.

## Amendment 2026-12-27: a terminal card with Real frost is not opaque

Round 3 of the look and feel work adds the card look "Real frost" (the
Appearance option for unfocused terminals; see the decision record about the
appearance options and the three looks, ADR 0068). It is one named exception to
the amendment above ("Ensemble cards and board controls are opaque"): a terminal
card with Real frost that lies over no other card blurs the board behind it.

**Rules.**

- **Experimental.** Real frost is one of the looks a user can pick. Every other
  card and every board control keeps `DeckLayer.boardCard`, which paints 1.
- **Only while the board is still.** The blur shows at rest and returns 0.32 s
  after the last movement (`CanvasBoardMotion.restDelay`, 320 ms, longer than
  the zoom-to-fit animation). `CanvasFrostForm.standard` is `atRest`; the form
  `always` (blur during a pan and a zoom) exists in the code and is not in use
  until the speed of twelve blurs on a moving board is measured
  (`Sources/RafuApp/Canvas/Views/CanvasBoardMotion.swift`).
- **A card over a card is solid.** `CanvasCardOverlap.liesOverACard` decides it;
  a frame does not count, because it lies behind its members.
- **While the pointer moves or resizes a card, every card is solid.** Which card
  lies over which is known only when the pointer lets go.
- **Reduce Transparency and Increase Contrast give Flat.** No blur and no slab.
- **Opacity per theme.** The card's own colour over the blur starts at 0.50 in a
  dark theme and 0.58 in a light theme and rises in steps of 0.01 until every
  terminal text, the primary interface text and SwiftTerm's inverse text keep
  4.5:1, or the contrast they have on the solid background when that is lower
  (`CanvasFrostTint`). The ten bundled themes give 0.50 to 0.87.
- The blurred fill sits outside the clip of the card and casts **no shadow**: a
  shadow under a card that is not opaque shows through it, and cutting it out
  costs a mask for each card.

**Not measured.** The WindowServer and frame cost of the per-card
`.ultraThinMaterial` blur has no number yet.

## Amendment 2026-12-28: the replies on the board can be glass

The reply slips and the reply sheet above the board message field (see the record
about replies on the board, ADR 0075) are a second named exception to "board
controls are opaque". Flow uses Apple's glass on macOS 26 and later and a SwiftUI
material on macOS 15; Slips uses the material on each version. Both blur only what
is in the window. The surfaces are solid while the board moves and until it rests
again, with Reduce Transparency and with Increase Contrast. A tint keeps the text
at 4.5:1 above the colours of the theme (the blur and the light of the glass are
not in that calculation). Cards and the message field stay as before. The
WindowServer cost and the frame cost are not measured.

## Alternatives considered

- **SwiftUI `Material`.** Rejected. It blurs only inside the window.
- **Liquid Glass (`NSGlassEffectView`, `glassEffect`, window container
  background).** Rejected for the base, for the spike findings above. It stays
  an option for small controls.
- **Clip the deck to a rounded shape.** Rejected. It breaks the rule that the
  deck never clips TextKit or SwiftTerm content.
- **One backdrop per region instead of one backdrop.** Not chosen. To be
  measured.

## Consequences

- Frosted costs WindowServer CPU. Spike measurement, Debug build, busy Mac,
  rough: +4 to +5 points (17.3 to 22.6 % with a moving backdrop; 16.1 to 20.4 %
  static). Rafu memory changed by less than 1 MB. **Re-measure in Release.**
- Reduce Transparency and Increase Contrast now have a visible effect in the
  window frame: they force Solid.
- A theme's distinct `sidebarBackground` is ignored in Frosted.
- Frame surfaces must be painted through `rafuFrameSurface`, never a direct
  opaque fill, or the frost shows a patch of solid colour. Deck and board
  regions follow the same rule through `rafuDeckFill` (see the Amendment).
- AGENTS.md macOS interface rules changed to match (translucency only through
  this opt-in base).

## Revisit trigger

Revisit if the Release WindowServer cost is too high, if per-region backdrops
measure better, or if a future macOS gives a glass surface that blurs the
desktop on a window base. Also revisit after a Release measurement, in Solid and
in Frosted, of typing p95, the `yes | head -200000` terminal flood, and a 40-card
board pan; the Amendment's Frosted-only costs have no numbers yet.

## Related

- Reference: [`frosted-window-base.md`](../references/frosted-window-base.md)
- Phase: [`workbench-presentation-upgrade.md`](../plans/phases/workbench-presentation-upgrade.md)
- Code: `Sources/RafuApp/Settings/WindowSurfacePreference.swift`,
  `Sources/RafuApp/Views/WindowFrostBackdrop.swift`, `RafuApplication.init()`
