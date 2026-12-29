# Usage rings, pace estimates, and exact Claude usage

- Applies to: the notch Usage section (`CompanionUsageSectionView`), the
  Settings ▸ Usage provider cards (`UsageProviderCardView`), the pure rules in
  `Sources/RafuApp/Usage/UsagePace.swift`, the Claude OAuth parser
  (`ClaudeOAuthStrategy.parseUsage`), and the refresh-time Claude Code
  Keychain re-read (`UsageCredentialStore.refreshClaudeKeychainCredential`).
- Last verified: Apple Swift 6.4, macOS 27.0.1 (26A434), 2026-10-19.
  Native build, full parallel and serial tests, and Lightning launch.
  Settings loaded live Claude and Codex usage with exact-source labels.

## Rule or observed behavior

### Why Claude showed "123K tok" and no ring

Every reason, in the order a refresh meets it:

1. **Not connected.** Exact usage needs Settings ▸ Usage ▸ Connect. Without
   it, `ClaudeOAuthStrategy` is unavailable and the local transcript
   estimate wins. That estimate has token totals and never a percentage, so
   no ring can draw. Before this change, nothing outside Settings said so.
2. **The Connect credential lived only in memory.** On macOS, Claude Code
   keeps its OAuth record in the Keychain item `Claude Code-credentials`;
   `~/.claude/.credentials.json` is usually absent. Connect read the item
   once and kept the token in process memory. After a relaunch, or when the
   token expired (Claude Code replaces it on its own schedule), consent was
   still recorded, Settings still said "Connected", but no usable credential
   existed, so every refresh silently fell back to the estimate.
3. **401/403** also falls back to the estimate (by design; an expired token).
4. **429, transport, malformed, and server errors** hid the whole card
   (by design: never fabricate a local result for an exact failure).
5. **Parsing gaps.** Only the first model-scoped weekly lane from `limits`
   was kept; the top-level `seven_day_opus` / `seven_day_sonnet` keys were
   ignored; a `utilization` above 100 dropped the whole window; no window
   carried its length, so no pace could be estimated.

### What changed

- `UsageWindow.windowMinutes` (additive, default `nil`) and
  `UsageSnapshot.source` (`UsageDataSource`, additive, default
  `.unspecified`). Existing memberwise calls compile unchanged.
- Claude: Session `5h` (300 min), Weekly `7d` (10 080 min), then one lane
  per model: `seven_day_opus`, `seven_day_sonnet`, then each
  `weekly_scoped` entry in `limits`, de-duplicated by model id AND display
  name, "all models" excluded, capped at six windows in total. The model
  lanes decode leniently; `five_hour`, `seven_day`, and `limits` stay strict.
- `utilization` is a 0–100 percentage. A value from 0 to 1 is a small
  percentage, never a fraction to multiply (that guess would show 1 % as
  100 %). A value over 100 (up to 1 000) clamps to 100; a negative or absurd
  value drops that window.
- `UsageDateParsing` keeps the first three fraction digits when a server
  sends microseconds (`…00.123456+00:00`), because not every
  `ISO8601DateFormatter` build accepts more.
- After Connect, a refresh may re-read `Claude Code-credentials` when consent
  exists and neither the file nor the memory copy is usable. It is
  rate-limited to once per 15 minutes for each account, a failure other than
  "not found" stops all re-reads until the next Connect, Disconnect or launch
  (the first time limit permits one more read), and only an unexpired
  credential is cached (in memory, as before). This is the bounded exception
  recorded in the decision about connected usage refresh
  ([ADR 0027](../decisions/0027-connected-usage-refresh.md)). Since 2026-12-29
  `/usr/bin/security` reads the item, so macOS does not ask (the decision about
  reading Claude Code's Keychain item with the macOS security tool,
  [ADR 0076](../decisions/0076-read-claude-keychain-item-with-the-macos-security-tool.md)).
- A failed refresh keeps the last good snapshot for up to 6 hours, marked
  stale ("Showing the last successful update"), only while the provider is
  enabled and — for exact data — network consent still exists.

### Refresh schedule (2026-11-15)

Symptom: the menu-bar percent and the popover rings did not update by
themselves. Root cause: the 180 s usage timer started only in
`NotchCompanionModel.clicked()` when the panel was pinned, and in menu-bar mode
`clicked()` returns early. The status item therefore refreshed only at install,
on popover open (60 s TTL), and on a manual refresh.

The fix is the pure, `Sendable` `UsageRefreshSchedule`
(`Sources/RafuApp/Usage/UsageRefreshSchedule.swift`). The caller passes every
`Date`, so tests drive it with a fake clock and no sleeping.

