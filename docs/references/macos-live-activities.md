# macOS Live Activities and the system Dynamic Island (macOS 27.3)

- Applies to: any work that shows Rafu content as an ActivityKit Live Activity
  on macOS: the system Dynamic Island on Mac17,13, and the menu-bar
  presentation on other Macs; the `RafuWidgets` extension
  (`Sources/RafuWidgets/`, `script/build_and_run.sh`, `Package.swift`); App
  Intents buttons inside a Live Activity; signing of local test builds; the
  shipped Live Activity code (`Sources/RafuWidgetShared/LiveActivity/`,
  `Sources/RafuWidgets/LiveActivity/`, `Sources/RafuApp/LiveActivity/`),
  `script/build_and_run.sh`, `script/release_local.sh`.
- Last verified: macOS 27.3 (26C62) on Mac17,13 (system Dynamic Island),
  Command Line Tools 27.3 SDK (`MacOSX27.3.sdk`), Swift 6.4.4, 2026-12-15.
  Xcode.app was 27.2 (27B52) for the first spike checks; the merged-app checks
  used Xcode 27.3 (27C47). Items 1 to 12 come from a separate hand-built spike
  app, not Rafu. The user confirmed each visual result on the device
  (screenshots and a screen recording); the sizes come from the extension's own
  log. Items 13 to 24 describe the shipped feature on `main` (head `e5a26485`)
  and its checks; the Swift version of the Xcode 27.3 toolchain was not
  recorded.

## Rule or observed behavior

**1. The API is public from macOS 27.3, but only in the 27.3 SDK.** In the
27.3 SDK `.swiftinterface` files these are `macOS 27.3`: ActivityKit
`Activity`, `Activity.request(attributes:content:pushType:)` (and the `style:`
overloads), `update`, `end`, `activities`, `activityUpdates`,
`activityStateUpdates`, `ActivityAuthorizationInfo`; WidgetKit
`ActivityConfiguration`, `DynamicIsland`, `DynamicIslandMode`,
`DynamicIslandExpandedRegion`, `supplementalActivityFamilies`; AppIntents
`LiveActivityIntent`. The 12 iOS calls that iOS deprecated (the `contentState:`
forms) stay `macOS, unavailable`. In the 27.2 SDK every one of these is
`@available(macOS, unavailable)`; that is the state that the decision record
about Usage surfaces on Dynamic Island Macs (ADR 0037) described. A 27.3 OS with
a 27.2 SDK still cannot compile them.

**2. A WidgetKit extension draws the activity.** `Activity.request` from an app
with no WidgetKit extension that declares an `ActivityConfiguration` fails with
`ActivityAuthorizationError.unsupportedTarget` ("Target does not include
NSSupportsLiveActivities plist key"). The extension is a normal sandboxed
`com.apple.widgetkit-extension` appex, the same kind as `RafuWidgets.appex`.

**3. `NSSupportsLiveActivities = YES` goes in the app's Info.plist** (the
spike also put it in the appex Info.plist).

**4. The extension must be linked with the extension entry point.** Without
`-Xlinker -application_extension -Xlinker -e -Xlinker _NSExtensionMain` the
appex traps (`EXC_BREAKPOINT`) in `_EXRunningExtension._shared` during
`_EXExtension.bootstrap`, every time chronod starts it. The activity is then
"active" but the island shows nothing. `Package.swift` already sets these flags
for `RafuWidgets`; the comment in `script/build_and_run.sh` that said no
`-e _NSExtensionMain` is needed was wrong for this reason (corrected in the
Live Activity work).

**5. The app must not be in a temporary folder.** From `/private/tmp`,
`liveactivitiesd` logs "App does not exist" and the request fails as
`unsupportedTarget`, even when Launch Services has the bundle registered. A
copy in `~/Applications` worked, and (checked later the same day) a start from
the repository `dist/` folder also worked.

**6. What does not need a Team ID.** An ad-hoc signed, non-sandboxed app with an
ad-hoc signed appex can start, update and end an activity, and the island draws
it. `ActivityAuthorizationInfo().areActivitiesEnabled` was `true` by default.

**7. An activity outlives a killed process.** After the app was killed, its
activity stayed in the island with its last value. End stale activities at
launch: `for a in Activity<T>.activities { await a.end(nil, dismissalPolicy:
.immediate) }`.

**8. Measured sizes on Mac17,13** (GeometryReader in each region, logged by
the extension):

