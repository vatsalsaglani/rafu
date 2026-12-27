# 0061. Rafu in the system Dynamic Island as a Live Activity (macOS 27.3)

- Status: Accepted (user decisions, 2026-12-15). Built on `main` (head `e5a26485`). Build, the build with the
  feature compiled out, both test modes, `build_and_run.sh --verify` and a Developer ID staged Rafu Lightning passed.
  Device checks of the merged app are pending (see "Not verified").
- Amends:
  - the decision record about usage surfaces on Macs with a system Dynamic Island
    ([ADR 0037](0037-dynamic-island-macs.md)): decision 8 "Live Activities deferred" and its revisit trigger;
  - the decision record about WidgetKit extension packaging and its data path
    ([ADR 0039](0039-widgetkit-extension-packaging.md)): the "Foundation only" rule for shared code, the bundle
    keys and the bundle resources;
  - the decision record about app updates with Sparkle and signed releases
    ([ADR 0058](0058-app-updates-with-sparkle-and-signed-releases.md)): where a release is built, for a
    limited time.
- Related: the decision record about answering agent requests from the Up next row
  ([ADR 0042](0042-answer-agent-requests-from-up-next.md)); the decision record about the meeting agent probe
  and the automatic summary ([ADR 0049](0049-meeting-agent-probe-and-automatic-summary.md)); the decision record
  about Grok Build receiving Ensemble messages ([ADR 0060](0060-grok-build-receives-ensemble-messages.md)).
- Reference: [`../references/macos-live-activities.md`](../references/macos-live-activities.md),
  [`../references/dynamic-island-macs.md`](../references/dynamic-island-macs.md).
- Phase: [`../plans/phases/usage-widgets.md`](../plans/phases/usage-widgets.md) (work log 2026-12-15).

## Context

The decision record about Dynamic Island Macs deferred Live Activities until macOS 27.3 was released and
ActivityKit was available on macOS in the SDK. Both are true. The macOS 27.3 SDK (Xcode 27.3) makes `Activity`,
`ActivityConfiguration`, `DynamicIsland`, `AlertConfiguration` and `LiveActivityIntent` available from macOS 27.3.

A hand-built spike on the user's Mac (Mac17,13, macOS 27.3) showed:

- An app outside the sandbox can start, update and end a Live Activity with ad-hoc signing. It needs a WidgetKit
  extension with an `ActivityConfiguration`, the key `NSSupportsLiveActivities`, and a place in an Applications
  folder.
- The expanded island gives usable space in the center and bottom regions only (content width at most about
  386 pt). `ScrollView` does not work. The banner is 260 x 60 pt.
- Buttons work only with `Metadata.appintents` in the bundle, a Team ID in the signature, and an intent with no
  parameter. The system runs the intent in the app process.
- An SVG drawn through `NSImage` shows as a grey placeholder. A PNG drawn as a `CGImage` shows correctly.
- An activity from a killed process stays on screen. Two writers of the state lost one change.

Device checks with the spike on 2026-12-15 settled three open points: a start from the repository `dist/` folder
works (only a `/private/tmp` folder failed); `Activity.request` fails with the error `visibility` when the app is
not the front app, while updates from the background work; and buttons work with a Developer ID signature plus the
Hardened Runtime.

Rafu is a SwiftPM package and a script assembles the bundle. No hosted GitHub image has the macOS 27.3 SDK
(`macos-26` has Xcode 26.x; the `xcode-27` image has SDKs 27.0 to 27.2, checked 2026-12-15), and in an older SDK the
ActivityKit symbols do not compile for macOS.

The user decided (2026-12-15): one Live Activity shows four states (agent request, meeting recording, agent
activity, usage) and a quiet idle face; the user turns each state on or off and orders them in Settings (default all
on; order: request, meeting, agents, usage); requests are answered through the existing path; the master switch is
off by default; no restart after a dismissal; Rafu's own pill does not change; Rafu Lightning shows the island
without buttons; releases are built on the user's Mac until a hosted image has the 27.3 SDK; alerts and the
attention HUD both stay in the first version.

## Options

Scope:
1. Usage only. Not chosen (the user wants all four states).
2. **Four states in one activity, one shown at a time.** Chosen.
3. One activity for each state. Rejected: several activities at once are not verified, and the island shows
   one at a time.

