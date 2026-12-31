# ADR 0079: Views in chat replies

- **Status:** Accepted (2026-12-29, user direction); amended 2026-12-31. On for all, and the user passed the test on
  2026-12-30.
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
4. Rafu repairs a layout fault where the meaning is clear. It never guesses the meaning. A block that it cannot read
   safely stays text, with the reason (see the amendment of 2026-12-31).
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
- An agent knows the grammar only from the instructions of Rafu.

## Revisit trigger

A program changes the text of a block, or agents often write blocks that Rafu refuses.

## Amendment, 2026-12-31: the reader repairs clear layout faults

**Reason:** agents made small mistakes, and the user saw source text.

**Decision:** the reader repairs a layout fault where the meaning is clear. It never changes or guesses the meaning.
It lists each repair in `ChatViewBlock.repairs` (cases only, no text of the agent). The source button always shows the
original text. Examples: several rows in work in `steps`; test counts in the title; an absolute path, `~/`, `file:` or
`path:12` in `link` and `files`; a bar at the end of a row; signs such as a tick; a row with no mark; wrong capital
letters; too many or too few cells; a `chart` with two units becomes `facts`.

**Still refused,** because a guess could mislead the user:

- No kind, or an unknown kind.
- A `choice` with no question, fewer than 2 answers, wrong or repeated ids, or two recommended answers.
- A `compare` where each row has more cells than the head.
- One count given two times.
- `http:`, `javascript:` and `data:` links.
- Control characters, more than 4,096 bytes, no end line, or a fence that is not at the left edge.

## Amendment, 2026-12-31: the agent can correct a block that stays refused

Rafu can ask the agent one time to write a refused block again, and the chat then shows the new block in its place. See
the decision record about an agent that corrects its own view
([0084](0084-an-agent-corrects-its-own-view-that-rafu-cannot-draw.md)).