| Region | Measured |
|---|---|
| Compact leading / trailing | an icon and a short text fit; live updates show |
| Compact usage bars (2026-12-16) | 3 pt bars with a 3 pt minimum and a 0.15 track showed as two dots at 16% and 21% (user report). Now 4 pt wide, 16 pt track at 0.35, fill `compactBarFillHeight` (at least 4 pt). Not yet seen on the device |
| Expanded center | 222 pt wide by default |
| Expanded bottom | 238 pt wide by default |
| Expanded, wider content | 400 pt requested → given (center 370 x 100); 600 pt requested → capped, center 386 x 90. Maximum content width ≈ 386 pt |
| Expanded height | grows with content; a 200 pt bottom region showed in full; no maximum found |
| Expanded leading / trailing | width **0** (heights 46–128); beside the camera; not usable |
| Top of the expanded island | behind the camera housing; content starts below it |
| Lock screen / banner (content closure) | 260 x 60 |

**9. `ScrollView` is not supported.** WidgetKit draws its "unsupported view"
placeholder (a yellow box with a red prohibition sign). Content taller than its
region is not clipped cleanly and draws into the next region. Size content to
fit, and page it.

**9a. No swipe between pages (checked 2026-12-16 on the touch screen).** A
horizontal `ScrollView` with `.scrollTargetBehavior(.paging)` draws the same
yellow "unsupported view" box. `TabView` with `.tabViewStyle(.page)` does not
compile on macOS ("'page' is unavailable in macOS"). A gesture handler cannot
run in the stored island view. Paging is only through `Button(intent:)`: the
icon tabs (`RafuShowPage0Intent` ... `RafuShowPage4Intent`).

**10. Buttons work only with three conditions.** `Button(intent:)` with a
`LiveActivityIntent` changed the activity's page when all of these were true:

- a. The app and the appex contain `Contents/Resources/Metadata.appintents`.
  Without it chronod logs "There is no metadata" for the action. SwiftPM does
  not make this file. It was made by Xcode's
  `appintentsmetadataprocessor` (it is in the Xcode toolchain, not in the
  Command Line Tools) from Swift constant-value output:
  `swiftc -wmo -emit-const-values-path <m>.swiftconstvalues -Xfrontend
  -const-gather-protocols-file -Xfrontend protocols.json`, then
  `appintentsmetadataprocessor --output <dir> --toolchain-dir <xctoolchain>
  --module-name <m> --sdk-root <sdk> --xcode-version <build> --platform-family
  macOS --deployment-target <v> --target-triple <triple> --source-file-list
  <list> --swift-const-vals-list <list> --binary-file <binary> --force`.
- b. The app and the appex are signed with a Team ID (Developer ID worked,
  also with the Hardened Runtime, `--options runtime`; Allow was answered).
  With ad-hoc signing, linkd logs "Unable to get teamId", the app logs "Error
  registering app with AppIntents framework", linkd waits for the app to
  connect, and `perform` never runs.
- c. The intent has no `@Parameter`. An `Int` parameter arrived empty
  ("Prepared step to Int(nil)") and `perform` did not run. One parameterless
  intent per action worked.

**11. The app process runs the intent.** The policy log says "Choosing
`<app bundle id>` because `<Intent>` conforms to the `LiveActivityStartingIntent`
protocol". linkd launches the app in the background if it is not running.
`perform` sees `Activity<T>.activities` and `update` works from there.

**12. Use a single writer for the activity state.** The spike's own update loop
read and wrote the content state at the same time as the intent, and one page
change was lost.

### Shipped feature: rules found while building it (merged on `main`, 2026-12-15)

**13. Start only while Rafu is the front app.** `Activity.request` from an app
that is not frontmost (`open -g`, another app in front) fails with
`ActivityAuthorizationError.visibility`. Updates to an activity that already
runs work from the background. So the controller keeps one quiet activity
(scene `idle`, mascot face only; `RafuActivityPolicy.keepsAliveWhenIdle`) while
the master switch and at least one state are on, starts only while Rafu is
front (switch turned on, launch with Rafu in front, "Start Again"), and after a
`visibility` failure retries once on the next
`NSApplication.didBecomeActiveNotification`, not in a loop. If the retry also
fails, the Settings text says to use "Start Again". The status bar button and
the app menu item ("Start Live Activity Again",
`LiveActivityStartAgainItem.swift`) use the same rule: they show or are enabled
only when the activity ended or macOS did not accept it.

