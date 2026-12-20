# 0064. Antigravity pulls Ensemble messages with a background wait task

- Status: Accepted (user decision, 2026-12-16: "go ahead with the agy wait things we tried, implement it"). Source
  and unit tests. The release checks R1 to R7 below are open: do not release the pull before each one is recorded.
- Amends: the decision record about Antigravity receiving Ensemble messages
  ([ADR 0055](0055-antigravity-receives-ensemble-messages.md)): the turn-end note, the typed line and Deliver are now
  the backup for an `agy` terminal with a message waiter.
- Reference: [`../references/antigravity-message-delivery.md`](../references/antigravity-message-delivery.md).
- Code: `Sources/RafuCore/CanvasBridge/CanvasBridgeMessageWait.swift`, `Sources/RafuCLI/main.swift`
  (`_canvas-wait-messages`), `Sources/RafuCore/CanvasBridge/CanvasBridgeLaunch.swift` (`waitShimScript`),
  `Sources/RafuApp/Canvas/Integration/CanvasLiveBridge.swift` (the waiter table, the arm marker and the `arm` code),
  `Sources/RafuCore/AgentTracking/AntigravityMessageNote.swift` (the arm marker),
  `Sources/RafuCore/CanvasBridge/CanvasBridgeMCPServer.swift`,
  `Sources/RafuApp/AgentTracking/AntigravityStatusOverlay.swift`,
  `Sources/RafuApp/AgentTracking/AntigravityMessageNudge.swift`.

## Context

`agy` has no channel push. A message waits in Rafu until `agy` calls `receive_messages`. The turn-end note reaches
only a busy agent; an idle one needs the typed line or Deliver. Live checks on `agy` 1.5.32: `agy` continues by itself
9 to 20 ms after one of its background tasks exits, with no input, and a second busy terminal is not affected. A
background task ran 1,200 s with no early wake and lived through an in-turn Ensemble reply. While a background task
runs, OSC 7501 stays `working` although the prompt is idle (310 s measured). The six `RAFU_CANVAS_*` names and the
private wrapper folder on `PATH` reach an `agy` shell command. One sentence starts a background task with no dialog
in the default and auto modes; accept-edits mode asks.

## Decision

1. **Waiter.** Rafu ships `rafu-wait-messages`, a shim in each Ensemble terminal's private wrapper folder that runs
   the hidden `rafu _canvas-wait-messages` mode. The agent starts it as an `agy` background task. It runs only with
   Rafu's own `agy` start in an Ensemble terminal of the same app (`AntigravityToolServerConfiguration.isActive`);
   elsewhere it prints the end line at once.
2. **Bounded requests.** The waiter sends `wait_messages` with the terminal's own token and its own client id. The
   app holds one request at most 12 s and then answers `none`; the waiter asks again. The waiter's total limit is
   6 hours, or below the limit of `agy` when one is found. A `none` faster than 1 s is followed by a pause, so there
   is no busy loop. A transport error is tried once more after 2 s.
3. **Fixed answers and output.** The answer is one word: `messages`, `none`, `stop_paused`, `stop_no_link`,
   `stop_other_waiter` or `stop_not_agent`. The waiter prints one fixed line and exits 0: "Rafu: Ensemble messages
   wait. Call receive_messages now, one message for each call until none waits." for `messages`, else "Rafu: the
   message wait ended. Do not start it again in this turn." It never prints or logs message text, a count, the token
   or a path. The waiter never takes a message: only `receive_messages` empties the inbox, so a killed waiter loses
   nothing.
4. **One waiter for each route.** At most one registered waiter for each terminal token and 8 in the app. A waiter is
   registered while a request is held and for 20 s after its last request. Its requests never refresh the tool
   server's route, client or provider. A new tool-server client ends the waiter of the old one (`stop_not_agent`).
   A paused or removed link ends it (`stop_paused`, `stop_no_link`).
5. **Asking for a waiter.** Rafu asks the agent to start a waiter only when it has none for the route, through the
   turn-end hook (an arm marker in `AgentTracking/wait-antigravity/`, same rules as the message marker; with both
   markers the hook prints one continue) or the empty `receive_messages` answer (the `arm` code). The server
   instructions get one short clause only: "Run `rafu-wait-messages` only when Rafu asks." A written marker that
   moves to the `receive_messages` answer is the same request, not a second one.
