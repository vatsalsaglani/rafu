# ADR 0039: WidgetKit extension packaging and data path

- **Status:** Accepted (2026-11-15). The user approved the widget designs.
  Gallery visibility with ad-hoc signing is **not confirmed** (see Consequences).
- **Date:** 2026-11-15
- **Related:** [ADR 0037](0037-dynamic-island-macs.md) (it deferred Live
  Activities and WidgetKit until macOS 27.3)

## Context

Rafu is a SwiftPM package. `script/build_and_run.sh` assembles the `.app` by hand.
WidgetKit needs a sandboxed app extension (`.appex`) inside `Contents/PlugIns`.
The widgets show agent usage. They need data from the app, and the extension is
sandboxed.

## Options considered

Packaging:

1. **SwiftPM executable plus a script-assembled appex.** Chosen.
2. An `xcodebuild`-only extension project. Not chosen.
3. Move the app to Xcode. Not chosen.

Data path from the app to the extension:

1. **A home-relative read-only temporary exception.** Chosen for now.
2. An App Group container. Rejected for ad-hoc signing (below); planned with
   Developer ID.
3. Timeline only (no shared data). Not chosen.

## Decision

**Target and link.** A SwiftPM executable `RafuWidgets`, linked with
`-Xlinker -application_extension -Xlinker -e -Xlinker _NSExtensionMain`. Without
`-e _NSExtensionMain` the extension crashes at start with SIGTRAP in
`_EXRunningExtension._shared`. Shared pure code lives in `RafuWidgetShared`, built
with `-application-extension`.

**Bundle.** The appex `Info.plist` has `CFBundlePackageType` `XPC!` and
`NSExtensionPointIdentifier` `com.apple.widgetkit-extension`. The bundle id is the
app bundle id plus `.widgets`. There is one bundle id and one data folder per
variant (release and Lightning).

**Signing.** Sign the appex first, then the app. See
[`build-and-run.md`](../references/build-and-run.md) for the script contract.

**Data.** The extension sandbox has the entitlement
`com.apple.security.temporary-exception.files.home-relative-path.read-only` for
`/Library/Application Support/<App>/Widgets/`. Verified: reading the snapshot
works; listing the parent is denied; `~/.claude` and `~/.zshrc` are denied. The
app writes the snapshot atomically; the extension only reads. The snapshot holds
no credentials and no identity. The extension must never read `~/.claude` or
`~/.codex`.