**14. A stale LaunchServices registration hides the extension (2026-12-15).**
The staged Developer ID Rafu Lightning started its activity (Settings said
"Active") but nothing showed. `chronod` logged "Ignoring restricted or unknown
extension dev.vatsalsaglani.rafu.lightning.widgets". Cause: LaunchServices
still held a registration for a second Rafu Lightning copy with the same bundle
id, in the `dist/` folder of a deleted worktree. Fix:

```bash
lsregister -u "<stale app path>"
lsregister -f -R "dist/Rafu Lightning.app"
pluginkit -a "<...>/RafuWidgets.appex"
```

After that the first `getAllDescriptors` call timed out (chronod watchdog,
`CHSErrorDomain` 1001, 10 s) on the cold first launch; the retry 3 s later
succeeded and the renderer then subscribed. Diagnose with the commands in
"Verification". Rule: worktree builds leave LaunchServices records, so
unregister a worktree's `dist` app (`lsregister -u`) before deleting the
worktree. `build_and_run.sh` now does this itself: its `register_app` step runs
before each launch (`open_app`). It first unregisters (`lsregister -u`) every
LaunchServices record of a same-named app copy whose bundle no longer exists,
then runs `lsregister -f -R` on the staged app and `pluginkit -a` on the
extension. `lsregister` is at
`/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister`.
A copy that still exists, for example a live worktree's `dist/` app, is not
unregistered by the step.

**14a. An old extension process draws the old view.** The system keeps the
widget extension process (`RafuWidgets.appex/.../RafuWidgets`) alive across
app launches. After a rebuild the island still drew the old view (old reset
text and old page controls, 2026-12-16): two extension processes from the
evening before had the old binary in memory. Stopping them by pid made the
system start the new binary. `register_app` now ends with
`stop_old_widget_extension`, which stops only processes whose executable is
exactly this copy's extension path. Check: `ps -axo pid,lstart,command | grep
RafuWidgets.appex` shows a start time after the build.

**15. The gate and the weak load.** The gate is
`#if canImport(ActivityKit, _version: 313.3) && !RAFU_NO_LIVE_ACTIVITY`, with
`@available(macOS 27.3, *)` on every use. The `_version` spelling is not a
documented stable one, so `RAFU_REQUIRE_LIVE_ACTIVITY=1` makes
`build_and_run.sh` fail when the feature is lost. With every use behind an
availability guard the linker makes ActivityKit a weak load automatically
(`LC_LOAD_WEAK_DYLIB`); `build_and_run.sh` fails on a strong load always. The
SwiftPM default build system ignores `SDKROOT` and `--sdk`, so the selected
Xcode decides which SDK a build sees.

**16. `Activity` is not `Sendable` in the 27.3 SDK.** The only file that calls
ActivityKit in the app (`ActivityKitBackend.swift`) uses
`@preconcurrency import ActivityKit` and keeps the activity on the main actor.
The controller detaches the activity first and then ends it, so no update goes
to an ending activity. Quit waits for an end already in progress inside the same
1 s limit.

**17. The metadata step.** `swiftc -c` with `-emit-const-values-path` and
`-Xfrontend -const-gather-protocols-file` is needed; `-emit-module` writes no
const values. Each intents file must be self-contained (the step compiles it
alone); the app file is compiled with `-default-isolation MainActor`. The
`appintentsmetadataprocessor` output is the same without `--binary-file`, so the
script does not pass it. The script compares the action lists of the app and the
extension metadata and fails on a difference.

**18. One parameterless intent type for each action and slot.** An `@Parameter`
arrives `nil` on macOS (item 10c), so there are 17 types: 3 answers (Allow,
Allow for session, Deny) x 3 slots, 3 meeting actions and 5 page tabs
(`RafuShowPage0Intent` ... `RafuShowPage4Intent`: Rings, then one Focus page
for each of at most 4 agents; `RafuActivityIntentAction`). All are
`isDiscoverable = false`. The page tabs replaced the earlier Previous / Next
chevrons on 2026-12-16: the user wanted one click to a page.

**18a. Reset time without seconds.** `Text(timerInterval:countsDown:)` shows
hours, minutes and seconds (a weekly reset showed `129:11:25`). The island uses
`Text(.currentDate, format: SystemFormatStyle.DateOffset(to: reset,
allowedFields: [.day, .hour, .minute], maxFieldCount: 2, sign: .never))`,
which the system updates live: "5 days, 9 hours", "4 hours, 12 minutes",
"45 minutes" (checked with `format(_:)` on the 27.3 SDK). It has no narrow
width ("5d 9h"); a narrow text computed by the app would go stale between
updates (the keep-alive is 15 minutes).

