# 0037. Usage surfaces on Macs with a system Dynamic Island

- Status: Accepted (user direction), 2026-11-15. Device-verified on Mac17,13
  (macOS 27.2) for the "In the menu bar" position; the remaining device checks
  are in the phase document.
- Phase: [`../plans/phases/terminal-notch-hud.md`](../plans/phases/terminal-notch-hud.md)
  (section "Dynamic Island Macs (2026-11-15)")
- Reference: [`../references/dynamic-island-macs.md`](../references/dynamic-island-macs.md)

## Context

The notch companion, the attention HUD, the voice orb and the mascot were built
for a notch. The user now has a Mac with a hole-punch camera and a system
Dynamic Island (Mac17,13, macOS 27.2). On that Mac the old geometry still
returned a rect (59 x 40) and Rafu treated it as a notch. Rafu's black band
started at the screen top, next to a system island that floats below the top
edge and is drawn above every app window.

The user asked for a result that is "seamless and good". On the island the user
wants only the Usage section first. The screen is a touch screen: a touch must
act as a click.

No public API puts content into the system island on macOS 27.2. ActivityKit is
present in the 27.2 SDK but every symbol is `@available(macOS, unavailable)`.

A first design drew one black "shared island" capsule beside the system island,
inside the menu-bar band. Device checks showed that it cannot work: the menu bar
leaves only about 106 to 109 pt around the island, and MenuBarAgent gives every
hover and tap in that band to the system island, so a Rafu surface there is
never interactive. The decision below replaces that design.

## Decision

1. **Classification.** A screen is `none`, `notch` or `islandCamera`. The camera
   housing width is derived as before. The screen is an island camera when the
   housing width is less than 3 times the top safe-area inset; otherwise it is a
   notch. If the derivation fails, the screen is `none`.
   `NotchHUDGeometry.notchRect` returns a rect only for `.notch`, so every
   consumer that already asked for a notch treats an island Mac as "no notch".
2. **No interactive surface in the menu-bar band around the island.** On an
   island Mac Rafu puts no window in that band and expects no hover or tap
   there. No public API changes this routing.
3. **Two positions, one setting.** On island Macs only, Settings ▸ Notch has
   "Usage glance" (key `notchUsageGlancePosition`, values `belowIsland` and
   `menuBar`, default `belowIsland`; an unknown stored value reads as the
   default).
   - "Below the Dynamic Island": a black pill (109 x 33 pt on Mac17,13) hangs 4
     pt below the menu bar, centred under the island. It shows the mascot on the
     left and the usage ring on the right. Hover widens it to 282 pt and adds the
     percent. A click or tap opens a Usage-only card that grows down from the
     pill. The pill covers no menu item, so the macOS 27 lowering rule never
     applies to it.
   - "In the menu bar": an `NSStatusItem` among the other apps' right-side
     status items shows the usage ring and the percent. A click or tap opens a
     transient `NSPopover` (360 x 380 pt, dark) with the Usage section only and a
     close button.
   The pure type `CompanionPresence.resolve(surface:position:isEnabled:)` decides
   which surface exists. Notched and plain-display Macs keep the panel and never
   get a status item.
4. **Usage only.** On the island surface the companion offers the Usage section
   only. The rule is a pure function (`NotchSection.offered(_:on:)`). It writes
   no stored section flag and no remembered tab, so the user's choices for a
   notched Mac stay unchanged. Now Playing stops on the island surface because it
   reads the visible sections. The attention bell always uses the drop-down HUD
   on an island (no feed there). Hover never opens the card on an island; the
   "Open when the pointer rests on the notch" setting is disabled there.
5. **No private API.** Rafu uses `NSScreen.safeAreaInsets`,
   `auxiliaryTopLeftArea` and `auxiliaryTopRightArea` only.
6. **Window levels.** `NotchHUDPanel` keeps `.statusBar` and its collection
   behaviour, with two additions:
   - It overrides `constrainFrameRect(_:to:)` to return the frame unchanged,
     because AppKit moves a window ordered below the menu-bar level out of the
     menu-bar band. Every frame is already clamped to the screen by the pure
     geometry.
   - macOS 27 menu-bar overflow fix, for a NOTCHED Mac only: on macOS 27 or
     later, while the companion is collapsed on a notch surface, the panel
     orders at `mainMenu - 1` (23) and the leading wing does not start hover. The
     panel rises to `.statusBar` (25) when the hover dwell starts and is lowered
     again when the dwell is cancelled. The island pill, the plain-display pill,
     the attention HUD and macOS 26 or earlier do not change.
     **Superseded 2026-11-17 (2):** the lowering is removed. The strip stays at
     `.statusBar` on every macOS version; the `constrainFrameRect` override stays.
     See the amendment 2026-11-17 (2).
