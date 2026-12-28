# Motion gate and idle CPU — a chained `withAnimation` never stops by itself

- **Applies to:** every repeating or indefinite animation in Rafu, especially
  ones hosted in an `NSHostingView` on a panel (the notch companion), plus the
  periodic timers and the status-bar memory readout.
- **Last verified:** Apple Swift 6.4 (swiftlang-6.4.0.34.1), macOS 27.0.1
  (26A434), on 2026-10-20, on `main` at 716370a; the leftovers were fixed
  and measured on the same toolchain at 0dce2ae and the commit after it.

## Rule or observed behaviour

### The cause

The notch mascot's "breathing" was a chained `withAnimation` — each completion
started the next leg — driving an `NSHostingView` at 120 Hz. Every frame cost a
full AppKit display cycle plus a `setFrameTransform`, and nothing ever stopped
it: a panel that has been `orderFront`ed still counts as **visible** behind the
lock screen, so the app kept animating a screen nobody could see.

### The gate

`RafuMotionGate` decides whether motion is allowed, from three inputs:

- screen lock — an **initial read** through
  `CGSessionCopyCurrentDictionary()` plus the distributed lock/unlock
  notifications. The initial read matters: the notifications alone leave the gate
  wrong for a process that starts while the screen is already locked.
- display sleep.
- session active.

Per-window occlusion is combined with that and published as
`\.rafuMotionAllowed` in the environment. Gated surfaces: the spinner, the
commit border, the playback bars, the waveform, the mascot, and the
onboarding glow.

### Rules that fell out of the fix

- **Stopping a `repeatForever` animation requires a `disablesAnimations`
  write.** Simply not scheduling the next leg is not enough for an
  already-running `repeatForever`.
- **`TimelineView` is not an idle-safe clock.** With *any* schedule it kept the
  view at roughly 240 updates/s. The idle mascot therefore writes state at
  **15 Hz** instead, and breathes only while engaged. At rest it runs no task
  and writes nothing (since 2026-12-27; before that it blinked or glanced once
  every 4–6 s).
- **Measured and rejected:** `.help`, `sizingOptions`, and `drawingGroup` gave
  no gain on this view, and `drawingGroup` was **worse**.
- Periodic timers are coalesced, carry a tolerance, and pause while locked.
- The status bar reports `phys_footprint`, which is the number Activity Monitor
  and the plan's memory budget use — not `resident_size`.

## Why it matters

An idle editor burning ~15 % CPU behind a lock screen is a battery and thermal
defect, and it is invisible in every normal test: the app is "idle", no timer
fires in a test, and the animation only misbehaves on a real display link.

## Reproduction or evidence

Measured with the app idle and the screen locked:

| State | CPU | `RootDisplayList` updates / 10 s |
|---|---|---|
| Before, locked | 14.4–15.7 % | 2891 |
| After, locked | 0.0 % | 0 |
| After, idle visible-equivalent | ≈1.4 % | — |
| After, engaged breathing | 2.3–4.2 % | — |
| Before, engaged (chained animation) | 16–19 % | — |

Raw traces and `top` captures are in the session scratchpad under `perf/`
(before) and `perf2/` (after).

The mascot rows are history: they measured the vector mascot, and the idle row
(≈1.4 %) is from the time when the idle strip blinked at rest.

The ball of yarn, measured 2026-12-28 (Release build, M5 Pro, macOS 27.3, capsule
below the Dynamic Island, `top` for 8 to 12 s, a picture of the strip as proof of
the state): at rest 0.2 % for the whole app; working 3.9 % at 20 writes a second,
above the limit of 3 %, so the rate is 14 now (not measured again yet); needs you
4.9 %, limit 6 %. To bring the strip into a state: a Claude Code session outside
the app sends "working" with each tool call; a `Notification` event with
`permission_prompt` through the hook helper gives "needs you". With the Live
Activity on and the position "menu bar" there is no strip, so a measurement then
says nothing.

### Mascot schedule in the notch strip and the Dynamic Island (2026-12-27)