**19. Art is PNG.** An SVG drawn through `NSImage` is a grey placeholder in
WidgetKit. `script/rasterize_widget_art.swift` draws 96 px PNG files at build
time (mascot stills and the icon seam in colour, four agent marks as white
template images) into `RafuWidgets.appex/Contents/Resources`; the view draws
them as `CGImage`. Since 2026-12-27 the mascot is the ball of yarn: four
committed 96 x 96 px pictures in the Indigo colours
(`Resources/Mascot/Stills/`), which `build_and_run.sh` copies, because the
extension cannot use the app's renderer. `RafuActivityArt.mascotChoices` tries
the yarn picture and then the PNG from the SVG; with Increase Contrast it uses
only the latter. The extension now has 13 art files (before: 9).
`LiveActivityYarnStillTests` compares the committed pictures with the app's
renderer. Not yet seen in a real Live Activity.

**20. Request safety rules.** The island answers only through
`AgentRequestStore.choose`.
- Slot rule: 3 slots; an answer acts only when its slot is the slot of the
  request shown now, requests are on, and 0.5 s passed since that request became
  shown. A request that reuses a slot within 5 s of an earlier one gets no
  answer button ("Open Rafu" only).
- Whole-request rule: Allow shows only when the line is the whole request (one
  line, nothing removed, not cut) and `displayWidth` is at most 120 cells. Latin
  (below U+0370) and general punctuation count 1; every other character counts
  2; each extra scalar in a character adds 1. The summary has no line limit in
  the view, so the island grows with it.
- Grok Build has no Deny (its dialog has no decline), so its card shows Allow
  and "Open Rafu".
- "Open Rafu" opens `<scheme>://requests` (strict parser, as `isUsageLink`
  has), which shows Up next.
- Question sets (`.userInput` with at least one question, from Claude Code,
  Codex and Grok Build) use the kind `.questions`: one line "header · text" of
  the first question, cut by `oneLine(_:cells:)` at 120 cells, only with "Show
  the request text" on; the count (`questionCount`, key `qn`) always; an
  "Answer" pill with the same link as "Open Rafu". No answer intent acts on it.
- Accepted limit: the island cannot show a command's working folder (no path
  goes to macOS), so Allow on the island is for the command text without its
  folder. Up next still shows it.
- The setting "Show the request text" (default on): off gives
  "<agent> asks to run a command" and no Allow.

**21. Measured layout in the shipped views.** Expanded center and bottom
regions only; content width about 360 to 386 pt; the island grows in height with
content; no `ScrollView`; banner 260 x 60 pt.

**22. Xcode 27.3 needs the Metal Toolchain component.** Otherwise SwiftTerm's
`Shaders.metal` fails with the default build system. See
[`build-and-run.md`](build-and-run.md).

**23. Release path.** The hosted `macos-26` image has Xcode 26.x and the
`xcode-27` image has SDKs 27.0 to 27.2 (checked 2026-12-15). Releases are built
on the Mac with `script/release_local.sh`; `release.yml` stops early below SDK
27.3; CI is unchanged (the feature is compiled out). Runbook:
[`app-self-update-and-release-pipeline.md`](app-self-update-and-release-pipeline.md).

**24. Evidence for the merged build.** On `main` at `e5a26485`: `swift build`;
`swift build -Xswiftc -DRAFU_NO_LIVE_ACTIVITY` (feature out); the parallel suite
and the serial (`--no-parallel`) suite, each 5,489 tests in 491 suites;
`./script/build_and_run.sh --verify`; and a Developer ID plus Hardened Runtime
staged Rafu Lightning built with `RAFU_REQUIRE_LIVE_ACTIVITY=1` (it carries a
Team ID). The device checks of the merged app are pending; item 14 records
what was observed on the device on 2026-12-15.

## Why it matters

- The decision record about Usage surfaces on Dynamic Island Macs (ADR 0037)
  built Rafu's own island surfaces because no public API existed on 27.2. From
  27.3 the system island itself can show Rafu content, and the system handles
  hover, touch and placement.
- Rafu Lightning builds are ad-hoc signed. In them a Live Activity displays,
  but its buttons do not work (item 10b), so the app shows no button there
  (`showsControls` needs a Team ID and `Metadata.appintents`). Only Developer ID
  builds can show working buttons. A local check of buttons needs a Developer ID
  signature (`RAFU_SIGN_IDENTITY`).