| Trigger or rule | Behavior |
|---|---|
| Turn-end hook event (`Stop`, `SubagentStop`, `StopFailure`, `SessionEnd`) | Waits 15 s (coalesce, first due time kept, so a burst is one read). Never starts sooner than 60 s after the previous read start. |
| Open a surface | Reads only when the last good read is older than 60 s. Ignores the failure backoff; the 429 and ADR 0027 Keychain gates still protect. |
| Fallback | 300 s while a status item or a panel exists; 180 s only for a pinned panel with no status item. Nothing on screen: no automatic read. |
| Failure | Backoff 300 s × failure count, count capped at 3. It also delays turn-end reads. |
| Concurrency | One read at a time. A turn end during a read asks for one follow-up read. A manual refresh bypasses the interval limits but joins a running read. A cancelled read calls `schedule.abort()`. |
| Locked or asleep screen | No read; the wake-up checks again after 60 s (`RafuMotionGate.shared.isScreenActive`). |

A read is a failure when some provider shows stale data and none came back
fresh. "No providers at all" counts as success.

Turn ends come from `AgentActivityStore.apply`. It collects providers only from
events the ledger accepted that are at most 60 s old, and calls its
`onTurnEnded` closure once per fold. The closure is deliberately not observed
state, so no view re-renders. A spool replayed at launch holds old events, so it
starts no read burst. `NotchCompanionModel.agentTurnsEnded` also ignores the
event when nothing shows usage or none of the providers has usage turned on.

No new hook entries are written. Hooks exist only through the opt-in Activity
tracking (Settings ▸ Agents). Codex hooks need the user's trust through
`/hooks`; until then only the fallback runs.

Age label (`UsagePace.ageLabel`): under 10 s "Just updated"; 10 to 59 s
"Updated 30s ago" in 10 s steps; from 60 s whole minutes rounded down. "Just
updated" had looked wrong because `observedAt` is the read start and the card
timeline ticked only every 60 s. The card timeline now ticks every 30 s.

### Pace (`UsagePace.estimate`)

Ported from Cider. Inputs: the used percentage, the window length, the
reset time, and when the snapshot was observed. `elapsed = observedAt −
(reset − length)`; `rate = used / elapsed`; `projected = rate × length`.

| State | Rule | Note |
|---|---|---|
| exhausted | used ≥ 100 (checked first, needs no reset) | "Limit reached · wait for reset" |
| runningOut | projected > 100 | "May run out in 1h 20m" |
| tight | 95 ≤ projected ≤ 100 | "Tight · near the limit at reset" |
| enough | otherwise | "On pace · ~N% spare at reset" |
| unknown | no percent / observation older than 20 min / no reset / reset passed / no or bad length / elapsed under 15 min | one note per reason |

An elapsed reset takes priority over exhausted: a retained 100% window
must ask for new data after its reset, not tell the user to keep waiting.
The exhausted state still works without a known reset.

### Presentation rules

- Ring level follows the USED share and the pace, never the display mode:
  warning at 80 % used or a warning pace, critical at 95 % or exhausted.
  Above normal, the ring uses the warning/error token AND a triangle glyph,
  and VoiceOver hears "warning".
- `UsageDisplayMode` (Used/Remaining) persists in `UsageDisplayModeStore`
  (`usageDisplayMode` key, suite-name idiom) and lives on
  `NotchCompanionModel` so the notch and Settings agree.
- The ring draws no sweep under Reduce Motion. Cards update their countdowns
  through `TimelineView(.periodic(from: .now, by: 30))` (60 before
  2026-11-15), which runs only while the card is on screen.
- The notch's "Connect for exact usage…" opens Settings ▸ Usage through
  `SettingsPaneRouter` + `openSettings()` (after `NSApp.activate()`, since
  the notch panel never activates the app). The Settings card's button runs
  the existing `UsageSettingsModel.connect` flow and then refreshes.

### Activity-style ring cluster (2026-10-19)

The notch Usage section and Settings ▸ Usage share one card
(`UsageProviderCardView`) whose rings are drawn by `UsageRingClusterView` on
the shared primitive `Sources/RafuApp/Support/RafuProgressRing.swift`
(determinate, concentric, no sweep). The first restyle was rejected by the
user as "ugly"; the rules below are the accepted second pass.

- **Up to three concentric arcs**, outermost first: the 5h window, then the
  weekly window, then the next window. Windows beyond the third are
  legend-only rows — they are never drawn as arcs. `RafuProgressRing` has a
  pure `nonisolated static func diameters` that implements the skip rule.
- **Percent filtering happens upstream.** `UsageWindowPresentation.usedPercent`
  drops invalid or out-of-range percentages, so the ring view never draws one.
- **Stable hue per ring index**, not per state: `UsageCardInk.toneColors` =
  accent, info, success (Indigo ≈ gold / blue / green; Khadi uses darker
  equivalents). Hue separation between the three is 85–185°. A warning or
  critical level never recolours an arc.
