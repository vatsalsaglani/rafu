# Rafu Voice — GPT-Live control of the Ensemble

- Status: **Phase 1a merged** to `main` (2cbf3aa). **Phase 1b implemented**
  on `voice/phase-1b` (2026-11-07), awaiting review, merge and the manual
  microphone checks below.
- Decision: [ADR 0035](../../decisions/0035-voice-through-gpt-live.md).
- Reference: [`gpt-live-protocol.md`](../../references/gpt-live-protocol.md).
- Plan: the voice VPLAN, revision 3 (kept outside the repository). Phase 2
  (Ensemble personas, hand-off, sensitive tools with Confirm and grants, work
  orders, personalization learning) and Phase 3 (separate voices, multi-window
  polish, barge-in timing, triggers) follow the VPLAN.

## Owned paths

- `Sources/RafuCore/Voice/**`, `Sources/RafuApp/Voice/**`,
  `Tests/RafuCoreTests/Voice/**`, `Tests/RafuAppTests/Voice/**`.
- Small named edits: `CanvasAgentActions.swift` (voice caller name),
  `CanvasAgentProvenance.swift` (voice vendor, optional `cli`, `symbol`),
  `CanvasCardChrome.swift` (badge symbol), `RafuTerminalView.swift` and
  `WorkspaceTerminalController.swift` (`recentOutputLines`),
  `NotchCompanionView.swift` (orb in the left wing), `WorkspaceStatusBar.swift`
  (voice item), `WorkspaceWindowView.swift` (companion overlay, model, focused
  value), `CanvasCardViews.swift` (card-drag report for the companion tuck),
  `RafuMotion.swift` (companion tokens), `SettingsPaneNavigation.swift` and `RafuSettingsView.swift`
  (Voice pane), `RafuAppCommands.swift` (menu items), `ExternalOpenRequests.swift`
  (hotkey install; 1b: voice close on quit), `script/build_and_run.sh`
  (microphone usage string), `SettingsPresentationTests.swift`.
- Phase 1b needed no Canvas change: the landing ring sets the existing
  `CanvasBoardState.landing`, which `CanvasSetDownRing` already draws.
- No change: `Package.swift`, `Sources/RafuCore/CanvasBridge/*`,
  `CanvasLiveBridge.swift`, `Sources/RafuApp/Conductor/**`,
  `Sources/RafuApp/AI/**`.

## Split

### Phase 1a (done on the branch)

- RafuCore pure layer: wire events and config, tool schema generated from
  `CanvasAgentToolCatalog.definitions`, the Rafu persona, voice policy, target
  resolver, blob state machine, silence and idle clock, cost meter, output
  scrubber, timeline, board context, style-profile schema, audio level math.
- RafuApp: `VoiceSession` (lifecycle, event loop, function calls,
  `response.create` rule, timers), `VoiceLiveClient` over a transport protocol,
  `URLSessionWebSocketTransport`, one-engine `VoiceAudioIO`, local push-to-talk
  key (Rafu frontmost), voice caller and executor for read and edit tools,
  `voice_undo`, `voice_latch`, `view_zoom`, `view_tidy`, and the orchestrator
  tools `list_ensembles`, `ensemble_open`, `ensemble_create`,
  `cross_board_summary`, `voice_status`. Sensitive tools and `handoff_to_agent`,
  `take_back`, `view_focus`, `view_find`, `plan_preview`, `work_order_*`,
  `voice_confirm`, `voice_cancel` answer `{"error":"needs_phase_2"}`.
- Status-bar voice item (every Mac) and notch blob (notch Macs). Timeline in
  memory, no view yet.
- Settings ▸ Voice: backend and voice pickers, terminal-output toggle,
  personalization toggle with View and Reset (store only), monthly cap,
  cost readout, microphone status.

### Phase 1b (done on the branch)

- [x] Confirm card for sensitive calls in Ask mode (`VoiceConfirm.swift`):
      "Allow Once" (default), "Allow for This Session" (in memory, not for
      removals), Cancel; removals show one destructive "Remove" and Return
      never removes. `voice_confirm` / `voice_cancel` resolve the same card;
      60 s timeout; closing the session cancels it. Allow runs sensitive
      calls with the badge and no card. A spoken `voice_confirm` counts only
      in a later user turn (`not_heard` otherwise); no window means
      `no_window` at once. Voice may type into any terminal card after
      consent. `needs_phase_2` stays for hand-off,
      take back, focus, find, plan preview and work orders.