Which state shows:
1. A fixed order. Not chosen.
2. **The user's ordered list with a switch for each state; a pure resolver selects the first state that is on
   and has content.** Chosen.

Data path:
1. **The app pushes one small content state.** Chosen.
2. The view reads the widget snapshot file. Rejected: the system draws from the content state only.

Request answers with no intent parameter:
1. One "Allow" intent that answers the oldest request. Rejected: a tap can answer a request that the user did
   not see.
2. **One intent type for each answer and slot (3 answers x 3 slots), bound to a slot number in the state, plus a
   0.5 s guard and a 5 s slot-reuse block.** Chosen.

Request text:
1. No text (agent name only), no Allow. Offered as a setting.
2. **One bounded line; Allow only when that line is the whole request and fits the width rule.** Chosen as the
   default.
3. Full text. Rejected: no scroll view, and more text leaves Rafu's memory.

Old SDK:
1. **A compile-time gate removes the code.** Chosen.
2. Raise the SDK for every build. Rejected: CI cannot build.

Release:
1. Wait for a hosted image. Rejected by the user.
2. **Build, sign, notarize and upload from the user's Mac with a script that copies the workflow.** Chosen,
   until a hosted image has the 27.3 SDK.

Buttons with ad-hoc signing:
1. **The app tells the view whether buttons can work; with no Team ID no button shows.** Chosen.
2. Sign Rafu Lightning with the Developer ID identity. Only for a local test.

## Decision

1. **Surface.** Rafu shows one Live Activity. This replaces decision 8 of the Dynamic Island decision record.
   Decisions 1 to 7 of that record stay. Rafu's pill, menu bar item, Up next, approval peek and attention HUD do
   not change.
2. **States and order.** The states are agent request, meeting recording, agent activity and usage. A small
   `Codable` setting (`liveActivity.scenes` in `UserDefaults`; no credential) holds the order and which states
   are off. Default: that order, all on. The pure `RafuActivitySceneResolver` returns the first state that is
   on and has content. A state that is off never shows. All four off ends the activity. Usage can be off while
   other states are on.
3. **Quiet idle face.** macOS refuses to start an activity while Rafu is not the front app, so while the master
   switch is on and at least one state is on, Rafu keeps one quiet activity (the mascot face only, scene `idle`)
   when no state has content. It ends only when the master switch goes off, all four states go off, Rafu quits,
   or macOS or the user ends it. A start happens only while Rafu is the front app: when the switch goes on, at
   launch when Rafu is in front, and after "Start Again". A start that fails with `visibility` is tried once more
   on the next `didBecomeActive`, not in a loop.
4. **User control.** Master switch "Show Rafu in the Dynamic Island", default off, in Settings > Notch. The
   list of states is a native list with a switch in each row, drag to reorder, and Move Up and Move Down
   buttons and accessibility actions. On macOS before 27.3 the section is disabled and says "Needs macOS 27.3
   or later." When macOS ends the activity or the user dismisses it, Rafu does not start it again in that app
   session; Settings shows the status and has "Start Again". The status bar of each window and the app menu
   also offer it, only while there is something to start again. At each launch Rafu first ends every activity of
   its type.
5. **Code location.** Pure state, settings, resolver and presentation rules are in `RafuWidgetShared`
   (Foundation only) with one gated file for `RafuActivityAttributes`. The `ActivityConfiguration` and its
   views are in `RafuWidgets`. The controller, the feeds and the app intents are in `RafuApp`.
6. **Single writer.** One `@MainActor` controller owns the state and never reads it back from ActivityKit.
   Feeds, intents and settings go through it in order. Equal states are not sent. Usage-only changes are sent
   at most one time in 30 s. At quit the controller detaches the activity and then ends it (no update goes to an
   ending activity), and waits for an end already in progress, inside one 1 s limit.
7. **Content state.** It holds: usage percentages and reset times, agent names, terminal titles (40
   characters), fixed state words, dates, and, when the setting "Show the request text" is on, one line of a
   request (120 characters) or of the first question of a question set (header and text, 120 cells; amended
   2026-12-16), the number of questions, and the user's name beside the mascot when it is set (at most 2
   characters; amended 2026-12-16, see decision 12). It never holds an email, handle, path, token, key, document text,
   diff, plan text, any other question text, agent message text, meeting title or transcript text. This changes one older rule:
   request text was in memory only; now one bounded line can be held by macOS while the request shows.