At rest: no task and no write. Hovered, expanded or pinned at rest: 10 s of
breathing at 15 writes a second, then still. Working: the move `work`, in place,
at 14 writes a second, for as long as the state holds. Needs you: 30 a second,
for as long as the state holds. Reply ready: one hop of 4 s for each reply. A
frame equal to the one before is not written, so a test of the frame rate counts
wakes, not writes. The limits to measure are in
[`notch-companion.md`](notch-companion.md), section "Mascot: the yarn ball in all
places (2026-12-27)".

## Verification

```bash
top -l 5 -pid "$(pgrep -x RafuLightning)" -stats pid,cpu,idlew
xctrace record --template 'SwiftUI' --attach RafuLightning --output /tmp/rafu.trace
```

Read `RootDisplayList` update counts from the SwiftUI template. Lock the screen
for the locked measurement; do not infer it from an occluded window.

## Leftovers fixed after 716370a

Measured on a Debug build with the screen locked and a temporary bypass that
forced `\.rafuMotionAllowed` to `true` on the one view under test (the bypass
was never committed). `top -l 50 -s 1`, mean of the last 25 samples:

| Surface | Before | After |
|---|---|---|
| Mascot, working mood | 9.6 % CPU, 13.8 idle wake-ups/s | 2.0 % CPU, 0 idle wake-ups/s |
| `NotchPlaybackIndicator` | 7.2 % CPU | 0.9 % CPU |
| No bypass (gate closed) | 0.0 % | 0.0 % |

- **Working mood.** The trail spin and the antenna bob were chained
  `withAnimation` legs, so the panel rendered every display frame. They are
  now plain state writes at 20 Hz (`RafuMascotWorkingMotion`), from a
  `Task.sleep` loop in the mascot's `.task(id:)`, which already restarts on
  `\.rafuMotionAllowed` and Reduce Motion. Only the blink after every third
  bob is a short animation.
- **Playback bars.** The `TimelineView` is gone. A `.task(id: animating)` loop
  writes the time at 8 Hz with animations disabled.
- **Settings and other windows.** `Settings`, the Workspaces window, the
  Ensemble icon-library panel and the diagram sheet now apply
  `rafuMotionScope()`. The environment default stays `true`; an `@Entry`
  default cannot read the main-actor gate and would not update. A new window
  root, or a new `NSHostingView` or `NSHostingController` that is a window's
  content, must apply the scope itself.
- **Onboarding glow.** The `repeatForever` pulse now restarts on a change of
  `\.rafuMotionAllowed` or Reduce Motion, and stops with a non-animated write.
  The Ken Burns drift is a finite animation and is not gated.
- **Memory timeline.** `MemoryTimeline` reads `phys_footprint` through
  `ProcessMemorySample.displayBytes`, the same figure as the status bar. The
  entry field is still named `residentBytes`.

- **Launcher accept loop.** `LauncherIPCServer` ran its blocking `accept` in
  a `Task.detached`, which held one cooperative-pool thread for the whole app
  session. It now runs on one dedicated `Thread` named "Launcher IPC accept".
  The thread hands each accepted fd to the actor and waits on a
  `DispatchSemaphore` until that registration ends, so connections still
  register one at a time against the live-connection cap. `stopListening()`
  sets an `Atomic<Bool>` stop flag, closes the listener (which ends the
  blocked `accept` with an error), and awaits an `AsyncStream` that the
  thread finishes when it returns. Each connection's reads still run in a
  detached task, bounded by `SO_RCVTIMEO` (5 s).

No known leftovers remain from 716370a.

## Related code, ADRs, and phases

- `RafuMotionGate` and the `\.rafuMotionAllowed` environment key; the notch
  companion views.
- `RafuMascotWorkingMotion` and `NotchPlaybackIndicator` in
  `Sources/RafuApp/Notch/NotchMascotView.swift` (the vector mascot, shown only
  with Increase Contrast or a missing picture); `RafuMascotRoutine` in
  `NotchMascotMoves.swift`; the accept thread in
  `Sources/RafuApp/Launcher/LauncherIPCServer.swift`.
- [`notch-companion.md`](notch-companion.md),
  [`memory-attribution-and-timeline.md`](memory-attribution-and-timeline.md),
  [`memory-caps-and-pressure.md`](memory-caps-and-pressure.md)
- Commits on `main`: 5a0e873, 716370a, 0dce2ae, and the launcher accept-thread commit.