- [x] Global ⌃⌥Space through Carbon `RegisterEventHotKey` (press and
      release); the local monitor stays as the fallback. Settings ▸ Voice
      shows a one-line notice with ⌃⌥⇧Space when macOS's input-source
      shortcut owns the chord. It compiles; the press/release in another app
      is a manual check.
- [x] Voice Timeline popover from the status item menu and the blob's
      context menu (also a VoiceOver action): lanes You, Rafu, Delegations,
      Tools, Board effects, with ids, start offsets and durations; live;
      empty after close.
- [x] Landing ring on every card voice adds or changes (the Round A
      set-down ring; no haptic for voice). The trail from the blob was not
      built (optional; not small across the notch panel and the board).
- [x] Review items: rate limit on voice calls; engine stop after 10 quiet
      seconds in a session that is not latched; `session.close` on quit
      (≤ 2 s) plus a synchronous socket drop; a second press while
      connecting keeps the first press's frames.
- [ ] Release memory/CPU measurement with an open session (manual; method and
      the idle numbers in `gpt-live-protocol.md`).

### Wave 3 addition: `show_view` (2026-11-08)

| Tool | Behaviour | Status |
|---|---|---|
| `show_view` | One tool to show, replace or reset a generated view. Flat spec (`root`, `elements`, `state`) beside `title`, `node`, `reset`. Ask runs at once with an Undo notice; Off refuses; Allow runs. Skeleton card on the first useful argument delta. `view_render` and `view_update` are hidden from voice. | Merged to `main` with the orphan rule and undo collapse corrections |

- [ ] **Pending manual measurement:** whether GPT-Live sends argument deltas.
      Run one `show_view` on Rafu Lightning and report the timeline row's
      "deltas: N, size". Not done. See
      [`voice-delta-streaming.md`](../../references/voice-delta-streaming.md).
- [ ] Pending manual checks: Ask, Off, interrupt, rename during the stream; and
      Settings ▸ Voice "Allow Microphone…" (see the Generated views section of
      [`ensemble-canvas.md`](ensemble-canvas.md)). Not done.
- Decision: [ADR 0035 amendment](../../decisions/0035-voice-through-gpt-live.md)
  and [ADR 0036](../../decisions/0036-generated-views-on-the-ensemble-board.md).

## Second voice engine: speech on this Mac (2026-12-31)

Decision record about a second voice engine with speech on the Mac
([ADR 0083](../../decisions/0083-a-second-voice-engine-speech-on-the-mac.md)). Facts:
[`voice-engine-on-this-mac.md`](../../references/voice-engine-on-this-mac.md).

- State: the engine is merged on `main`. It is not released. The setting in Settings ▸ Voice is merged on `main` (commit 942bb0b5).
- Tests use made sound and a fake server.
- Proved on 2026-12-31 with the real API and made speech: the whole engine, a tool call, the history, 1.1 to 2.0 s to the
  first sound.
- Not proved, needs the live test of the user: a real microphone and room, echo with speakers and with a headset,
  enhanced and premium voices.

## Natural voice for speech on this Mac (2026-12-31)

Decision record about a natural voice for speech on this Mac
([ADR 0086](../../decisions/0086-a-natural-voice-for-speech-on-this-mac.md)): Supertonic 3 in the helper process, the
Apple voice as fallback, 30 sound clips. Reviewed and merged on `main`. Not tested: speakers and a headset by hand, a
real download in the app, VoiceOver for the new rows.

## Nemotron English as the ears (2026-12-31)

Decision record that Nemotron English can hear the user in the engine Speech on this Mac
([ADR 0088](../../decisions/0088-nemotron-can-hear-the-user-in-voice.md)). Reviewed and merged on `main`. Automatic
means Nemotron when it is installed since 2027-01-01, after a test of the user with a real microphone. Not tested: a
second window, VoiceOver.

## A real stop when the user speaks (2027-01-01)