7. **No swipe code.** Rafu adds no handler for the swipe gesture on the island.
8. **Live Activities deferred.** (**Replaced 2026-12-15**; see "Amendment 2026-12-15: Live Activity".)
   A real system-island presence needs ActivityKit
   and a WidgetKit extension. That is a later phase.
   `NotchIslandUsageGlance` is a pure `Sendable` value so it can become content
   state later.

## Alternatives considered

- **A shared in-band island: one black capsule beside the system island inside
  the menu-bar band (the first design).** Rejected on device evidence. (a) At the
  macOS 27 overflow level (23) AppKit moved the capsule to y 45, below the menu
  bar. (b) A 228 pt capsule sat under menu titles. The menu bar leaves a gap of
  only about 106 to 109 pt (titles end at about 699 to 701 pt and resume at about
  805 to 807 pt on a 1512 pt screen), and the gap grows while the system island
  shows an activity. (c) Even at 109 pt the capsule got no hover and no tap:
  MenuBarAgent gives them to the system island. The evidence is in the reference
  note.
- **A usage ring on the Dock icon, with a Dock menu** (`NSDockTile` content view
  and `applicationDockMenu`). It was built and removed: the user found
  right-click then an item a poor path to usage.
- **Dock widgets.** Not possible: the Dock gives an app one square tile. Apps that
  offer "Dock widgets" use floating windows that guess the Dock's geometry, which
  breaks with auto-hide and magnification. Apple's widget path is WidgetKit
  (desktop and Notification Center), which needs an extension, as Live Activities
  do.
- **Cover or join the system island with a private Space.** Third-party reports
  describe private CGS Space calls that rank above the island. That is private
  API and fragile across macOS updates. Rejected under the architecture rule on
  private API.
- **Handle the island swipe.** No public API exists for the system island or its
  swipe. Public touch API exists (`NSEvent.EventType.directTouch`,
  `NSTouch.TouchType.direct`, `NSView.allowedTouchTypes`), but it cannot read a
  gesture that the system island owns. Rejected.