**App Group rejected for now.** With ad-hoc signing, `containermanagerd` refuses
the group (group ids must be prefixed by the requestor's Team ID) and the write
fails with error 513. Move to a `<TEAMID>.dev.vatsalsaglani.rafu` App Group when
Developer ID signing is in place.

**Distribution.** Temporary exceptions are not allowed on the Mac App Store but
are allowed for Developer ID. Release needs Developer ID signing and
notarization added to `release.yml`.

**Families and rendering.** macOS 27 families: `systemSmall`, `systemMedium`,
`systemLarge`, `systemExtraLarge`, and the new `systemExtraLargePortrait` (macOS
27 only). No accessory families on macOS. Rendering modes: `fullColor`,
`accented`, `vibrant`.

## Amendment 2026-11-15: W1 shared code, snapshot v2, reload rule, usage link

Merge "W1 Rings widget with shared usage code, theme inks, usage link" (commit
c30a519).

**Shared code.** The usage types the widget needs moved from the GUI target to
`RafuWidgetShared`: `UsageWindow`, `UsagePace`, `UsageDisplayMode`,
`UsageRingPalette`, `UsageRingLevel`, `UsageWindowPresentation`, the ring cluster
types, and the builder `make(windows:...)`. They are `public`, use Foundation
only, and are built with `-application-extension`. `UsageLevelThresholds` (80 and
95) and the monochrome opacity steps are new there. `RafuApp` re-exports the
module with `@_exported import RafuWidgetShared`, so no app call site changed. The
app keeps `make(snapshot:...)` as a `nonisolated` overload. App-only card rules
moved to `Usage/UsageCardPresentation.swift`. **The extension never links the GUI
target.**

**Snapshot v2.** New optional `inks` (light and dark accent, info, success,
warning, and critical as hex, from `RafuTheme.widgetInkSet`, cached per theme id;
the System theme writes both sets), `Provider.source`, and `Provider.tokenSummary`.
The reader accepts versions 1 and 2. A token-only provider appears only when its
source is `.localEstimate`. The extension never parses theme JSON; a user theme
file is read once per theme id, in the app.

**Reload rule.** The app reloads the timeline on a data change and also when 15
minutes passed since the last reload (`keepAliveInterval`). Reload on change only
leaves an old `writtenAt`, so the widget showed "stale" after 20 minutes. This is
about 4 reloads per hour while Rafu runs. Risk: the WidgetKit reload budget
(about 40 to 70 per day, not verified here) may throttle reloads; the widget then
shows an honest stale state.

**Usage link.** The widget opens Rafu with one URL scheme per variant, from
`RafuDeepLink`: `rafu://usage` (release) and `rafu-lightning://usage`
(Lightning). One scheme per variant means a Lightning widget never opens the
release app. The rules and the security review are in
[`usage-deep-link.md`](../references/usage-deep-link.md).

Platform and isolation nuances are in that note and in
[`usage-widgets.md`](../plans/phases/usage-widgets.md). The decision did not change
the packaging, signing, or data path above. The gallery question stays open.

## Amendment 2026-11-15: W2 snapshot v3, daily usage log

Commit bb1c43a, merge e23da21. Details and rules:
[`usage-sample-log.md`](../references/usage-sample-log.md).

**Snapshot v3.** `currentVersion` is 3 and `supportedVersions` is 1 to 3. `Window`
gains optional `windowStart` and `daily: [Double?]` on the first 7-day window of
each provider (7 values: past days, today so far, `nil` for future days).

**Daily usage log.** The app keeps a bounded usage sample log (35 days, at most
20,000 records and 2 MiB; short JSON keys; no identity, no tokens) at
`~/Library/Application Support/<App Name>/Usage/usage-samples.json`. It is
**outside** the widget folder: the extension never reads it and receives only the
split inside the snapshot. The data-path decision above (one read-only
home-relative exception for the `Widgets/` folder) did not change. It is written
only from a staged Rafu or Rafu Lightning bundle.

**Publisher.** Log records come from fresh providers only. The app appends through
`UsageSampleLogStore`, attaches the split in a detached task, writes the snapshot,
and reloads both widget kinds. Write tasks chain (each waits for the previous and
is not cancelled), so the newest snapshot is written last.

**Hundred widget.** Kind `dev.vatsalsaglani.rafu.widgets.hundred`, small and
medium. The packaging and signing decisions did not change. Known limits: the
publisher fingerprint excludes the split; interpolated days are not marked as
estimated in W2 (W3 adds a flag); the log is not deleted when a provider is turned
off.

## Amendment 2026-11-15: W3 estimated flag, W4 families

Merges e962e3e (W3) and 34a2dea (W4). Widget rules:
[`usage-widgets-catalog.md`](../references/usage-widgets-catalog.md). Estimated
rule: [`usage-sample-log.md`](../references/usage-sample-log.md).

**Snapshot v3, no version change (W3).** `Window` gains optional
`dailyEstimated: Bool?`. A missing key reads as `nil`, and `isDailyEstimated` maps
`nil` to `false`. `currentVersion` stays 3, so no reader changes. An older
extension ignores the key. The data path, signing and packaging did not change.

**Families (W3, W4).** Seven widget (kind `dev.vatsalsaglani.rafu.widgets.seven`):
`systemMedium` and `systemLarge`. Board widget (kind
`dev.vatsalsaglani.rafu.widgets.board`): `systemExtraLarge`, and
`systemExtraLargePortrait` only on macOS 27. The macOS 27.2 SDK declares that
family `@available(macOS 27.0, iOS 27.0)`. The deployment target is macOS 15, so
both `supportedFamilies` and every `family ==` comparison need
`if #available(macOS 27.0, *)`. Four kinds are registered now; the publisher
reloads all of them (`WidgetSnapshotPublisher.widgetKinds`).

## Amendment 2026-11-15: Codex rollout backfill

Commit 9c7e7b2. The Hundred and Seven widgets can show earlier days of a Codex
week because Rafu reads its own user's Codex rollout files once a day
(`~/.codex`, read only, bounded) and merges weekly-window samples into the usage
sample log as backfill records. The extension still never reads the log or
`~/.codex`; the data path, signing and packaging are unchanged. Only the Codex
provider, only when it has a snapshot, only from a staged bundle. Backfill
records never change live ones, and the log format stays version 1 (an optional
`"b"` key). Limits, gates and the merge rule:
[`usage-sample-log.md`](../references/usage-sample-log.md).

## Amendment 2026-12-15: Live Activity

`RafuWidgets` also registers an `ActivityConfiguration` on macOS 27.3 or later. `RafuWidgetShared` imports
ActivityKit in one gated file; all other shared code stays Foundation only. Both plists get
`NSSupportsLiveActivities`. The extension bundle gets PNG art made at build time, and both bundles get
`Metadata.appintents` from a script step. The snapshot data path, the entitlements and the signing order do not
change. The comment in `script/build_and_run.sh` that said `-e _NSExtensionMain` is not necessary was wrong and is
corrected. See the decision record about Rafu in the system Dynamic Island as a Live Activity
([`0061-rafu-in-the-system-dynamic-island-as-a-live-activity.md`](0061-rafu-in-the-system-dynamic-island-as-a-live-activity.md)).

## Phased plan

W0 to W4 and the daily usage log are tracked in
[`usage-widgets.md`](../plans/phases/usage-widgets.md).

## Consequences

- **Gallery visibility with ad-hoc signing is unconfirmed.** `chronod` logs
  "purging instead because we shouldn't cache it ... isApple? false". A real
  Apple Development or Developer ID identity may be needed. A real Apple
  Development identity was not tested (none on the machine).
- The temporary exception is a Developer-ID-only path; moving to the App Store
  would need the App Group.
- The widget build stamps the SDK like every other binary; see
  [`sdk-build-version-stamp.md`](../references/sdk-build-version-stamp.md).
- Diagnostics: call `/usr/bin/log` by full path (in zsh `log` is a shell
  builtin). The handoff also named `screencapture -l` as a widget diagnostic
  note, but gave no detail.

## Revisit trigger

Revisit when Developer ID signing exists (switch to the App Group and drop the
temporary exception), if the gallery refuses ad-hoc appexes, or if a future
macOS adds a widget path that does not need an extension.

## Related

- Reference: [`sdk-build-version-stamp.md`](../references/sdk-build-version-stamp.md),
  [`build-and-run.md`](../references/build-and-run.md),
  [`usage-deep-link.md`](../references/usage-deep-link.md)
- Phase: [`usage-widgets.md`](../plans/phases/usage-widgets.md)