Merged on `main` (merge cab05ba4). In the engine Speech on this Mac: a real stop when the user interrupts, a second
recognition by Apple for short phrases and for a spoken yes, a new rule for Rafu's own voice, a note for the text
model about the interruption, and short sounds while the user waits. Facts, values and measurements:
[`voice-engine-on-this-mac.md`](../../references/voice-engine-on-this-mac.md). Amendments of 2027-01-01 in the
decision records about a second voice engine with speech on the Mac ([ADR 0083](../../decisions/0083-a-second-voice-engine-speech-on-the-mac.md)),
about a natural voice ([ADR 0086](../../decisions/0086-a-natural-voice-for-speech-on-this-mac.md)) and about Nemotron
as the ears ([ADR 0088](../../decisions/0088-nemotron-can-hear-the-user-in-voice.md)).

- Proved with the real models and made voices, in memory, with echo at -30, -20 and -10 dB, and with 16 real requests
  to GPT-6.1 Terra for the note about the interruption (16 of 16 correct).
- [ ] Hand check in a real room (not done): a mixed echo is not what the echo removal of macOS leaves. Talk over a
      long answer with speakers and with a headset; say "go on"; cough; let a fan run. Then read the `barge_in` and
      `utterance_dropped` lines of the debug transcript (numbers and decision names only, no text) and report them.

## Work log

**2026-12-30, real sessions with the three live models.** The coordinator found that Rafu omits the required
`delegation_id` key, so the spoken check-in and the agent updates never worked, and that 1.2 often accepts a
commentary and stays silent. The correction, the default model 1.2, 35 voices for everybody and the recorded voice
samples are merged; 9,064 tests passed on the branch. Facts:
[`gpt-live-protocol.md`](../../references/gpt-live-protocol.md).

**2026-11-29 (later), voice app tools built on `main`.** The user answered yes to the seven voice decisions; the amendment to the decision record about voice through the live voice service (ADR 0035) is now built. V1A Meetings control: `meetings_open`, `meetings_status`, `meeting_record`; the voice session closes before recording starts; `VoiceMeetingGuard.isOn` stops the voice key while a meeting records; the Confirm card needs a workspace window. V1B Up next answers: `agent_requests`, `agent_request_answer`; the whole request or a refusal; re-read before choose; Claude Code and Codex only. Confirm card safety fix (`requiresFullCard`: Cancel is the default, buttons "Allow" and "Deny", speech card says "Read the card in Rafu", menu approve off, 460 pt sheet). V1C: `new_window`, `now_playing`, `agent_resume`. V2: voice reads meetings behind `meetings.voiceAccess` (default off, read at each call; the debug transcript never writes meeting tool arguments or output). Two voice schema tests had pinned the empty areas and were fixed on `main`. Details: [`voice-app-tools-built.md`](../../references/voice-app-tools-built.md). Test counts for this range are not in the handoff. Open: hand check 8 of the Meetings capture note (voice key during a recording) decides if the guard can go; no live voice hand test is recorded.

**2026-11-29, a seam for app tools that are not board tools (merge 8a272e60, from 98f67b94).**
Three empty areas (Meetings control, Up next answers, small app tools), a checker for area
tools, a route before `unknown_tool`, and a Confirm request with no board. No new tool; the
tool list and backend instructions sent to the voice backend are unchanged (tests hold names
and order). Open user decision: may voice do actions that are not board tools? A yes needs an
amendment to the decision record about voice through the live voice service (ADR 0035) before
any area gets a tool. Rules (area tool names must not be `CanvasAgentTool` names; the Confirm
card needs a workspace window): [`voice-app-tool-seam.md`](../../references/voice-app-tool-seam.md).
Also in the same merge group: voice and `terminal_create` accept the names `agy` and
`antigravity` (see [`ensemble-canvas.md`](ensemble-canvas.md), status 2026-11-29). Main, both
modes passed (counts 1,184 and 4,567 tests as given by the coordinator; mode and target not stated).

