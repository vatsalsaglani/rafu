# ADR 0055: Antigravity receives Ensemble messages through a turn-end note and an optional typed line

- **Status:** Accepted (2026-11-30) on the user's direction ("build all of it"). Built on a worktree branch with unit
  tests; the end-to-end hand check in Rafu Lightning (plan check P5) is open.
- **Date:** 2026-11-30
- **Amended 2026-12-16** by the decision record about Antigravity pulling Ensemble messages with a background wait
  task ([`0064`](0064-antigravity-pulls-ensemble-messages-with-a-background-wait-task.md)): an `agy` terminal with a
  message waiter (`rafu-wait-messages`) wakes with no typed line; the turn-end note, the typed line and Deliver stay
  as the backup.
- **Amends in words:** the decision record about Antigravity as a supported agent
  ([`0050`](0050-antigravity-as-a-supported-agent.md)): its consequence "an `agy` peer has no channel push; a message
  waits until the peer calls `receive_messages`; the sender tells an idle peer with `terminal_send`" is superseded by
  this record. Its decision 5 (the helper prints `{}` on every path) gets one exception: the `Stop` entry.
- **Related:** the decision record about Codex messages as queued turns
  ([`0045`](0045-codex-messages-are-queued-turns.md), the precedent for "deliver at the end of a turn"), the decision
  record about answering agent requests from the Up next row ([`0042`](0042-answer-agent-requests-from-up-next.md),
  the precedent for one checked key input into an `agy` terminal), the plan `.rafu/plans/agy-message-delivery.md`
  and the note [`antigravity-message-delivery.md`](../references/antigravity-message-delivery.md).

## Context

Claude Code gets an Ensemble message as a channel event. Codex gets it as a queued turn after its current turn ends.
Antigravity (`agy` 1.5.20) has neither: a message waits in Rafu until `agy` calls `receive_messages`, and `agy` does
that only when told. The user had to type "check messages" in each `agy` terminal.

Hand checks (`agy` 1.5.20, 2026-11-30): a `Stop` hook that prints `{"decision":"continue","reason":"…"}` makes `agy`
continue the turn and obey the reason; the built-in field `continuationActive` stays `false` in a forced loop, so `agy`
has no loop guard; Escape fires no `Stop`; a killed hook is ignored; `PostInvocation` `injectSteps` is ignored; with
Rafu's `--settings` allow rule `agy` calls `receive_messages` with no permission dialog; a typed line plus Return
submits at the idle prompt, but goes into the search field of an open picker.

## Decision

1. **Turn-end note (part A).** Rafu's `Stop` activity entry runs the helper with `--message-note`. The helper reads the
   event, then prints one object: `{"decision":"continue","reason":"<fixed note>"}` only when the event is a `Stop`
   with `terminationReason` `NO_TOOL_CALL`, from the command line program (`transcriptPath` below
   `antigravity-cli`), in an Ensemble terminal (`RAFU_CANVAS_TOKEN` set), not the hidden usage run, **and** the
   helper's `unlink` of this terminal's marker succeeded; else `{}`. Its alarm handler prints `{}`.
2. **One-shot marker as the loop guard.** The bridge writes an empty marker (0600, folder 0700, beside the spool) named
   by the SHA-256 of the terminal's token when a message is appended to an `agy` inbox on a live link, and deletes it
   when no deliverable message is left. Only one hook run can win the `unlink`; a new message writes a new marker. The
   bridge send rate limit bounds two `agy` agents that answer each other. `continuationActive` is never used.
3. **Fixed texts only.** The note and the typed line name the `receive_messages` tool of this app's server entry
   (`rafu` or `rafu-lightning`). No message text, path or token ever goes into a hook output, a marker or a typed line.
   The message text reaches `agy` only through `receive_messages`.
4. **Optional typed line (part B).** A per-Ensemble switch, default off, "Tell an idle Antigravity agent when a message
   waits", saved with Agent control. Rafu types the fixed line plus Return only when all eight checks hold in one
   main-actor turn: switch on and Agent control not Off; messages wait on a live link; OSC 7501 `idle` for 5 s; `agy`
   runs in the terminal; the screen's last non-blank row starts with `? for shortcuts`; no key of the person in that
   terminal for 5 s; no line yet for this batch; fewer than 6 lines in 10 minutes for that terminal.
5. **Deliver (part C).** A node with waiting messages shows "1 message waits" / "N messages wait" and a "Deliver"
   button; the same action is in the node's context menu, its VoiceOver actions and an Up next notice row. A click runs
   checks 2 to 5 and types the same line; it works with the switch off. When a check fails, the action reads "Open
   terminal". A paused link shows nothing.
6. **Connect asks again.** The `Stop` entry changed, so an entry of an older Rafu reads as "outdated" (activity still
   arrives) and the Agents pane offers Update with a reviewed sheet that says what the new entry does. Rafu still never
   writes `agy`'s `settings.json`.
7. **Permission dialog.** With Rafu's wrapper, the `--settings` allow rule (`sendsPermissionRules`) covers
   `receive_messages`, so `agy` does not ask (hand check P1). No Up next answer for this dialog and no persistent rule
   written by Rafu.

## Alternatives considered

- **Mid-turn injection through `PostInvocation` `injectSteps` or `systemMessage`.** Rejected: `agy` ignores it.
- **`agy`'s own `continuationActive` as the guard.** Rejected: it stays `false`; `agy` looped 8 times and more.
- **The typed line always on.** Rejected: it types into a terminal the person may use; opt-in for each Ensemble, with
  a screen check and a key quiet time.
- **A heartbeat that takes the message and pushes it.** Not possible: `agy` has no channel capability.
- **Put the message text in the reason.** Rejected: peer text would reach the model outside the tool, unframed, and
  the reason shows in the thinking summary.

## Consequences

- A forced continue is a real behaviour change of `agy`'s turn. It happens at most once for each marker and only in a
  Rafu Ensemble terminal; Escape stops it.
- The global `hooks.json` is also read by the Antigravity desktop app and editor; the note needs the token, the
  `antigravity-cli` transcript path and a marker that only the bridge writes, so they never continue.
- When both Rafu and Rafu Lightning are connected, both `Stop` entries run; only the app whose terminal it is can find
  a marker. That `agy` takes the continue of one hook when the other prints `{}` is UNVERIFIED.
- The fixed reason can show in `agy`'s thinking summary. It holds no peer data; accepted.
- An `agy` update can change the prompt rows; the reader then refuses and part A and Deliver's "Open terminal" still
  work.

## Revisit trigger

An `agy` release with a channel or push capability, a working `continuationActive`, a changed bottom row of the idle
prompt, or a working `injectSteps`.

## Related paths

`Sources/RafuCore/AgentTracking/AntigravityMessageNote.swift`, `AntigravityPromptScreen.swift`,
`AgentHookAntigravityInput.swift`, `AgentHookConfiguration.swift`, `AgentHookAntigravityConfiguration.swift`,
`Sources/RafuAgentEventHelper/`, `Sources/RafuApp/Canvas/Integration/CanvasLiveBridge.swift`,
`Sources/RafuApp/AgentTracking/AntigravityMessageNudge.swift`, `Sources/RafuApp/Canvas/Views/CanvasCardChrome.swift`,
`Sources/RafuApp/Canvas/Views/CanvasAgentControlItem.swift`, `Sources/RafuApp/Notch/CompanionRequestView.swift`.
