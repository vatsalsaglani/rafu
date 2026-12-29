# 0062. A Codex link recovers on its bound conversation

- Status: Accepted (user decision, 2026-12-16).
- Amends: the decision record about live session links
  ([ADR 0026](0026-canvas-live-session-links.md)), the amendment of 2026-11-15 "the Codex relay survives a
  dropped TUI connection": the rule "a changed conversation is final".
- Reference: [`../references/canvas-live-sessions.md`](../references/canvas-live-sessions.md), section
  "2026-12-16: a Codex link recovers on its bound conversation";
  [`../references/ensemble-bridge-resilience.md`](../references/ensemble-bridge-resilience.md).
- Code: `Sources/RafuCore/CanvasBridge/CanvasCodexProxy.swift` (`linkEvent`, `linkEffect`, `apply`),
  `Sources/RafuApp/Canvas/Integration/CanvasLiveBridge.swift` (`resume`, `register`, `noteLinkChanges`),
  `Sources/RafuApp/Canvas/Integration/CanvasAgentActions.swift` (`linkStateMessage`).

## Context

Codex 0.178 starts a recap thread (`thread/start`) about 30 minutes after the last turn. The relay stopped the
link when it saw that request, and the stop was final. A recap that failed also stopped the link, because the
relay did not read the answer. The user had to start a new terminal and lost the conversation. Rafu wrote no
log line for a link change, so the cause of each stop was not known.

## Decision

A changed conversation is not final.

- The relay stops delivery before it forwards a frame that can select another thread (a thread start, a fork,
  an unsubscribe, a request or a server event for another thread). This is the same as before.
- The relay starts delivery again only with proof that the terminal shows the bound thread:
  - (a) the server refused the thread start, and the terminal sent no other navigation frame while the start
    waited for its answer; or
  - (b) the terminal sent a turn (`turn/start`) or a resume (`thread/resume`) for the bound thread on the
    active connection, with no thread start in flight.
- The relay remembers the id of a thread that the terminal started (at most 8) and ignores server events for
  it. A turn or request for that thread stops the link again.
- A registration from the Rafu tool helper cannot change the thread that the Codex supervisor bound. Before, a
  tool call from a side thread could move delivery to that thread.
- Rafu keeps waiting messages during the stop.
- The app accepts `resume` after a changed conversation. It still checks the provider, the endpoint and the
  thread. Each process that has the terminal token can send `resume`; that is the trust level of `bind`.
- Each link state change writes one `.notice` line to the log `EnsembleLinks` (subsystem
  `dev.vatsalsaglani.rafu`): the edge id, the old and new state, and a fixed cause word. No name, path,
  thread id or text.
- `link_set_state` gives the real reason when a link does not turn Live. The general advice ("It turns Live
  when both terminals run ...") is only for an agent that does not run.

The wire value `sessionChanged` and the public reason code `conversation_changed` do not change.

## What became less strict

Before, a message could not run after any navigation. Now a message can run after a navigation if the proof is
present. If the proof is wrong, a message can run in a thread that the user does not see. Each ambiguity keeps
the link stopped: an answer that is too large to read, a fifth thread start in flight, a server event for an
unknown thread, a start on a connection that was replaced.

## Not decided

The shape of the recap request is not known. Until a capture gives it, a recap that succeeds stops the link
until the user sends a turn in the linked conversation. One predicate, `CanvasCodexProxy.isSideThreadStart`,
returns false now; after a capture it can skip the stop for that shape only.

The method name `turn/start` of the Codex 0.178 terminal is not verified. If it is different, recovery by turn
does not occur (the link stays stopped, which is safe). `thread/resume` is verified.

## Alternatives considered

- Ignore each `thread/start`: rejected. A real new conversation (`/new`) would get messages.
- Turn off `auto_recap` for the Ensemble terminal: rejected. Not proven with `--remote`.
- Supervise `codex resume <id>` so the user can go back to the conversation from a new terminal: out of scope
  here. It needs changes in the launcher, the thread preparation and the permission flags.

## Consequences

- A failed recap recovers the link with no user action.
- A successful recap or `/new` keeps the link Disconnected until the user sends a message in the linked
  conversation. The status and the link tooltip say this: "Codex shows another conversation. Go back to the
  linked conversation in this terminal and send a message, or start a new terminal."
- The log shows a link that goes down and up each 30 minutes.

## Revisit trigger

A capture of the Codex 0.178 recap frames, or a Codex release that changes the terminal's thread methods.

## Amendment 2026-12-26: subagents

Codex names a subagent in a `subAgentActivity` item of its parent before the subagent sends an event of its own. The
relay now remembers that thread as expected, so a subagent no longer suspends the link. The limit of remembered threads
is 64, not 8. A request of the terminal for the subagent (for example a turn that the user writes to it) still suspends
the link. See [the note about live sessions](../references/canvas-live-sessions.md).

Added 2026-12-30: a `collabAgentToolCall` item and a `thread/started` with a parent thread name a subagent too.