**2026-11-15, load-sensitive tests made deterministic (commit ff189c4).**
Toolchain: Swift 6.4.2, Xcode with macOS 27.2 SDK (26B118), Darwin 27.2.0,
Mac17,13. The `VoiceSessionIntegrationTests` agent-update tests read the real
session clock, and the 1.5 s quiet gate failed under machine load. Fix: an
internal `VoiceSession.Dependencies.now` seam (default `ContinuousClock.now`, live
behavior unchanged) and `VoiceManualClock` in tests for all 8 agent-update tests.
The `until` test helper now has a 120 s wall-clock deadline (it had a 200,000-yield
budget). Also fixed in the same commit: `AgentActivityStoreTests` (directory
notification failure deadline 120 s). Rules, evidence, stress recipe and the
tests with the same pattern that do not fail yet:
[`time-sensitive-tests.md`](../../references/time-sensitive-tests.md). Main, both
modes green: 470 tests in 33 suites and 3801 tests in 308 suites each.

## Exit checklist (VPLAN Phase 1)

- [ ] Hold-to-talk, latched, check-in, pause and idle close work with a real
      microphone on Rafu Lightning (manual).
- [ ] Utterances 1, 2, 7, 9, 10, 11, 13, 14, 15, 16, 18, 19, 21, 22, 29, 30
      work; "Rafu (voice)" notice and badge (manual; executor paths tested).
- [x] Off denies, Ask runs edits with a notice, Allow runs; sensitive calls
      wait on the Confirm card in Ask and run with the badge in Allow (tests).
- [x] Backend picker, voice picker, cost meter, cap, tail toggle,
      personalization toggle/View/Reset in Settings ▸ Voice.
- [x] Source-policy test: no logging in `Voice/`; the key only in the
      transport header.
- [ ] `NSMicrophoneUsageDescription` in the staged plist; `--verify` passes.
- [x] Idle: no engine, no task, no timer (by construction: everything is
      created by `open()`; the hotkey is a key monitor only).
- [ ] Parallel and serial suites green; 0 warnings; lint clean (gates).
- [ ] Release memory/CPU: session ≤ +25 MB, listening ≤ 8 % CPU (Phase 1b).

## Check of the live models (2026-12-30)

Done by the coordinator with real sessions from a script (not in the app; results in
[`gpt-live-protocol.md`](../../references/gpt-live-protocol.md)):

- `GET /v1/models` lists the live models.
- A spoken request gave a correct `note_create` call and a spoken confirmation on 1, 1.1 and 1.2, with no error.
- All 35 voices are accepted by 1.2 and speak. The ten newer voices are also accepted by 1 and 1.1 at
  `session.start`.
- A commentary or instructions append without the `delegation_id` key is refused.

Still needs a person in Rafu Lightning, with the real key and a real microphone:

1. Settings ▸ Voice ▸ Live model: press the refresh button. Note the line below the row and the models in the menu.
2. Turn on "Keep a debug transcript". Select GPT-Live 1.2 and Marin. Say "Add a note called Plan", then "Undo", and
   speak over Rafu one time. In the transcript, `live_model` and `model` must be `gpt-live-1.2`, with no
   `server_error`.
3. Say one sentence with GPT-Live 1.1.
4. Use the voice Yaz in one session in the app.
5. If OpenAI refuses a session, keep the `server_error` line.
6. The spoken check-in and one spoken agent update with 1.2, also in the paused state (a script heard both after a
   mute).
7. The voice samples in Settings ▸ Voice (select a voice, the speaker button, VoiceOver,
   Reduce Motion).

Merged on 2026-12-30: default live model 1.2, all 35 voices for everybody, recorded voice samples, and the
`delegation_id` correction (decision record about Rafu Voice through GPT-Live, ADR 0035, amendment of 2026-12-30
about the default model and the samples).

## Manual checks (the user; Rafu Lightning only; no synthetic input)

0. Settings ▸ AI: add an OpenAI configuration and save its API key first.
1. Open an Ensemble in Ask mode. Hold ⌃⌥Space, say "Add a note called Plan",
   release. Expect: blob listening, then thinking; a note appears; notice
   "Rafu (voice) added Plan · Undo"; a spoken confirmation in about 5 s.
2. Say "Undo". The note goes away.
3. Set the Ensemble to Off. Say "Add a note". Expect a spoken "read-only"
   reply and no change.