- **Track** = the arc's own colour at 22 % opacity, 35 % under Increase
  Contrast (Color mode; for Monochrome, see "Ring colors" below).
- **Sizes**: compact 56 / 7 / 2 with diameters `[56, 38, 20]`; full 92 / 11 / 3
  with diameters `[92, 64, 36]`.
- **Centre text only when there is exactly one arc.** With two or three arcs a
  centred number cannot be attributed to a ring.
- **Legend** is one `Grid` with right-aligned monospaced percentages.
- **Exactly one warning triangle per window**, on the legend row, tinted by
  `warningTint(for:)`. Pace lines keep their text but pass
  `showGlyph: false`, because `UsageRingLevel.level` already returns a warning
  level whenever `pace.warning` is true — otherwise one window showed two
  triangles.
- **No hover popover.** Detail is a `.help` tooltip.

This supplements, and does not replace, the colour-alone rule in
"Presentation rules": meaning still arrives through the triangle glyph, the
legend text, and VoiceOver, never through hue.

### Ring colors: Color or Monochrome (2026-10-21)

Settings ▸ Usage ▸ Display has a second row, **Ring colors**, with the same
themed segmented control as "Rings show". There is no toggle in the notch.

- `UsageRingPalette` (`.color`, `.monochrome`) is next to `UsageDisplayMode`
  in `UsagePace.swift`. It persists in `UsageRingPaletteStore`
  (`usageRingPalette` key, suite-name idiom; an unset or unknown value is
  `.color`). It lives on `NotchCompanionModel` (`usageRingPalette`,
  `setUsageRingPalette`) so the notch and Settings change together.
- The mode changes only how `UsageCardInk` resolves a tone.
  `UsageRingTone`, `UsageRingCluster`, and `UsageRingLevel` do not change.
  `UsageCardInk.notch` and `.settings` take `palette:` and
  `increasedContrast:`. Each call site reads
  `@Environment(\.colorSchemeContrast)`.
- **Color** (the default) does not change: accent, info, success, and each
  ring tints its own track (`trackColor == nil`).
- **Monochrome**: every tone is the ink's `primary` text color (the notch's
  `NotchInk.primary`, `Color.primary` in Settings) at opacities
  **1.0 / 0.62 / 0.38**, outermost first. Each step is about 0.25 to 0.4, so
  three nested rings stay separate on the dark notch and in a light or dark
  Settings form. All rings share one track at **0.14**. The track is set
  through `RafuProgressRing.Arc.track`. A per-ring tint at 22 % would make
  the inner track about 0.08, which is almost invisible. The track is
  always fainter than the faintest ring, so an unfilled track never looks
  like a fill.
- **Increase Contrast** in monochrome: **1.0 / 0.78 / 0.58**, track
  **0.24**. The order stays the same.
- The legend dot uses the same `color(for:)` as its ring arc, so in
  monochrome each row still matches its ring by shade.
- The warning triangle and the warning or critical pace text keep
  `palette.warning` and `palette.error` in both modes. They show meaning, not
  decoration.

Tests: `UsageRingClusterTests` (`inkColorPaletteIsUnchanged`,
`inkMonochromeUsesOneInkAtDescendingOpacity`, which compares the RGB and
opacity of each resolved `Color.Resolved`; `inkMonochromeKeepsWarningTints`,
`inkMonochromeIncreasedContrast`, `inkLegendSwatchMatchesRing`) and
`UsagePaceTests.usageRingPaletteStoreRoundTrip`.

### Pace is window-aligned; "N% today" is not (2026-11-17)

Pace (`UsagePace.estimate`, the widget pace line, the dots' today band, the
seven-day columns) counts 24-hour slices from the window start (`resetsAt` minus the
window length). The widget text "N% today" is the used percent since local midnight
(`todayStart` and `todayUsed` in the snapshot). Rule: keep the two apart. Do not feed
the calendar value into pace, and do not feed the slice count into the text.

Why: a slice starts at the reset time of day (18:30 IST for a 13:00Z reset), so the
slice count showed "0% today" for use that happened on the user's local day. A pace
rule needs equal 24-hour slices; a person reading "today" expects a calendar day. The
column highlighted in a widget is a window slice, so its value can differ from the
text. This is intended. Evidence and cases: "Today text" in
[`usage-widgets-catalog.md`](usage-widgets-catalog.md). The rings and
`UsagePace.estimate` themselves did not change.

### `Date.FormatStyle.timeZone(_:)` does not change the rendering zone

`Date.FormatStyle.timeZone(_:)` configures the time-zone **name symbol**
field (what "ZZZZ"-style output looks like); it does not re-render the date in
that zone. To format an instant in a specific zone, set the property:

```swift
var style = Date.FormatStyle(date: .omitted, time: .shortened)
style.timeZone = tz
```

## Why it matters

Exact percentages were available all along but invisible unless the person
found Connect, and they vanished again on the next launch. Rings without a
window length cannot estimate pace, and a ring that only changes colour
fails the colour-alone rule.

## Reproduction or evidence

`Tests/RafuAppTests/Usage/UsagePaceTests.swift` (synthetic data only) and the
updated `ClaudeOAuthTests.claudeOAuthMapsUsageFixture` (the fixture now
yields four windows). On Linux these ran in a scratch package with a
Security-framework stub: 56 tests passed, together with the existing Claude
and Codex OAuth tests. That is not evidence for the repo suite.

## Verification commands

```bash
./script/format.sh --lint
./script/build.sh
swift test --filter UsagePace
swift test --filter ClaudeOAuth
./script/build_and_run.sh --verify   # then open the notch Usage tab and Settings ▸ Usage
```

Manual checks: a not-connected Claude card shows the token line, "Estimated
from local transcripts", and the Connect button; after Connect it shows 5h,
7d, and model rings with "↻" countdowns; relaunch Rafu and confirm the rings
return without a second Connect and with no Keychain prompt; toggle
Used/Remaining; enable Reduce Motion; check VoiceOver on a ring.

Refresh schedule (2026-11-15), toolchain: Xcode with macOS 27.2 SDK (26B118),
Swift 6 language mode, Darwin 27.2.0, Mac17,13. The implementor ran format,
build, and the full parallel suite green on the branch. Main gate run by
coordinator; no serial result is recorded here.

```bash
swift test --filter UsageRefreshScheduleTests
swift test --filter AgentActivityStoreTests
swift test --filter NotchCompanionModelTests
```

On-device checks still owed: with Activity tracking on, the percent updates 15
to 75 s after a Claude turn; no reads while the screen is locked; at most one
read per minute under rapid turns.

## Related code, ADRs, and phases

- Code: `Usage/UsageRefreshSchedule.swift`,
  `AgentTracking/AgentActivityStore.swift` (`onTurnEnded`),
  `Terminal/NotchCompanionModel.swift` (`usageWakeFired`, `agentTurnsEnded`),
  `Usage/UsagePace.swift`, `Usage/Providers/ClaudeProvider.swift`,
  `Usage/UsageStores.swift`, `Usage/UsageRegistryReader.swift`,
  `Views/UsageRingView.swift`, `Views/UsageProviderCardView.swift`,
  `Support/RafuProgressRing.swift`,
  `Views/NotchSectionViews.swift`, `Settings/UsageSettingsTab.swift`,
  `Settings/SettingsPaneNavigation.swift`.
- ADR: [`../decisions/0017-usage-provider-trust-transition.md`](../decisions/0017-usage-provider-trust-transition.md)
  and [ADR 0027](../decisions/0027-connected-usage-refresh.md).
- References: [`usage-provider-contract.md`](usage-provider-contract.md),
  [`notch-companion.md`](notch-companion.md),
  [`nonisolated-extension-isolation-trap.md`](nonisolated-extension-isolation-trap.md)
  (the `static func` on a `View` struct case met by `RafuProgressRing`).

## Ring-cluster verification, 2026-10-19

On `main` at ba00643 (Apple Swift 6.4 (swiftlang-6.4.0.34.1), macOS 27.0.1
(26A434)): format lint clean; build with 0 warnings, test targets included;
parallel suite 250 + 2631 tests passed; `--no-parallel` (CI mode) 250 + 2631
passed; `./script/build_and_run.sh --verify` launched Rafu Lightning.
Commits 8262d4e and 6fe806e (the restyle).

Open manual checks, none done by a person yet: legibility of the three hues in
the notch under Indigo and under Khadi; a 1–2 % window still readable as a
round-cap dot (this relies on Core Graphics round line caps and is not
asserted by a test); a six-window Claude snapshot in the notch (three arcs
plus three legend-only rows).

## Mac integration review, 2026-10-19

Reviewed with Apple Swift 6.4 on macOS 27.0.1 (26A434). Two regression
cases were added: results arriving after Disable or Disconnect must not
restore forbidden snapshots, and a retained full window must stop reporting
exhausted after its reset. The synthetic tests cover both without reading
Keychain or making provider requests.

The macOS accessibility tree exposed the custom Used/Remaining control as
two buttons with the same inherited accessibility label. The display-mode
control now contains separate accessible buttons, and the shared themed
segmented control exposes the selected trait. Its theme colors stay intact. Check both option names and selection in the accessibility
tree; visual labels alone do not prove keyboard or VoiceOver usability.