- **Detect the open "»" overflow directly and lower only then.** It needs a
  window-list change that Rafu does not observe, and reading status items needs
  Accessibility permission. Rejected; the rule uses only Rafu's own state. A
  macOS 27 layering change was used by prior art
  ([FocusIsland PR 14](https://github.com/zeapsu/FocusIsland/pull/14)).
- **Show all four sections on the island.** The user asked for Usage first.
  Rejected for this round.
- **Live Activities and WidgetKit now.** Deferred; see the revisit trigger.

## Consequences

- An island Mac gets a Usage-only companion in one of two places; notched Macs
  and no-cutout Macs keep their current frames, shapes, hover rules and sections.
- The user judged "In the menu bar" better than "Below the Dynamic Island"
  ("it's working and better than below the Dynamic Island"). The default stays
  `belowIsland`; the user chooses the other position in Settings.
- The menu-bar item shows only the most constrained usage window. It uses the
  system's own text colour, so it follows a light or dark menu bar.
- The collapsed companion on a macOS 27 NOTCHED Mac has no hover over its leading
  wing. The user reaches the companion by the housing or the trailing wing. This
  path is not device-verified (the user has no notched Mac now).
  **Corrected 2026-11-17:** this sentence was wrong. A window below the level-24
  menu bar gets no tracking-area hover, so the housing and the trailing wing also
  started no hover. See the amendment 2026-11-17.
- The island values (4 pt gap, 33 pt height, 28 pt card radius, system island
  sizes) came from screenshots and are accurate to about 1 pt. Only one island
  model was measured.
- The status item does not activate Rafu, so Escape may not reach the popover.
  This is unverified.

## Revisit trigger

Revisit decision 8 when both of these are true: macOS 27.3 is released, and
ActivityKit is available (not `unavailable`) on macOS in the SDK. Then decide
whether a WidgetKit extension fits Rafu's SwiftPM-built bundle. Revisit decision
2 if Apple documents a way for an app window to receive events in the menu-bar
band around the island. Revisit decision 6 if Apple changes the status-item
window level.

## Amendment 2026-11-15: menu bar card sections and feed routing

User decisions of the same day: no Now Playing in the menu bar card; outside
agents that need the person appear on the surface in use only; the notch tab
"Ensembles" is now named "Agents"; sub-agents show type, model and a short
description (see the amendment in
[ADR 0029](0029-agent-status-vocabulary.md)). This amendment changes decision 3
(the popover size, 360 x 380 pt, and "Usage section only") and decision 4 for
the menu bar card only. The island pill card still offers Usage only.

1. **One section host.** `CompanionSectionHost(model:host:close:)` renders the
   sections for every host. `CompanionHost` has three cases: `.notchPanel`,
   `.islandCard`, `.menuBar`. `NotchSection.offered(_:host:)` decides the
   sections: the notch panel is unchanged; the island card offers Usage only; the
   menu bar card offers Agents, Up next and Usage. Usage is always offered there
   (the status item is the usage glance); Now Playing never. Agents and Up next
   still follow the stored section flags.
2. **Three tabs, not four.** The attention feed cards (bells with inline reply)
   sit inside Up next, above the waiting rows. There is no separate Attention
   tab.
3. **Notch tab rename.** The tab "Ensembles" is now "Agents". The raw value and
   the storage key stay `ensembles`, so stored choices survive.
4. **Popover.** 380 x 460 pt; each section scrolls. It has its own remembered
   tab key, `menuBarCompanionSection`, apart from the notch's
   `notchSelectedSection`. It opens on Up next when something needs the person
   (`CompanionMenuSelection.initial`); otherwise on the remembered tab if still
   offered, else the first offered tab.
5. **Keyboard and accessibility.** Left and Right change tabs and stop at the
   ends. Command-1 to Command-3 select a tab in the menu card only. Escape
   closes. A close button sits in the tab row. VoiceOver reads the selected trait
   and spoken counts. The popover root has `.rafuMotionScope()`.
6. **Status item.** Title "42% · 2": the percent, then the number of agents that
   need the person. With no usage data the title is the count only. Above 99 it
   reads "99+". A filled dot shape at the 1 o'clock position of the ring marks
   the state without colour; a shape also works in a template image. VoiceOver
   adds "N agents need you".
7. **Bells.** While the card is open (`isMenuPopoverShown`) a bell goes to the
   card's feed (`companionArbitration(..., menuPopoverShown:)`). When the popover
   closes (`NSPopoverDelegate.popoverDidClose`) the feed cards are dropped, as in
   ADR 0016; waiting terminals stay as Up next rows. With the card closed the bell
   uses the drop-down HUD as before.
8. **Outside-agent notices.** `CompanionHost.outsideNotices(surface:position:)`
   picks one host, never two:
   - island Mac with the usage glance in the menu bar: the menu bar card;
   - notched Mac or plain-display pill: the notch panel;
   - island Mac with the pill below the island: nowhere (its card shows Usage
     only).
   The rows are information only (no reply field).
9. **Empty states.** Menu Agents: "No agents running. Start one in a terminal or
   an Ensemble." With Activity tracking off: a one-line hint and a "Connect…"
   button that opens Settings ▸ Agents. The Agents list now also shows when only
   outside agents run.
10. **Changed notch behaviour.** On notched Macs and the pill, outside agents that
    need the person now appear in the notch panel's Up next. The Agents tab shows
    outside agents that have no editor window. The tab badge counts outside
    agents.

Usage refresh behaviour is unchanged. Not device-verified at the time of this
amendment: see the "Owed device checks" in
[`terminal-notch-hud.md`](../plans/phases/terminal-notch-hud.md).

## Amendment 2026-11-15: companion chrome (visuals)

User request: copy Cider's gradient border, seamless open shape with rounded
parts, and tab padding and spacing, for the NotchHUD and the menu notch. Cider's
border is a static gradient stroke; its "animation" is the shape change as the
panel opens. This amendment adds visuals only; decisions 1 to 8 and the section
amendment above do not change.

1. **Border.** Modifier `companionGlowBorder` with pure
   `CompanionGlowPolicy.resolve(...)`. Shown only while the surface is open: the
   notch panel when open and on the widened strip while attention waits; the
   island card when open (shape unchanged); the attention drop-down while an event
   shows; the menu bar card always while shown (inset 2, radius 12, inside the
   `NSPopover`). Colours come from tokens (warning at low opacity, warning, accent
   0.65, warning at low opacity); 1 pt, 2 pt during a sweep.
2. **Motion and energy.** A 2.4 s sweep when the attention count rises (drop-down:
   a new event). A slow sweep (8 s per turn) only while open AND an agent works.
   Otherwise still. `TimelineView` (30 fps cap) is paused when still; one task
   wakes at the end of a sweep; no per-second timer. Reduce Motion, hidden or
   locked (through `rafuMotionScope`): still. Increase Contrast: one solid
   `borderStrong` line. Reduce Transparency: no low-opacity colours.
   `.rafuMotionScope()` is on the `NotchHUDView` root, because the drop-down
   belongs to no scene. Budget: under 2 % CPU while sweeping; if Instruments shows
   more, fall back to "sweep only on events".
3. **Session colour.** Product decision: the session colour stays the drop-down
   border; the gradient draws only when there is no session colour.
4. **Open outline.** `CompanionOutline`: flush top edge, concave shoulders
   `min(12, h/3)`, bottom radius `min(22, h/2)`; it animates from the closed strip
   (no shoulders, radius 12). One path fills, clips and strokes. The same path is
   the hit test (`NotchHUDPanel.hitOutline`), so clicks beside the shoulders pass
   through. Shoulders exist only on the open notch/pill panel (464 pt) and on the
   drop-down under a notch; content is inset by one shoulder each side. The
   resting strip has none, because they would change the hit area that the macOS 27
   overflow layering depends on.
5. **Tabs and cards.** Pill tabs (tokens in `CompanionChromeMetrics`) with equal
   widths for at most 3 tabs; 4 tabs cut off "Now Playing" at 440 pt. Agents
   outside Rafu appear as `CompanionAgentCardView` cards, which show the in-memory
   hook preview (it was voice-only before).

Facts and tokens: [`notch-companion.md`](../references/notch-companion.md) rules
13 to 17. Not device-verified; the owed checks are in the phase document.

## Amendment 2026-11-15: Phase B custom panel (menu bar card)

The user approved this change directly (answer "YES"); there is no hidden default
flag. It supersedes the `NSPopover` details of decision 4 in the section
amendment above and the 2 pt inset border in the visuals amendment. Tokens
`popoverBorderInset` and `popoverBorderRadius` are removed. Decisions 1 to 3 and
5 to 8 and the section list are unchanged.

1. **The card is a custom panel, not an `NSPopover`.** `CompanionMenuPanel`
   (`Sources/RafuApp/Notch/CompanionMenuPanel.swift`) is a borderless
   `.nonactivatingPanel` that hangs from the status item.
2. **One shape.** `CompanionOutline` `.open` (12 pt shoulders, 22 pt bottom
   radius). One path fills, clips, strokes (`companionGlowBorder` open-top
   stroke) and hit-tests (`NotchHUDPassthroughHostingView.hitOutline`). Size is
   404 x 460 pt: 380 content plus 2 x 12 shoulders.
3. **Placement** is the pure `CompanionMenuPanelGeometry`:
   - Screen: the one that holds the centre of the status item window, else the
     one with the most overlap.
   - Top edge: `min(statusItemWindow.minY, visibleFrame.maxY)`. This is the 45 pt
     bar on the island Mac, 37 pt on a notched Mac, 24 pt on an external display.
     With an auto-hidden or full-screen bar, it is the bottom of the shown item.
   - Centred under the item. The body keeps 8 pt from the visible sides and never
     passes the screen frame. A short screen gives a shorter card and the sections
     scroll.
   - A display change moves the card under the item; it does not close it.
4. **Morph.** `CompanionMenuRevealShape` grows from a 36 pt nub with a 0.14 s fade
   both ways. With Reduce Motion: a 0.12 s fade only.
5. **Key focus.** `canBecomeKey` is true, `becomesKeyOnlyIfNeeded` is false, and
   the panel calls `makeKeyAndOrderFront`. It does not call `NSApp.activate`, so
   the Dock and activation do not change. Window level is `.popUpMenu`;
   collection behaviour is `[.moveToActiveSpace, .fullScreenAuxiliary,
   .transient, .ignoresCycle]`.
6. **Close policy** is the pure `CompanionMenuPanelClosePolicy`. The card closes
   on: a click in another app (global monitor: left, right and other mouse-down);
   a click in another Rafu window (local monitor; it ignores the status item's own
   window so its toggle does not close and reopen the card); Escape; the close
   button; a second status item click; loss of key; a Space change;
   `com.apple.screenIsLocked`; `sessionDidResignActive`; status item removal.
7. **Every close goes through `closeCard`.** It calls
   `model.menuPopoverDidClose()` at once. ADR 0016 still holds: feed cards are
   dropped at the start of the close, not after the fade. Each open builds a new
   panel. The model API keeps the "popover" names (`isMenuPopoverShown`,
   `menuPopoverWillShow`, `menuPopoverDidClose`) for parity.
8. **Accessibility.** Window title "Rafu", subrole `.dialog`, label "Rafu". On
   close with VoiceOver on, a `.layoutChanged` notification with the status item
   button returns focus.

Not device-verified: see "Owed device checks" in
[`terminal-notch-hud.md`](../plans/phases/terminal-notch-hud.md). Facts:
[`notch-companion.md`](../references/notch-companion.md) rule 18 and
[`dynamic-island-macs.md`](../references/dynamic-island-macs.md) item 8c.

## Amendment 2026-11-17: notch hover on macOS 27, menu bar position on every Mac

The user reported from a notched Mac that the companion hides behind the notch,
with no way to hover it open, and asked for "In the menu bar" on every Mac. This
amendment corrects the Consequences sentence about the leading wing and changes
decision 3 (the position setting is no longer island-only). Decisions 1, 2 and 4
to 8 do not change.

1. **Cause.** Commit 2a2b244 (v0.1.17-beta) lowers the collapsed notch strip to
   `mainMenu - 1` (23) on macOS 27. A window under the level-24 menu bar gets no
   tracking-area hover and no clicks. Only the level change of FocusIsland PR 14
   was ported, not its pointer-geometry hover. The Consequences sentence assumed
   that the housing and the trailing wing still start hover. They do not.
2. **Pointer watch. Superseded 2026-11-17 (2): removed with the lowering.**
   While the strip is lowered (macOS 27 or later, notch
   surface only), the model compares `NSEvent.mouseLocation` with the panel
   frame (pure `CompanionPointerWatch`). A pointer in the housing or the trailing
   wing calls the existing `hoverEntered()`, which raises the panel and starts the
   dwell. The leading wing starts nothing. A global `NSEvent` monitor
   (`.mouseMoved`, `.leftMouseDragged`) runs the watch, plus a 0.1 s timer
   (tolerance 0.05 s) only while Rafu is active, because a global monitor gets no
   events then. The watch stops when the view reports the pointer, when pinned,
   and at teardown. It reads the location only; nothing is logged. A global mouse
   monitor needs no permission (device check owed).
3. **Hover starts only on a new entry (superseded with item 2).** While lowered, a pointer outside the
   hover area resets `isPointerInside` and `viewHasPointer`, because the lowered
   view gets no exit event. Without this, Escape with the pointer still on the
   strip reopened the panel after 0.15 s.
4. **Position on every Mac.** The picker (label "Companion position") shows on
   every Mac. The stored key and raw values do not change; the raw value
   `belowIsland` is historical and now means "the companion's own surface".
   Titles: "At the notch" (notch), "Below the Dynamic Island" (island), "Below the
   menu bar" (plain screen or none), "In the menu bar" (every Mac). The default
   stays `belowIsland`. `CompanionPresence.resolve` and
   `CompanionHost.outsideNotices` take the surface and an `allowsPill` flag: "In
   the menu bar" gives a status item only, and the outside notices go to the menu
   card.
5. **Settings.** "Open when the pointer rests on the notch" is disabled on an
   island and with "In the menu bar". The help text says that macOS can hide the
   status item behind the notch or in "»", and that Command-drag moves it.

Facts: [`notch-companion.md`](../references/notch-companion.md) rule 12 and
[`dynamic-island-macs.md`](../references/dynamic-island-macs.md) item 15. Not
device-verified: see "Owed device checks" in
[`terminal-notch-hud.md`](../plans/phases/terminal-notch-hud.md).

## Amendment 2026-11-17 (2): left-only resting strip on notched Macs

Device evidence (user photos, notched Mac, macOS 27, v0.1.20-beta): the "«"
overflow chevron sits immediately RIGHT of the notch, under the old trailing
wing. With Reduce Transparency on, the opaque menu bar hides a level-23 window
completely. With transparency on, the translucent bar shows it and "«" draws over
it. The pointer watch did open the strip. User decision: "Keep wings but only the
left and align 1 and 2" (left wing only; mascot and status in one row).

This amendment supersedes decision 6 (the macOS 27 lowering) and the pointer
watch and "new entry" parts (items 2 and 3) of the amendment 2026-11-17 above. The
position picker on every Mac (item 4) and the Settings text (item 5) stay.

1. **Resting notch strip = left wing + housing.** The right edge is
   `notch.maxX`; nothing sits right of the notch, so "«" stays free.
   `restingLeadingWingWidth` = 84 pt, of which `housingHiddenInset` = 16 pt is
   behind the housing, so about 68 pt shows. Mascot and one status item (attention,
   else agents, else editors) sit in one row (`CompanionRestingStatus`). The look
   is the same with and without Reduce Transparency.
2. **One layering on every macOS version.** The strip stays at `.statusBar`. Removed:
   `CompanionPanelLayering`, `CompanionPointerWatch`, the leading-wing hover
   rule. Hover is `.onHover` again. The `constrainFrameRect` override stays.
3. **Attention does not widen the notch strip.** Only the pill widens. The glow
   still shows. The hover-expanded strip (90 + 90 pt) and the open panel are
   unchanged.
4. **Test seams** (no fixed sleeps): `isHoverDwellPendingForTesting`,
   `isHoverGracePendingForTesting`, `fireHoverDwellForTesting()`.

Rejected: keep the lowering (invisible with Reduce Transparency); level 24 (not
proven to be above the status items); symmetric wings (cover "«"); widening the
strip for attention.

Risk: the open "«" overflow may draw left of the notch, under the left wing (not
verified). Facts: [`dynamic-island-macs.md`](../references/dynamic-island-macs.md)
items 9 and 15 and [`notch-companion.md`](../references/notch-companion.md) rule
12. Owed device checks:
[`terminal-notch-hud.md`](../plans/phases/terminal-notch-hud.md).

## Amendment 2026-12-15: Live Activity

Decision 8 ("Live Activities deferred") is replaced. Its revisit trigger is met: macOS 27.3 is released and
ActivityKit is available on macOS in the 27.3 SDK. Rafu can show one opt-in Live Activity with four states (agent
request, meeting recording, agent activity, usage); see the decision record about Rafu in the system Dynamic Island
as a Live Activity ([`0061-rafu-in-the-system-dynamic-island-as-a-live-activity.md`](0061-rafu-in-the-system-dynamic-island-as-a-live-activity.md)).
Decisions 1 to 7 do not change. The pill and the menu bar item stay.

## Related paths

- `Sources/RafuApp/Notch/CompanionMenuPanel.swift` (`CompanionMenuPanel`,
  `CompanionMenuPanelGeometry`, `CompanionMenuPanelClosePolicy`,
  `CompanionMenuRevealShape`)
- `Sources/RafuApp/Terminal/NotchHUDGeometry.swift`
- `Sources/RafuApp/Terminal/NotchIslandGeometry.swift`
- `Sources/RafuApp/Terminal/NotchCompanionGeometry.swift`
- `Sources/RafuApp/Terminal/NotchCompanionPolicy.swift`
  (`CompanionPresence`, `UsageMenuBarItemText`, `NotchIslandUsageGlance`;
  `CompanionPanelLayering` and `CompanionPointerWatch` were removed 2026-11-17)
- `Sources/RafuApp/Terminal/NotchCompanionModel.swift`
- `Sources/RafuApp/Terminal/NotchHUDWindow.swift` (`constrainFrameRect`)
- `Sources/RafuApp/Notch/UsageMenuBarItem.swift`
- `Sources/RafuApp/Notch/NotchDisplayPreferences.swift` (`UsageGlancePosition`,
  `CompanionHost`, `CompanionMenuSelection`, `NotchSection.offered(_:host:)`)
- `Sources/RafuApp/Notch/NotchSettingsSection.swift`
- `Sources/RafuApp/Views/NotchCompanionView.swift` (`CompanionSectionHost`)
- `Tests/RafuAppTests/NotchIslandGeometryTests.swift`

## Amendment — Answer a pending agent request

When a Rafu terminal has a pending request, the island pill shows an attention
badge. Opening the pill shows the request and its controls. After the last
request closes, the card shows Usage again. This temporary view does not change
the user's saved section selection.

Decision and limits of the request itself:
[`0042-answer-agent-requests-from-up-next.md`](0042-answer-agent-requests-from-up-next.md).
