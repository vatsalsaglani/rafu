# ADR 0081: A message to an agent makes its link

- **Status:** Accepted (2026-12-29, user direction). Proven by the user with Claude Code and Codex.
- **Date:** 2026-12-29
- **Related:** the record about the session that has the Ensemble link
  ([0074](0074-the-user-decides-which-claude-code-session-has-the-ensemble-link.md)),
  [`../references/ensemble-bridge-resilience.md`](../references/ensemble-bridge-resilience.md).

## Context

An agent that the user started by hand had no message link, so other agents could not reach it. The user does not
want to make links by hand: "if codex thinks it has to send a message it should do it".

## Decision

1. `send_message` to an agent of the same Ensemble with no link makes a message link, sets it live and sends the
   message. It uses the rules and the undo of the tools that make a link and set its
   state.
2. Agent control decides: Off refuses, Ask asks one time for both, Allow runs at once.
3. A link that the user paused stays paused. A link that the user removed, also with Undo, does not
   come back until the user says so. Rafu keeps this in memory only, so it ends when Rafu quits.

## Alternatives considered

- **A link at the start of each agent.** Rejected by the user: the board fills with links that nobody uses.
- **An error that tells the agent to make the link.** That was the state before. Agents gave up or asked the user.

## Consequences

In Allow, agents can reach each other with no step of the user. The link is visible, and the user can pause it.

## Revisit trigger

Agents send messages to agents that the user wants to keep apart.