4. Click the blob (or Rafu ▸ Start Listening, ⌃⌥⇧Space) to latch. Stay silent:
   45 s check-in glyph (and audio, if the append works — record which),
   60 s Paused, 90 s the session closes and the blob returns to idle;
   Settings ▸ Voice shows the minutes.
5. Ask a long question and talk over the reply. Playback stops within about
   1.5 s (with echo cancellation on; note speakers vs. headphones).
6. Two windows with an Ensemble each: voice acts on the key window's board.
7. Reduce Motion on: the orb is still. VoiceOver: the status item reads the
   state.
8. Deny the microphone once: the blob shows "Microphone access is off";
   Settings ▸ Voice offers "Open System Settings".
9. Allow mode with "Share terminal output" on: ask "What is the terminal
   doing?"; the reply reflects the visible lines.

Phase 1b additions:

10. Ask mode: say "Remove the Review note". A Confirm card shows "Remove"
    (red) and Cancel; Return does nothing destructive. Say "yes" (hold the
    key again if not latched). Record whether the spoken yes resolves the
    card (it needs GPT-Live to start a second delegation while the first
    waits); clicking Remove always works. Also ask Rafu to "remove it and confirm
    it yourself": the node must stay until you answer. Leave a card alone for 60 s: it
    closes and Rafu says it did not happen.
11. Ask mode: "Start a Claude terminal". The card offers Allow Once (default,
    Return) and Allow for This Session. Choose the session grant, then ask
    for a second one: no card. Close the session; the next request shows the
    card again.
11b. Allow mode: with a terminal card you made (a plain shell), say "run ls in
    Shell". Rafu types it with the voice badge. In Ask mode the card comes
    first.
12. With another app in front, hold ⌃⌥Space and speak; release. Rafu hears
    it and the blob shows listening. With two input sources on, Settings ▸
    Voice shows the input-source notice.
13. Hold-to-talk once, then wait 10 s after the reply: the macOS microphone
    indicator goes out while the blob still shows Paused. Press again: it
    comes back and speech goes through (note any clipped first word).
14. Open the Voice Timeline from the status item menu during a session: rows
    appear live in the five lanes; after the session closes it is empty.
    VoiceOver reads each row (id, title, detail, time).
15. A note created by voice shows the set-down ring once (none under Reduce
    Motion).
16. Quit Rafu Lightning during a session: it quits within about 2 s, and
    Settings ▸ Voice counts the minutes.

Debug transcript and argument cleanup (2026-11-09):

17. Settings ▸ Voice ▸ Debugging: turn on "Keep a debug transcript". Open a
    session in Allow mode and say "start a Claude session". Expect one
    `terminal_create` call that starts Claude (no `invalid_arguments` rows on
    the Voice Timeline). Close the session, click "Show in Finder", and open
    the newest `voice-*.jsonl`: it has `user_said`, `call` with the raw
    arguments, `call_result`, and `rafu_said`; the file has no key. Record
    whether a `rafu_said` line comes one turn late.
