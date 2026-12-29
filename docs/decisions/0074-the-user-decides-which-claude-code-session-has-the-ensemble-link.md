# ADR 0074: The user decides which Claude Code session has the Ensemble link

- **Status:** Accepted (2026-12-28). Source and unit tests; hand checks open (see "Open").
- **Date:** 2026-12-28
- **Related:** the decision record about live session links
  ([0026](0026-canvas-live-session-links.md)),
  [`ensemble-bridge-resilience.md`](../references/ensemble-bridge-resilience.md),
  [`ensemble-canvas.md`](../plans/phases/ensemble-canvas.md).

## Context

One terminal has one place for a linked agent. A Claude Code session that the user moves to the background goes on
as a new process with a new session id (observed on 2026-12-28: `claude --session-id <new> --fork-session --resume
<old file>` under the Claude Code daemon). The old process still holds the place. Thus Rafu refused the session that
the user works in, and no tool call of that session worked.

## Decision

1. When a second Claude Code session asks for a place that a live Claude Code session holds, Rafu opens **one
   question** for the terminal, as a notice with the reason "Ensemble link".
2. **"Use New Session"** gives the place and the waiting messages to the new session at once. The old session does not
   get the place back until the terminal starts again.
3. **"Keep"** ends the questions until the terminal starts again. The new session gets a text that says the user kept
   the link.
4. **No answer changes nothing.** The old session keeps the place. The question closes by itself when the session that
   asks goes away or stops asking, or when the place is no longer held.
5. **Only the two buttons answer.** No agent tool, voice command or Agent control setting answers the question.
6. **Limit:** only Claude Code against Claude Code. Each other pair is refused as before, and Codex routes do not
   change.

## Why Rafu has no automatic rule

A Claude Code that an agent starts has the same shape as a moved session.

- Process ancestry also passes a nested `claude` in a shell of the agent, which has the terminal's token.
- The shape of the background host also passes a background session that the agent starts.
- The session id changes at the move, so the same id is no proof.
- "The old session made no call" is also true while the old agent waits for a nested one.

## Alternatives considered

- **The new session takes the place by ancestry or process shape.** Rejected: a nested agent could take the link and
  the messages of the user's agent.
- **The newest session always wins.** Rejected for the same reason.
- **Keep refusing.** Rejected: the user had no way to move the link without a new terminal.

## Consequences

- **Messages wait while the question is open.** Neither session takes them.
- The question also shows for a nested `claude`. Its text names the two cases.
- Messages that the old session took before the question do not move.

## Open

Hand checks: move a session to the background, reconnect, select "Use New Session" and call a tool; start a nested
`claude` and select "Keep".

## Amendment 2026-12-30: the conversation that the user opened with `/resume`

Decisions 1 and 5 have one exception. When the user's own `/resume` shows another conversation in a terminal
([ADR 0078](0078-one-value-for-the-session-that-a-terminal-shows.md)), the helper of that conversation gets the link
and the waiting messages with **no question**. Conditions: Rafu verifies the process of the helper and its parent
Claude Code; exactly one terminal shows that conversation; the place is not held by another program. When the
terminal no longer shows it, the link goes back. Other sessions of that terminal get a text and no question in that
time. The proof is the record in the session file, not process ancestry or shape, so the reasons below stay true.

## Revisit trigger

Claude Code gives a proof that one session continues another, or another program shows the same move.
