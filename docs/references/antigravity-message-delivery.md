# Antigravity (`agy`) receives Ensemble messages: the turn-end note, the typed line and Deliver

- Applies to: `Sources/RafuCore/AgentTracking/AntigravityMessageNote.swift` (marker, fixed texts, `Stop` output), `AntigravityPromptScreen.swift` (idle-prompt reader), `AgentHookAntigravityInput.messageNoteToken`, `AgentHookConfiguration.messageNoteFlag` and `activityState`, `Sources/RafuAgentEventHelper/` (`--message-note` mode, `HelperAlarm`), `Sources/RafuApp/Canvas/Integration/CanvasLiveBridge.swift` (markers and `antigravityWaiting`), `Sources/RafuApp/AgentTracking/AntigravityMessageNudge.swift`, the node badge (`CanvasAntigravityMessagesBadge`), the Up next notice row, and the Ensemble switch in the Agent control panel.
- Last verified: `agy` 1.5.20 (Gemini 4 Neon, auto mode), macOS 27.2.1, Swift 6.4.2, 2026-11-30. The `agy` facts are from the coordinator's hand checks in a hidden pty (the advisor plan `.rafu/plans/agy-message-delivery.md`, section 11), with Rafu's real hook entry and helper replaced by test scripts. The end-to-end check in Rafu Lightning (plan check P5) is still open.
- Decision: the decision record about Antigravity receiving Ensemble messages ([`0055`](../decisions/0055-antigravity-receives-ensemble-messages.md)).
- Updated 2026-12-16 (later): Part D, the background wait task (`agy` 1.5.32; the decision record about Antigravity pulling Ensemble messages with a background wait task, [`0064`](../decisions/0064-antigravity-pulls-ensemble-messages-with-a-background-wait-task.md)). It adds `Sources/RafuCore/CanvasBridge/CanvasBridgeMessageWait.swift`, the `_canvas-wait-messages` mode of `Sources/RafuCLI/main.swift`, `waitShimScript` in `CanvasBridgeLaunch.swift`, the waiter table and arm marker in `CanvasLiveBridge.swift`, `AntigravityStatusOverlay.swift` and the waiter guard of `AntigravityMessageNudge.swift`. The `agy` facts of Part D are from hand checks of a coordinator-started agent in visible, linked Ensemble terminals (private test folders, with a test sleep command and no Rafu waiter). After the merge to `main` (together with the Grok daemon route) both test modes passed (serial and parallel: RafuCore 1,630 tests, RafuApp 5,562 tests). **The release checks R1 to R7 are open.**
- Updated 2026-12-17: the `agy` command sandbox blocks the waiter's socket; the start requests now name `BypassSandbox` (see "The command sandbox" in Part D). The first half of R7 passed with it.

## Rule or observed behavior

### `agy` facts (CHECKED by hand, `agy` 1.5.20)

| Check | Result |
|---|---|
| A `Stop` hook prints `{"decision":"continue","reason":"<text>"}` | `agy` continues the turn and the model obeys the reason. The reason is not printed in the terminal; the thinking summary can paraphrase it ("Termination blocked by a pending ensemble message…"). |
| `continuationActive` in the `Stop` input | **Always `false`**, also in a forced loop (`executionNum` went 0 to 7, more than 8 loops, no built-in limit). It is useless as a loop guard. |
| A one-shot marker that the hook deletes | After the marker is gone the next `Stop` gets `{}` and `agy` stops cleanly. |
| Escape during a forced loop | `agy` shows "Interrupted", fires **no** `Stop` event, and does not continue. |
| A `Stop` hook that passes its `timeout` | The hook is killed and ignored; the turn ends normally (no continue); the next turn is normal. |
| The hook's process and environment | The parent of the hook is `agy`; the hook inherits `agy`'s environment, so `RAFU_CANVAS_TOKEN` of an Ensemble terminal is present. |
| `PostInvocation` with `injectSteps` or `systemMessage` | **Ignored.** Mid-turn injection is not possible. |
| `receive_messages` after the note, with `--settings '{"permissions":{"allow":["mcp(<entry>/receive_messages)"]}}'` | Called with **no permission dialog**; the agent obeyed the message and went back to the idle prompt. Without the rule `agy` asks with a six-row dialog (also in auto mode). |
| Typed text and Return at the idle prompt | Submits a turn. |
| Typed text with the `/model` picker open | The text goes into the picker search and is lost. A screen check is mandatory. |