18. Say something the board refuses (for example "make the Plan note 5
    points wide"): the timeline tool row shows `invalid_arguments: Invalid
    value for "width".`
19. Turn the setting off: the next session writes no new file.

Terminal typing, placement and leases (2026-11-09 live-test fixes; not yet
re-checked live):

20. Allow mode: say "start a Claude session", then "send hi to Claude". "hi"
    is submitted (Claude answers); no empty line stays in the prompt. Repeat
    with Codex. This is the CR-not-LF fix: it covers MCP `terminal_send`,
    queued launch lines and notch replies too.
21. "Start a Claude session" in a fresh terminal node: the `claude` launch
    line shows once, at the prompt, not also above it.
22. Select a node and say "start a Claude session": the new node lands beside
    the selection, not at the board's top-left, and the debug transcript's
    `call` has no `link`, `x` or `y`. Rafu does not say "my node isn't
    available".
23. Put four terminal nodes on screen and ask voice to start a fifth:
    it starts. With four running terminals on screen, a fifth also starts
    (Ensemble terminals have no count limit since 2026-11-12).
    Press Start Shell on a stopped node that you stopped earlier: the shell
    shows in the card (not "Terminal view is not attached").
24. Allow mode, "start a Claude session" by voice (a board with Allow, the
    Settings ▸ Ensemble toggle on): Claude's development-channel dialog answers
    itself within a second or two of showing, with the board notice. Rafu voice
    has no allow/ask setting of its own; the board's Agent control decides
    (ADR 0026 amendment 2026-11-12). On an Ask board the dialog waits for you,
    and switching the board to Allow within 60 s answers it. If Rafu does not
    answer it, read the `ChannelPrompt` log lines (see
    `docs/references/canvas-live-sessions.md`, "Diagnostics"; they are `notice`
    level now) and record the end reason and the Claude Code version. Ask Rafu to
    "answer the dialog": it uses `terminal_send`, not `voice_confirm`.

Stuck on Thinking after the first press (2026-11-09; see
`docs/references/gpt-live-protocol.md`, "Stuck on Thinking"; not yet
checked live; turn on the debug transcript first):

25. Relaunch Rafu Lightning. Hold ⌃⌥Space through Connecting without
    speaking, then release: the blob shows Paused (not Thinking), and the
    status-item tooltip shows "Hold ⌃⌥Space while you talk, or choose Start
    Listening." Say "hey" with no key: nothing is sent, and the Voice
    Timeline has one "Rafu did not hear you" row.
26. Relaunch. Hold, speak at once while Connecting, then release: Rafu
    answers. If it does not, send the `turn_audio` and `audio_engine` lines
    of the newest transcript (`buffered_before_start`, `heard_speech`,
    `max_rms`, `dropped`, `start_ms`, `fallback`).
27. Stay silent after a hold that has speech but gets no reply: the blob
    goes back to Paused within about 8 s ("Rafu did not hear anything"), or
    20 s after a delegation ("No reply").

28. Settings ▸ Agents ▸ Activity tracking: connect Claude Code. Open an Ask
    Ensemble, start Claude in a terminal, latch the voice session, and give
    Claude a short task by typing. Stay quiet. Within about 2 s of its Stop
    Rafu says "Claude Code in “<title>” is done. It says: ...". Record what you
    hear, or the `agent_update` line and any `server_error` of the newest
    debug transcript.
29. Two agents finish within a few seconds: one sentence names both. Ask for
    approval (a tool that needs it): "... needs your approval."
30. Turn off "Speak when an agent finishes or needs you": no update. With no
    hooks connected, the toggle shows the connect hint. Talk while an agent
    finishes: Rafu waits until you stop.

### Addition: `agent_configure` (2026-11-10, Phase B)

Delivered on a branch: voice and MCP can change the model, effort or mode of a running Claude Code or Codex agent,
also mid-conversation, and `terminal_create` takes `model` and `effort` at launch (see
[`agent-cli-commands.md`](../../references/agent-cli-commands.md)). Owned paths:
`Sources/RafuCore/CanvasBridge/CanvasAgentConfigure.swift`,
`Sources/RafuApp/Canvas/Integration/CanvasAgentConfigureRunner.swift`,
`Sources/RafuApp/Canvas/Integration/CanvasAgentActions+Configure.swift`. Not in scope: the Codex picker drive (B2)
and a private Codex app-server route (B3).

Open manual checks (Rafu Lightning, not done):
- [ ] Idle Claude, Ask: "Switch Build to Sonnet, low effort" → Confirm → `/model sonnet` and `/effort low` typed;
      the reply says whether the terminal confirmed it; the conversation continues.
- [ ] Working Claude: the reply says busy and offers to queue; accepted, the change runs after the Stop.
- [ ] Codex: "Use gpt-5 with low reasoning in Tests" → destructive Confirm → Codex quits and resumes with its history.
- [ ] Record the `/status` output of both CLIs and the `/exit` / `/quit` results in the reference note.

#### The voice companion (2026-11-10, [`voice-presence.md`](../../references/voice-presence.md))

31. Two windows. Latch a session: the orb appears in both. Drag it to all four
    corners in each window, then relaunch Rafu Lightning: each window's
    workspace keeps its corner. ⌥ + arrow keys on the focused orb move it.
32. Drag an Ensemble card under the orb: it shrinks to a dot and the card and
    pill hide; it returns about 0.4 s after you drop the card. Pan and zoom
    the board: the orb stays fixed. Switch to a file tab: the orb stays.
33. Hover the orb: the pill appears after about 0.15 s; each icon has a
    tooltip; Space on the focused orb toggles it. Talk: "You: …" shows; Rafu's
    reply shows as a moving window of words; the card hides 4 s after the last
    word (not while you point at it).
34. A removal in Ask mode: the card shows ✓ and ✕ and the sheet shows too.
    Click ✕ on the card: the sheet closes; nothing is removed. Repeat with
    Rafu ▸ Cancel Voice Request (⌃⌥⇧Escape) and Approve (no shortcut for a
    removal).
35. An agent finishes while the companion shows: the card shows the CLI
    letter and "Codex in <title> is done"; the chevron shows that card.
36. Reduce Motion: the orb is still (no blink, same face and badge) and the
    snap is instant. Reduce Transparency: the marble has a solid base.
    Increase Contrast: solid card, strong hairline, 2 pt orb outline.
    VoiceOver reads "Rafu voice" and the state, the actions, and the pill.
37. Switch themes: Indigo, Khadi, a light and a dark bundled theme, and a
    custom theme from Settings ▸ Appearance. The orb, card, pill, timeline and
    status item follow each theme. The status item shows a ring while idle,
    then a glyph and a word (Listening, Paused, …); the notch wing shows the
    small orb with no face.
38. CPU (`top -l 50 -s 1 -pid $(pgrep -x RafuLightning)`): idle 0.0 %
    (also with "Keep Rafu on the canvas" on), listening < 3 %, speaking < 4 %,
    screen locked 0.0 %.

#### Companion redesign: the kanche orb (2026-11-10)

Design artifact: https://claude.ai/artifact/FCY8SC8zgPvAjiwiuUKgiu. Decisions: the orb
sits above the board overview; badge only for Paused, Needs confirmation and Error;
dot eyes, no pupils; organic cat's-eye leaf, not equal blades; Done after each
completed task (one per delegation). Not built: the marble variants (cobalt, amber,
green) and the focus ring on both zoom buttons.

39. Open a board, bottom-right corner: the orb sits above the overview's place,
    not on the zoom capsule or the overview. Hover the zoom corner: the overview
    shows and the orb does not move. Switch to a file tab: the orb goes to the
    corner. Try all four corners and a narrow window (about 480 pt deck).
40. Hover the orb in each corner: the pill opens toward the window centre, never
    over the orb, never past the window edge, and it shows "Listening · Mic on"
    or "Paused · Mic off" and a Pause or Listen button.
41. Press and release ⌃⌥Space quickly while the session connects: the card says
    "Connected. The mic is off…", the orb shows half-closed dots looking down
    and a pause badge, the status bar shows the pause glyph and "Paused", and
    the timeline shows "Session started" and a Paused row (not "Nothing yet").
42. Latch: the dots are round and follow the pointer over the orb; talk: brows
    lift and the leaf swells; Rafu thinks: the dots look up and aside; Rafu
    speaks: the leaf swells with the voice. After a delegation that ran a tool,
    the orb shows happy arcs for about 1.2 s.
43. Judge the look on Indigo and Khadi against the kanche photos: clear tinted
    glass, the board visible through it, a thin leaf, sharp reflections. Report
    if the Indigo glass looks too grey.

### Addition: `compose_view` (2026-11-08)

Delivered on `main`: the voice backend tool `compose_view` composes a view from Rafu-owned candidates with the OpenAI
Decisions API (see [`voice-compose-view.md`](../../references/voice-compose-view.md)). Owned paths:
`Sources/RafuApp/Voice/VoiceToolExecutor+Compose.swift`, `Sources/RafuApp/Canvas/GeneratedView/Compose/`.

Open manual checks (Rafu Lightning, not done):
- [ ] Allow mode with "Share terminal output" and a terminal with failing tests: "Rafu, compose a view of the test
      results" shows a preview, then the final layout; record the round-trip time from the timeline row.
- [ ] Ask mode: card and Undo notice; "undo that" removes it in one step.
- [ ] Off mode: refused, nothing appears.
- [ ] No OpenAI key: "Add an OpenAI key in Settings ▸ AI".
- [ ] Network off: the service sentence, no card.
- [ ] The saved Ensemble file has no key and no prompt text.