- The release build needs a 27.3 SDK and an App Intents metadata step that
  SwiftPM does not run; a hosted image cannot do it yet (item 23).
- An activity that is "Active" in Settings can still show nothing: check
  LaunchServices and chronod first (item 14).

## Reproduction or evidence

- Spike sources (scratch, not in the repository): `Attributes.swift`
  (`ActivityAttributes` with `percent`, `label`, `page`), `main.swift`
  (request, 2 s update loop, end at quit, end stale at launch), `Widget.swift`
  (`ActivityConfiguration` + `DynamicIsland`, size labels), `Intent.swift`
  (`NextPageIntent`, `PrevPageIntent`).
- Log evidence: `liveactivitiesd` "App does not exist" (item 5);
  crash reports `LASpikeWidget-*.ips` with `_EXRunningExtension._shared`
  (item 4); chronod "There is no metadata" (item 10a); linkd "Unable to get
  teamId" (item 10b); app log "INTENT perform … proc=LASpike activities=1"
  (item 11).

## Not verified

- The presentation on a Mac without a system Dynamic Island (Apple says the
  menu bar).
- The maximum expanded height; island growth for a 3 or 4 line request
  summary; several activities at once (Rafu and Rafu Lightning together);
  behavior across sleep and wake, relaunch and long run times; how long macOS
  keeps an activity; activity duration limits.
- Whether an alert (`AlertConfiguration`, asked with the default sound) expands
  the island or plays a sound.
- VoiceOver in the island.
- The `<scheme>://requests` link from the island on the device.
- Each state, the Settings reorder and a real Claude Code, Codex and Grok Build
  request answered from the island, in the merged app.
- A Developer ID build that is also notarized and installed from the disk
  image (the spike was signed with Developer ID but not notarized).
- Whether `appintentsmetadataprocessor` is on a hosted CI runner's Xcode
  (moot until a hosted image has the 27.3 SDK).

## Verification

```bash
# Why an "Active" activity shows nothing (item 14)
/usr/bin/log show --last 10m --predicate 'process == "chronod" AND eventMessage CONTAINS[c] "lightning"'
lsregister -dump | grep "path:.*Rafu Lightning.app"   # more than one path = stale record
# Fix: lsregister -u "<stale app path>"; lsregister -f -R "dist/Rafu Lightning.app";
#      pluginkit -a "<...>/RafuWidgets.appex"
# The feature-out build, and a build that must contain the feature
swift build -Xswiftc -DRAFU_NO_LIVE_ACTIVITY
RAFU_SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" RAFU_REQUIRE_LIVE_ACTIVITY=1 ./script/build_and_run.sh --verify
```

```bash
# SDK availability
S=/Library/Developer/CommandLineTools/SDKs/MacOSX27.3.sdk
grep -n "macOS 27.3" $(find $S/System/Library/Frameworks/ActivityKit.framework -name arm64e-apple-macos.swiftinterface) | head
# Activity daemon reasons
log show --last 5m --predicate 'process == "liveactivitiesd"' | grep -iE "target|exist"
# Intent execution
log show --last 5m --predicate 'process == "chronod" AND category == "interactions"'
log show --last 5m --predicate 'process == "linkd"' | grep -i teamId
```

## Related code, ADRs, and phases

- `Sources/RafuWidgets/`, `Sources/RafuWidgetShared/`, `Package.swift`
  (`RafuWidgets` linker flags), `script/build_and_run.sh` (appex assembly, art,
  metadata step), `script/rasterize_widget_art.swift`,
  `script/release_local.sh`, `Sources/RafuApp/LiveActivity/`
  (`RafuLiveActivityController`, `RafuActivityPolicy`, `ActivityKitBackend`,
  `Feeds/LiveActivityRequestFeed.swift`), `Sources/RafuApp/App/UsageDeepLink.swift`.
- The decision record about Rafu in the system Dynamic Island as a Live
  Activity (ADR 0061), which amends the decision record about Usage surfaces on
  Dynamic Island Macs (ADR 0037), the decision record about WidgetKit extension
  packaging (ADR 0039) and the decision record about app updates with Sparkle
  and signed releases (ADR 0058).
- Phase: [`usage-widgets.md`](../plans/phases/usage-widgets.md) (work log
  2026-12-15).
- [`dynamic-island-macs.md`](dynamic-island-macs.md),
  [`usage-widgets-catalog.md`](usage-widgets-catalog.md),
  [`build-and-run.md`](build-and-run.md),
  [`app-self-update-and-release-pipeline.md`](app-self-update-and-release-pipeline.md).