`Stop` input keys: `artifactDirectoryPath`, `continuationActive`, `conversationId`, `cwd`, `error`, `executionNum`, `fullyIdle`, `hookEventName`, `lastUserInput`, `modelName`, `terminationReason` (`NO_TOOL_CALL` at a normal end), `transcriptPath`, `workspacePaths`. The hook must read standard input before it prints.

### The idle-prompt rule (CHECKED at 80 and 120 columns)

`agy` is idle with an empty input row and no picker, menu or dialog **if and only if the last non-blank screen row starts with `? for shortcuts`**. Do not read the input row: an empty input row shows placeholder text in auto, plan and accept-edits mode ("> Auto mode: edits & safe commands auto-approved (shift+tab to cycle)"). Shift+Tab from auto cycles plan, default (no mode word), accept-edits.

Bottom rows from the captures (80 columns; 120 columns are the same with more spaces):

```text
empty input, auto:        ? for shortcuts                                    auto · Gemini 4 Neon · medium
empty input, default:     ? for shortcuts                                           Gemini 4 Neon · medium
input with user text:                                                        auto · Gemini 4 Neon · medium
/ menu open:              esc to cancel                              accept-edits · Gemini 4 Neon · medium
/model picker:            Keyboard: ↑/↓ Navigate  ←/→ Effort  enter Select  esc Go Back
                                                                     accept-edits · Gemini 4 Neon · medium
/effort slider:           Keyboard: ←/→ Effort  enter Select  esc Go Back
                                                                     accept-edits · Gemini 4 Neon · medium
after Escape from /:      (input keeps "/")                          accept-edits · Gemini 4 Neon · medium
while working:            esc to cancel
```

### Part A: the turn-end note (as built)

- The `Stop` entry of Rafu's activity hook has one more argument: `'<helper>' agy '<spool>' --message-note`. The other three events (`SessionStart`, `PreInvocation`, `PostInvocation`) keep the plain command and the immediate `{}`.
- In that mode the helper installs an alarm handler that writes `{}` and exits (only `write(2)` and `_exit(2)`), reads standard input to its end (bounded), decides, prints exactly one object with the alarm blocked during the write (`HelperAlarm.printOnce`), then writes the normal activity event.
- It prints the continue object only when all hold (`AgentHookAntigravityInput.messageNoteToken` and `AntigravityMessageNote.stopOutput`): `hookEventName` is `Stop`; `terminationReason` is `NO_TOOL_CALL`; `transcriptPath` is present and has an `antigravity-cli` component; `RAFU_CANVAS_TOKEN` is set; `RAFU_AGENT_EVENTS_IGNORE` is not `1`; and the `unlink` of the marker succeeded. Every other case prints `{}`.
- Marker: folder `AgentTracking/messages-antigravity/` beside the spool (0700), file name = SHA-256 hex of the terminal's `RAFU_CANVAS_TOKEN` (the token is never written), empty file (0600, `O_NOFOLLOW`). A folder that is a symbolic link is refused.
- The bridge writes the marker once for each message appended to the inbox of an `agy` endpoint (an append happens only on a live link). It deletes the marker when no deliverable message is left: the last `receive`, a paused link, a route reset, the terminal removed. App launch installs the writer (`AntigravityMessageNudge.start` → `CanvasLiveBridge.installMessageNotes`), which first deletes every marker left by a Rafu that quit. A test process never installs it, so tests never touch the app's marker folder. File work runs on one serial utility queue; the main actor never waits.
- Note text (fixed): "Rafu Ensemble messages wait for you. Call the receive_messages tool of the `<entry>` server now, one message for each call until none waits, and do what the messages ask." `<entry>` is `rafu` or `rafu-lightning`; the helper derives it from its spool path (`AgentTrackingPaths.identity(forSpool:)`).
- The loop guard is the `unlink`: one marker gives at most one continue. A new message writes a new marker; the bridge send rate limit (20 a minute) bounds two `agy` agents that answer each other.