6. **Budget.** At most 1 arm request in 10 minutes and 3 in 1 hour for each route. A `messages` wake and the time
   limit are normal ends and clear the arm history. An end with no final answer (a kill, `/clear`, a compaction) is
   an early loss; after 2 early losses in 1 hour the route uses the typed line only until the agent connects again
   (a new tool-server client).
7. **Backup.** The typed line, Deliver and the turn-end note stay. The nudge holds the typed line back while a waiter
   is registered and for 10 s after a wake, and looks again after that time.
8. **Status.** With a registered waiter the OSC `working` of `agy` says nothing: the hook session decides (the card,
   the notch, Up next). `blocked` still reads "Needs you". For delivery, a leftover `working` reads as idle while a
   waiter is registered or ended less than 20 s ago and the hook session is not working; the screen rule still
   applies, and the 5 s idle spell counts from the newest hook event.
9. **Not a hidden process.** The agent starts the task; it is visible in `/tasks` and the person can stop it. Rafu
   starts no process for it.

## Release checks (user present, Rafu Lightning, `agy` 1.5.32, the real `rafu-wait-messages`)

| Check | Pass | Fallback if it fails |
|---|---|---|
| R1 A fresh user turn during a wait | The same waiter lives after the turn; the card reads Working in the turn and not after it | Turn the pull off (`CanvasBridgeMessageWait.armsWaiter = false`): typed line only |
| R2 `Stop` at the end of a turn with a waiter pending | The hook session goes working, then finished | Use the status rule only until the first `PreInvocation` after the waiter registered |
| R3 `/compact` | The waiter lives; the wake reaches the conversation | The early-loss rule |
| R4 `/clear` or a new conversation | The waiter is killed, or its wake goes to the new conversation | The new tool-server client ends the waiter (`stop_not_agent`) |
| R5 Six hours | The waiter ends by its own limit; no `agy` kill; less than one idle-nudger turn in an hour | Set `totalLimit` below the measured limit; shorten or turn the pull off |
| R6 accept-edits mode | Record the dialog | The person answers it one time; a permission rule only if its syntax is verified live |
| R7 A message to an idle `agy` with a waiter, and with the waiter killed in `/tasks` | One turn with no typed line; then the typed line | Not releasable |

### Note 2026-12-17: the command sandbox

The first live tests failed because `agy` runs `run_command` in a sandbox that refuses the waiter's `connect` to
the Rafu socket (`EPERM`). With `BypassSandbox: true` the waiter registered and woke on every message (`agy` 1.5.32). In
`auto` mode `agy` can ask the user to approve the bypass once ("neither the target executable nor the subcommand's
implementation could be resolved"); it did not ask when it had first read Rafu's source. The answer "always allow in
this conversation" covers the later starts. A saved allow rule in Rafu's per-launch `agy` settings is open: its form
is not yet seen. The arm texts now ask for that flag, and an `EPERM` ends the waiter with a
line that asks for one start outside the sandbox. The bypass covers only the waiter process, which reaches only the
private Rafu socket with this terminal's token. The first half of R7 passed (a waiter wake, no typed line); the killed-waiter half is open. See "The command sandbox" in
[`antigravity-message-delivery.md`](../references/antigravity-message-delivery.md).

## Alternatives refused

- The local `agy` interface: it needs a credential of `agy`.
- One request held for the full wait: the launcher's limits, and a dead waiter would hold a connection place.
- A wait in `rafu-agent-events`: it has no bridge client and a 1 s alarm contract.
- Asking for a waiter from the `Stop` message note only: that note fires only when a message already waits.
- An arm sentence in the server instructions: it would cost thought at each turn.

## Consequences

- An idle linked `agy` with a waiter starts a turn when a message arrives, with no typed line.
- Rafu depends on undocumented `agy` behaviour: check it again for each `agy` version.
- A time-limit wake costs one short model turn every 6 hours; each delivery wake costs one tool call to start the
  next waiter.
- Grok Build is not changed; its instruction text is byte-identical.

## Revisit trigger

`agy` gets a channel push or a documented wake; an `agy` version changes the background task behaviour; a release
check fails.
