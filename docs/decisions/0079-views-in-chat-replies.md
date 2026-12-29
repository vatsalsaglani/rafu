# ADR 0079: Views in chat replies

- **Status:** Accepted (2026-12-29, user direction). Source and unit tests. **Not proven with a real agent.** Agent
  instructions do not name the block yet.
- **Date:** 2026-12-29
- **Related:** the decision record about generated views on the board
  ([0036](0036-generated-views-on-the-ensemble-board.md)), the record about rich views made with a tool
  ([0080](0080-rich-views-in-chat-replies-made-with-a-tool.md)),
  [`../references/chat-reply-views-and-message-field.md`](../references/chat-reply-views-and-message-field.md),
  [Ensemble Chat](../plans/phases/ensemble-chat.md).

## Context

A reply of an agent is Markdown. Facts, test results and steps are hard to scan in it. The session file of the
program is the only source of the chat, and the terminal shows the same text.

## Decision

1. An agent writes a fenced block with the word `rafu` in its reply. Rafu draws it as a native view.
2. Nine kinds: `facts`, `tests`, `steps`, `files`, `compare`, `chart`, `timeline`, `choice`, `link`. A tenth word,
   `view`, names a rich view of record 0080.
3. The agent chooses the look with an optional word: `tint`, `card` or `flat`. With no word it is Tint. The user
   setting "Views in replies" (Agent decides, Tint, Card, Flat, Off) wins over the word.
4. A block that breaks one rule stays text, with the reason. Rafu does not repair and does not guess. An unknown
   kind or look word also breaks a rule.
5. A view starts nothing. A link or a file acts only after a click, with the path rule of the chat.
6. A choice writes a draft in the message field. Only the user sends it. A send by voice does not send it.
7. An answer refuses an `@name` (the chat sends a message to the agent that its text names) and an `@` before a
   path (a program can read that as a file to attach).
8. Above the board message field, a block shows as plain text.

## Alternatives considered

- **A JSON spec in the reply.** Rejected: about two times the bytes for the same facts, one long line in the
  terminal, and one missing bracket loses the view.
- **One grammar for each kind.** Rejected: nine grammars to teach and to test for the same size.
- **A tool call for each view.** Not used for the simple kinds. The block needs no tool and no approval.

## Consequences

- Text of an agent becomes interface. This is a trust boundary.
- The limits are in the reference note.
- An older Rafu shows a block as code.
- The instructions for agents stay as they are until live tests with Claude Code, Codex, Antigravity and Grok
  Build pass. Without them an agent does not know the grammar.

## Revisit trigger

A program changes the text of a block, or agents often write wrong blocks.