### Connect asks again

- `AgentHookConfiguration.activityState` reads three states: not connected, connected, and **outdated** (every event has a Rafu entry, but `Stop` has no `--message-note`, or another event has it). An outdated entry still reports activity, so Rafu keeps draining the spool.
- The Agents pane shows "Needs update"; the connect notice says "Antigravity has Rafu hooks from an older Rafu. Update them, so Rafu can tell Antigravity when Ensemble messages wait." Connect replaces only the `Stop` entry; Disconnect removes both forms. The review sheet says: "At the end of a turn, Rafu can tell Antigravity that Ensemble messages wait. …"

### Parts B and C: the typed line and Deliver

- `CanvasLiveBridge.antigravityWaiting` is a count for each `agy` terminal of the messages whose sender still has a live link (never a body). The node badge reads "1 message waits" or "N messages wait" with a "Deliver" button (accessibility label "Deliver Ensemble messages to Antigravity"); the node context menu and the VoiceOver actions have "Deliver Messages".
- Typed line (fixed, one line): "Rafu: Ensemble messages wait. Call the receive_messages tool of the `<entry>` server, one message for each call until none waits." Typed through `WorkspaceTerminalController.sendAntigravityMessageLine` (text, then Return in a second write; refused when `agy` is not the agent or a Return is still owed).
- Automatic line: per-Ensemble switch "Tell an idle Antigravity agent when a message waits" in the Agent control panel, saved as `CanvasAgentControl.tellsIdleAntigravity` (absent = off; not an undo step). The eight checks are in the doc comment of `AntigravityMessageNudge`; all are checked again in one main-actor turn before the write. Evaluated on a waiting-count change, an OSC 7501 change and a setting change; one cancellable wait (`Task.sleep`) covers the 5 s idle and key spells. No timer loop.
- Last key time: `TerminalNewlineMonitor` (the app-local key monitor of terminal views) now calls `RafuTerminalView.onUserKey` for each key in the first-responder terminal; the controller keeps `lastUserKeyDate` (time only, never the key). A paste from the Edit menu with the mouse is not a key and is not counted.
- Deliver (also with the switch off and with Agent control Off: it is the person's own click) runs checks 2 to 5 without the 5 s spells. On a failed check the button reads "Open terminal" until the next state change.
- A typed `agy` (CHECKED 2026-12-07, `agy` 1.5.25, in a hidden pty with `AGY_CLI_OSC7501=on` in a trusted folder): `agy` sends `state=idle` one time at start, then no other report until its first turn. That report comes before the foreground sample (debounce 600 ms) names `agy`, so `acceptAntigravityStatus` dropped it, and the idle line and Deliver failed ("Open terminal") until a turn ran. A Rafu-started `agy` was not affected, because `agentProvider` names it at launch. Fix: the controller keeps the newest early report for up to `pendingStatusLimit` (10 s), asks for a sample at once, and applies the report with its own receive time when the sample names `agy`; the shell in front or an older report drops it. Tests: "An early idle report applies when the sample names agy" and its two drop tests in `AntigravityStatusOverlayTests`.
- **Second look, Space and confirmation (2026-12-16; both agents, from `AntigravityMessageNudge`).** Two facts started this: neither `agy` nor `grok` sends a status after `done`, so one failed screen check meant no later event and no new try; and nothing checked that a typed line started a turn. The 8 checks, the 5 s idle and key waits, the limit of 6 lines in 10 minutes and the fixed line text did not change.
  - **Retry.** When the automatic line is allowed (switch on, no line typed yet for the batch, inside the rate limit) and a check fails, Rafu opens the Up next notice as before and looks again after 5, 15 and 40 s (`retryDelays`), each time with all 8 checks. After the third look it schedules nothing. The count resets when no message waits and when the agent status changes. A key press between looks starts the 5 s key wait again. No retry when the switch is off, a line was typed for the batch, or the rate limit holds. All waits use the injected `Schedule`.
  - **Space (Grok Build only).** On Grok's idle-recap or scrollback-focus screen (`GrokPromptScreen.Verdict.scrollbackFocus`; see item 21 of [`grok-build-cli.md`](grok-build-cli.md)) Rafu sends one Space with `WorkspaceTerminalController.sendPromptFocusSpace(expecting:)`: Grok Build only, refused while a Return is owed, one for each batch, no Return. It reads the screen again after 0.5 s (`spaceRecheck`) with all checks; only the normal idle prompt gets the line. A second `scrollbackFocus` reading in the same batch gives no text and "Open terminal". `agy` never gets a Space. The Space is a program write, not a key of the person, so it does not start the 5 s key wait again (`lastUserKeyDate` changes only on a key event of the view).
  - **Deliver on the recap screen.** Deliver returns `true` after the Space, and the screen is read again after 0.5 s (`finishDeliver`); the line is typed on the idle prompt, otherwise Deliver fails and the button reads "Open terminal".
  - **Confirmation.** 10 s (`confirmWait`) after a typed line (automatic or Deliver), a status of the agent that is newer than the line (any state: a short turn can already be `done`) confirms that a turn started. With none, Rafu reads the screen again. Only an empty idle prompt permits one more line for the batch (inside the rate limit). Text still in the input row reads "other", so Rafu types nothing and shows the notice. A second line that is also not confirmed opens the notice and stops. A lost status report can therefore cause at most one more fixed line.
  - **Live result (2026-12-16).** An `agy` agent got an idle message automatically after 30 minutes idle. The run used `agy` 1.5.32 in the release app (0.1.35-beta), before the retry and the confirmation existed, so neither new path ran. It is not a record of the Grok recap case.
  - **Not covered.** Widths under 60 columns were not captured for the Grok hint row with two parts; an unknown row reads `other`. The Space after a recap on `grok` 2.0.21 is UNPROVEN (see the Grok note). No redraw trigger was added: the output callback runs for each output chunk, and the backoff covers the case; a redraw trigger is a possible later change.
- Up next: when messages wait, `agy` has been idle for 5 s and Rafu typed no line, the nudge opens a read-only `notice` request (reason "Ensemble messages", text "1 message waits.") with "Deliver" and "Open terminal". It closes when the messages are read or `agy` works or asks; it is never opened beside another request of that terminal, so an Antigravity permission row keeps its place. The nudge's status handler runs before the permission coordinator's.

### Part D: the background wait task (`agy` 1.5.32, 2026-12-16)

The agent starts `rafu-wait-messages` as an `agy` background task. The command waits for Rafu; when a message waits it exits, and `agy` then continues by itself and calls `receive_messages`. No typed line is needed. The wait never takes a message: only `receive_messages` empties the inbox, so a killed waiter loses nothing.

**Live facts (PROVEN on `agy` 1.5.32 with a test `sleep` command, not the real waiter).**

| Check | Result |
|---|---|
| Wake at command exit | `agy` resumes by itself 9 to 20 ms after the background command exits (progress indicator back; the answer and `done` follow in seconds). No input reaches the terminal. The idle prompt is back before the exit. |
| Another `agy` terminal busy | A second terminal that was working during the wake showed one working period and one finish: no extra turn. |
| Early wakes from the idle nudger (`BackgroundTaskIdleNudgeSeconds`) | None in a 900 s run (15 minutes) and in an unattended 1,200 s run (20 minutes); both commands reached their expected end. A maximum runtime, an hourly wake rate and six-hour behaviour are **not established** (release check R5). |
| OSC 7501 during the wait | Stays `working` for the whole wait while the prompt is idle (310 s measured: `working` lasted 309.651 s, the prompt was idle for 296 s, `done` came 3.331 s after the exit). One `working` and one `done`; no `idle` in between. A wake gives no new `working`, so never detect it by OSC. |
| A message while the prompt is idle | Rafu accepted a message 11 s after the prompt came back; no turn started until the command exited (the inbox tool call came 8.3 s after the exit). |
| A message during the first turn | The same `sleep` process lived through the in-turn Ensemble reply (inbox continuation) and ran its full 1,200 s. |
| Environment of an `agy` shell command | The six names `RAFU_CANVAS_AGY`, `RAFU_CANVAS_BRIDGE_CLI`, `RAFU_CANVAS_LAUNCH_PID`, `RAFU_CANVAS_SOCKET`, `RAFU_CANVAS_TOKEN` and `RAFU_CANVAS_WRAPPER_DIR` are present, and the private wrapper folder is on `PATH` (it equals the wrapper variable; command lookup chose it). No dialog for the names check. This is why the `rafu-wait-messages` shim reaches the bridge from an `agy` shell command. |
| Start from one sentence | One plain sentence asking for a 120 s background sleep started a visible task with no dialog in the no-flag, `--mode auto` and `--mode default` launches. **`--mode accept-edits` asks for permission** (the dialog was left unanswered and the terminal removed; completion there is untested). |
| Not tested | A fresh user turn during a wait (R1), `/compact` (R3), `/clear` or a new conversation and where a wake goes (R4), six hours (R5), the real waiter and its permission rule. A new executable or permission rule was not tried. |

Rafu cannot tell whether the wake is a new user turn or a second period in the same turn from OSC; this was not established.

**What Rafu built (the decision record about the background wait task, ADR 0064).**

- **Command.** The shim `rafu-wait-messages` (in each Ensemble terminal's private wrapper folder) runs the hidden CLI mode `_canvas-wait-messages`. It needs `RAFU_CANVAS_AGY=1`, the token and the socket; elsewhere (a nested or print-mode `agy`) it prints the end line and exits 0.
- **Bridge operation `wait_messages`** (token only, with the waiter's own client id). The app holds one request at most `holdSeconds` (12 s) and then answers `none`; the waiter asks again. A waiter is registered while a request is held and `freshSeconds` (20 s) after its last request. The total limit is `totalLimit` (6 hours), a compile-time constant chosen below any limit that `agy` may set (none was seen in 20 minutes). At most 8 waiters in the app, one for each route. The client sends no more than one request each second even if `none` returns at once, and tries once more after 2 s on a transport error.
- **Fixed answers and output.** The answer is one word: `messages`, `none`, `stop_paused`, `stop_no_link`, `stop_other_waiter` or `stop_not_agent`. Output is one of two fixed lines and exit 0: "Rafu: Ensemble messages wait. Call receive_messages now, one message for each call until none waits." or "Rafu: the message wait ended. Do not start it again in this turn." No message text, count, token or path is printed or logged.
- **Status rule.** With a registered waiter the leftover OSC `working` says nothing, so the card, the notch and Up next read the **hook session** (`PreInvocation` and `PostInvocation` make it working; `Stop` finishes it). `blocked` and the other states are unchanged: a permission question during a wait still reads "Needs you". For delivery, `AntigravityMessageNudge` reads an OSC `working` as idle when a waiter is registered or ended less than 20 s ago **and** the hook session of the terminal is not working. The screen rule (`? for shortcuts`) and each other check stay, and the 5 s idle spell counts from the newest hook event. The waiter registration ends at once on `messages` or a stop word, so the OSC `working` of the wake turn applies again. The nudge also holds the typed line back while a waiter is registered and for 10 s after a wake, then looks again.
- **Arm budget.** Rafu asks an agent to start a waiter only when the route has none: through the `Stop` hook (a second one-shot marker in `AgentTracking/wait-antigravity/`, same name and permission rules as the message marker; with both markers one continue is printed) or through the `arm` code of an empty `receive_messages` answer. The server instructions carry one clause only: "Run `rafu-wait-messages` only when Rafu asks." Budget for each route: at most 1 arm request in 10 minutes and 3 in 1 hour. A `messages` wake and the time limit are normal ends and clear the arm history; an end with no final answer (a kill, `/clear`, a compaction) is an **early loss**. After 2 early losses in 1 hour the route uses the typed line only until the agent connects again (a new tool-server client).
- **Off switch.** `CanvasBridgeMessageWait.armsWaiter` (a `static let`, now `true`). `false` writes no arm marker and sends no `arm` code; the typed line, Deliver and the turn-end note stay as before. Use it if release check R1 fails (the agent kills the waiter at each turn).
- **Dependence on the hooks.** The `Stop` arm path and the status rule both need Rafu's Antigravity hooks to be connected and current. `AntigravityMessageNudge.liveTerminal` sets the waiter-idle time only when the terminal has an `agy` hook session that is not working; with no hook session the leftover OSC `working` is not overridden (the typed line is held back anyway while a waiter is registered). The `arm` code through `receive_messages` does not need the hook. An outdated `Stop` entry (no `--message-note`, see "Connect asks again") cannot read the arm marker, so only the `arm` code arms then.
- **Not a hidden process.** The agent starts the task; it shows in `/tasks` and the person can stop it. This is why the pull needs no exception to the visible-terminal rule.

**Release checks (all OPEN; do not release the pull before each one is recorded; user present, Rafu Lightning, `agy` 1.5.32, the real `rafu-wait-messages`).**

| Check | Pass | Fallback if it fails |
|---|---|---|
| R1 A fresh user turn during a wait | The same waiter lives after the turn; the card reads Working in the turn and not after it | `armsWaiter = false` |
| R2 `Stop` at the end of a turn with a waiter pending | The hook session goes working, then finished | Use the status rule only until the first `PreInvocation` after the waiter registered |
| R3 `/compact` | The waiter lives; the wake reaches the conversation | The early-loss rule |
| R4 `/clear` or a new conversation | The waiter is killed, or its wake goes to the new conversation | A new tool-server client ends the waiter (`stop_not_agent`) |
| R5 Six hours | The waiter ends by its own limit; no `agy` kill; less than one idle-nudger turn in an hour | Set `totalLimit` below the measured limit; shorten or turn the pull off |
| R6 accept-edits mode | Record the dialog | The person answers it once; a permission rule only if its syntax is verified live |
| R7 A message to an idle `agy` with a waiter, and with the waiter killed in `/tasks` | One turn with no typed line; then the typed line | Not releasable |

**The command sandbox (CHECKED, `agy` 1.5.32, Rafu Lightning, 2026-12-17).** `agy` runs `run_command` in a sandbox by default. In it, the waiter's `connect` to the Rafu socket fails with `EPERM` (the waiter log reads `waiter transport connect:1`), so the waiter ended after about 2 s (one retry) and the app logged nothing: no `waiter_registered`, no `answer`. That was the cause of every early end in the tests of 2026-12-16 and the morning of 2026-12-17. The same command with `BypassSandbox: true` registered at once and woke on each message (3 of 3 rounds, at 60 s, 120 s and 300 s idle; `answer messages` in the same second as the send), (`agy` asked nothing in that run, because it had first read Rafu's source; in the 16:36 run of 2026-12-17 it asked once in `auto` mode, "neither the target executable nor the subcommand's implementation could be resolved", and "always allow in this conversation" covered the later starts; a saved allow rule in Rafu's per-launch settings is open, because its form is not yet seen). Rule: every start request (the `Stop` arm text and the empty-receive arm text) names "BypassSandbox set to true", and an `EPERM` on `connect` ends the waiter at once with `sandboxLine`, which asks for one start outside the sandbox (no retry in the same process: it cannot succeed). Diagnosis: the waiter (process `rafu`) logs fixed words under category `EnsembleWait` (`waiter start ppid=<n>`, `not_active missing=<names>`, `transport <call>:<errno>`, `error_answer <app text>`, `final <code>`, `parent_gone`, `limit`); read them with `/usr/bin/log show --predicate 'category == "EnsembleWait"'`. The first half of R7 passed with the bypass (one turn, no typed line); the killed-waiter half is open.

## Why it matters

- Without it the user had to type "check messages" in each `agy` terminal; Claude Code (channel events) and Codex (queued turns) needed no visit.
- A forced continue with no working guard can loop without end. The `unlink` is the only guard; never continue on `continuationActive`.
- A typed line into a picker or into the user's own text loses the message or corrupts the user's input; the bottom-row rule is the only safe screen test found.

## Reproduction or evidence

- Hand checks: the coordinator's results in the plan, section 11 (H1 to H7, P1, P2, P4). Screen captures at 80 and 120 columns were taken with `pyte` from a hidden pty (session scratchpad `agy-stop/screens-p2-80.txt`, `screens-p2-120.txt`); the bottom rows are copied above and in `AntigravityPromptScreenTests`.
- Helper hand run (2026-11-30, built `rafu-agent-events`): with a marker present it printed the continue object; the second run printed `{}` and the marker was gone; with standard input held open past the alarm it printed `{}` and exited 0; both runs wrote one spool event.

## Verification

```bash
swift test --filter "AntigravityMessageNote|AntigravityPromptScreen|AntigravityMessageNudge|CanvasAntigravityMessageNote|AntigravityHookConfiguration"
./script/test.sh
```

Second look, Space and confirmation (2026-12-16): after the merge to `main`, both test modes passed (serial and parallel: RafuCore 1,571 tests, RafuApp 5,527 tests). Tests: `AntigravityMessageNudgeTests` and the suite `GrokPromptScreenTests`. Hand check still open, in Rafu Lightning only: a Grok Build peer idle past its recap, a message sent with the switch on; expect the Space, the line and the status `working`, and record whether the Space gave the normal idle prompt on `grok` 2.0.21.

Part D hand checks still open, in Rafu Lightning only: R1 to R7 above, and after them a message to an idle `agy` with the Ensemble switch on (one turn, no typed line), a paused link (end line, no new start), a waiter killed in `/tasks` (the typed line arrives), two `agy` terminals (no cross wake) and a second window.

Hand check still open (plan P5), in Rafu Lightning only: Claude sends to a busy `agy` (the turn-end note), to an idle `agy` with the switch on (the typed line) and off (badge, Deliver, Up next row); two `agy` agents that answer each other stop at the rate limit; a second window open and keyboard reach of Deliver.

## Related code, ADRs, and phases

- Decisions: Antigravity receives Ensemble messages ([`0055`](../decisions/0055-antigravity-receives-ensemble-messages.md)); Antigravity as a supported agent ([`0050`](../decisions/0050-antigravity-as-a-supported-agent.md), amended); Codex messages are queued turns ([`0045`](../decisions/0045-codex-messages-are-queued-turns.md)); answering requests from Up next ([`0042`](../decisions/0042-answer-agent-requests-from-up-next.md)).
- Grok Build uses the same nudge: [`0060`](../decisions/0060-grok-build-receives-ensemble-messages.md) (amended 2026-12-16 for the Space) and [`grok-build-cli.md`](grok-build-cli.md). Its daemon route (items 22 to 28 there) bypasses the typed line for a verified version: the decision record about the Grok Build reminder through its private local interface ([`0063`](../decisions/0063-grok-build-reminder-through-its-private-local-interface.md)).
- Part D: the decision record about Antigravity pulling Ensemble messages with a background wait task ([`0064`](../decisions/0064-antigravity-pulls-ensemble-messages-with-a-background-wait-task.md), amends the one about Antigravity receiving Ensemble messages).
- Notes: [`antigravity-cli.md`](antigravity-cli.md), [`antigravity-activity-and-bridge.md`](antigravity-activity-and-bridge.md).
- Phase: [`../plans/phases/ensemble-canvas.md`](../plans/phases/ensemble-canvas.md).