8. **Requests.** The island answers through `AgentRequestStore.choose` only; Claude Code, Codex and Grok Build
   keep their channels behind it. Answers on the island: Deny, Allow, and Allow for session when the request
   offers it. Allow shows only when the shown line is the whole request: one line, nothing removed, not cut, and
   at most 120 cells wide, where a wide character (CJK, emoji, other scripts) counts as 2 cells. The setting
   "Show the request text" (default on) off shows "<agent> asks to run a command" and no Allow. Plans, notices,
   terminal-only requests and "remember" answers stay in Rafu ("Open Rafu"). A question set (Claude Code,
   Codex or Grok Build) shows "Answer questions" ("Answer a question" for one), the first question as one line
   while "Show the request text" is on, "3 questions", and a quiet "Answer" pill that opens Up next; the island
   never answers a question (amended 2026-12-16 at the user's request). Grok Build has no
   Deny on any surface (its dialog has no decline), so its card shows Allow and "Open Rafu". Each shown request
   has a slot number (3 slots). An answer intent acts only when its slot is the slot of the request that shows
   now, the request state is on, and 0.5 s passed since that request became the shown one. A request that
   reuses a slot within 5 s of an earlier request gets no answer button ("Open Rafu" only). "Open Rafu" opens
   the link `<scheme>://requests` (a strict parser, as the usage link has), which brings Rafu forward and shows
   Up next. When the user turns requests off, a pending request leaves the island and stays answerable in the Up
   next row and the approval peek. Each answer is one explicit user action.
9. **Accepted limit: no working folder.** The island has no path field (no path goes to macOS), so Allow on the
   island is for the command text without its working folder. Up next still shows the folder.
10. **Meeting.** Status only: recording or paused, and the time. Pause, Resume and Stop call the existing
    recorder through `MeetingsStatusActions`. No intent starts a recording. No meeting title shows.
    "Meeting summary ready" is an alert with no title. Stop leads to the same processing and automatic summary as
    Stop in the app; this decision adds no run.
11. **Agent activity.** At most 4 rows for agents in Rafu terminals: agent, terminal title, a fixed word
    (Working, Waiting or Done) and a time. "<agent> finished" is an alert. Agents outside Rafu are not shown in
    the first version.
12. **Look.** Compact: the mascot face for the state and "રફૂ" on the left; on the right four mini bars (one for
    each agent's session window, agent ink, red with a cap mark at 95 or more). Minimal: the mascot face.
    Expanded usage: ring pairs with the agent mark, and Focus pages behind icon tabs (a rings icon, then each agent's mark; amended 2026-12-16, was quiet chevrons). Buttons are quiet
    grey text; a white pill only for Allow and Stop. Art is PNG, made from the vendored SVG files at build time.
    Amended 2026-12-16 at the user's request: the name beside the mascot (compact view and expanded footer) is a
    setting, "Name beside the mascot" in Settings > Notch > Live Activity. Default Off: the mascot only, no name.
    On: one script preset ("Rafu" in Gujarati રફૂ, Hindi रफ़ू, Bengali, Gurmukhi, Telugu, Kannada, Malayalam,
    Odia, Sinhala, Japanese ラフ, Korean 라푸; each at most 2 characters, no Latin preset) or Custom, at most 2
    characters (grapheme clusters, at most 16 Unicode scalars, control and format characters removed). The name
    goes in the content state as the optional field `wordmark` (no name: the key is absent; an old state decodes
    with no name). Was: "રફૂ" always.
    Amended 2026-12-27 at the user's request: the mascot faces are committed pictures of the ball of yarn
    (`Resources/Mascot/Stills/`, in the Indigo colours in every theme). The pictures made from the SVG files are
    the fallback when a yarn picture is missing, and the form for Increase Contrast.
13. **Buttons and signing.** The app sets `showsControls` only when its signature has a Team ID and the bundle
    has `Metadata.appintents`. With it off, no button shows. Rafu Lightning is ad-hoc signed and is display
    only. Each intent type is declared in the app and in the extension with the same name; the system runs the
    app copy. The 14 intent types take no input (an `@Parameter` arrives empty on macOS) and are not
    discoverable in Shortcuts. The build script makes the metadata with Xcode's `appintentsmetadataprocessor`
    and fails when the two metadata files differ.
14. **Build.** Every ActivityKit use is inside `#if canImport(ActivityKit, _version: 313.3)` (plus the manual
    off flag `RAFU_NO_LIVE_ACTIVITY`) and `@available(macOS 27.3, *)`. The package minimum stays macOS 15.
    ActivityKit is a weak load. Both plists get `NSSupportsLiveActivities`. No entitlement is added. CI stays on
    its image and builds without the feature.
15. **Release (limited time).** Until a hosted image has the macOS 27.3 SDK, a release is built on the user's
    Mac with `script/release_local.sh`: Developer ID signature, notarized and stapled app and disk image,
    appcast, and an upload that the user starts with `--publish`. A release build with
    `RAFU_REQUIRE_LIVE_ACTIVITY=1` fails below the 27.3 SDK. The release workflow fails early with a clear text
    while its SDK is older. The `CHANGELOG.md` section of the version, which is the text of the GitHub release
    and of the Sparkle update, must state "The Dynamic Island / Live Activity feature needs macOS 27.3 or
    later." The build number is the highest published `sparkle:version` plus 1; a later return to the workflow
    must start above it.
16. **Processes.** This decision starts no process. The system can start Rafu in the background to run an
    intent when a stale activity is still on screen after a crash; the stores are then empty and the intent
    does nothing.

## Consequences

- A user on macOS 27.3 can see and answer an agent request, control a recording, see agent progress and see
  usage in the system island.
- Request text and terminal titles can be held by macOS outside Rafu, and can show on the lock screen (not
  verified on a Mac). The user can turn the request text off, and each state off.
- An answer from the island has fewer choices than Up next. A long or wide command cannot be allowed from the
  island, and no command shows its working folder there.
- macOS before 27.3 does not change. A build with an older SDK has no Live Activity code.
- CI does not compile or test the gated code. An error there shows only on the user's Mac. The pure rules are
  tested in CI.
- Releases depend on one Mac and on secrets on its disk for a limited time. Build numbers come from the
  appcast, and the later return to the workflow must continue above them.
- The release SDK moves from the SDK of the hosted image (Xcode 26.x) to 27.3, which changes "linked on or after"
  behaviour for the whole app.
- The build script depends on a tool that ships only with Xcode (`appintentsmetadataprocessor`). Xcode 27.3 also
  needs the Metal Toolchain component to build SwiftTerm's shader file with the default build system.
- `canImport` with the `_version` label is not a documented stable spelling; the release check finds a silent
  loss of the feature.
- 14 intent types exist two times. The script compares the two metadata files.
- Alerts can repeat what the attention HUD shows.

## Not verified

- Whether an alert expands the island, or plays a sound (the alert asks for the default sound).
- A Mac without a system island (Apple says the menu bar).
- How long macOS keeps an activity; sleep and wake; relaunch behaviour over hours.
- VoiceOver in the island.
- Island growth for a 3 or 4 line request summary.
- The requests link (`<scheme>://requests`) from the island on the device.
- Rafu and Rafu Lightning activities at the same time.
- The merged app on the device (each state, reorder, a real Claude Code, Codex and Grok Build request answered).

## Revisit trigger

- A hosted image gets the macOS 27.3 SDK: move the release to the workflow again and remove the local path.
- Apple lets an intent carry a parameter on macOS: replace the slot types with one intent and a request key.
- The device shows how long macOS keeps an activity: revisit the "no restart" rule and the default of the switch.
- Apple lets an ad-hoc signed app run a Live Activity intent, or SwiftPM can make App Intents metadata: revisit
  decision 13.
- The minimum Xcode for every build has the 27.3 SDK: remove the gate.
- Apple lets an activity start while the app is not the front app: revisit the quiet idle face (decision 3).
- The device shows that an alert does not help next to the attention HUD: drop one of them.

## Amendment text added to the older records

- Dynamic Island decision record (0037): "Amendment 2026-12-15: Live Activity".
- WidgetKit packaging decision record (0039): "Amendment 2026-12-15: Live Activity".
- Sparkle and signed releases decision record (0058): "Amendment 2026-12-15: local release for a limited time".
