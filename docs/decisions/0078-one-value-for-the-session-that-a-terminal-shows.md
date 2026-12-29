# ADR 0078: One value for the session that a terminal shows

- **Status:** Accepted (2026-12-29). Hand checks open.
- **Date:** 2026-12-29
- **Related:** [`claude-resume-background-conversation.md`](../references/claude-resume-background-conversation.md),
  [Ensemble Chat](../plans/phases/ensemble-chat.md), and the decision record about which Claude Code session
  has the Ensemble link ([0074](0074-the-user-decides-which-claude-code-session-has-the-ensemble-link.md)).

## Context

`/resume` in Claude Code can show a conversation that runs in the background. Its process is not below the
shell of the terminal, so the match by process tree stays on the session that the user started. The chat then
followed an almost empty file.

## Decision

1. Rafu keeps **one shared value**: the session that a terminal shows when it is not its own session
   (`AgentShownSessions`). The activity store and the chat signal read it. All other parts read those two.
2. The value comes only from a **strict record** in the file of the start session. Each unknown form gives the
   old behaviour.
3. **No guess** by folder, title or age.

This did not change who has the Ensemble link (ADR 0074). **Changed 2026-12-30:** the shown conversation now gets
the link; see the amendment of ADR 0074.

## Alternatives considered

- **Read the daemon roster or the sessions files of Claude Code.** Not chosen. They are private files of
  Claude Code, and the roster file also holds authentication values.
- **Follow `continued-in`.** Not chosen. In the capture it named a parked copy of the start session, not the
  shown conversation.

## Consequences

- The chat, the state and Resume of a card use the same session.
- The evidence is one capture of one Claude Code version (2.1.358). A new version can change the record, and
  Rafu then behaves as before.
- Only Claude Code has this value. Codex, Antigravity and Grok Build do not change.

## Revisit trigger

Claude Code gives a supported way to ask which conversation a terminal shows, or another program needs the
same value.
