# ADR 0069: The board message field and the board mascot

- Status: Accepted (2026-12-26; built and merged on `main` in Round 2 of the look-and-feel plan;
  hand checks open)
- Date: 2026-12-26
- Deciders: the user (look-and-feel plan, accepted 2026-12-26)

## Context

An Ensemble board had no place to write a message. A person had to open a card, or the Chat screen, to
say anything to an agent. The prototype puts one floating field on the board and a small mascot beside
it. Both touch rules that already exist: processes start only in visible terminals, and an agent request
is answered in one place with one piece of code.

## Decision

1. **One floating message field on the board**, option `board.messageField`, keyboard Control-Command-K.
   It wraps the chat message field; it does not make a second one.
2. **A new agent always starts in a visible terminal card.** The field can send to an agent that runs
   and it can start a new one, but a start makes a terminal node that the user sees and can stop. No
   hidden process. This keeps the rule in [`AGENTS.md`](../../AGENTS.md); the three hidden runs of Rafu's
   own features are not touched.
3. **One mascot, and only with the field.** At most one mascot exists on a board, and it shows only while
   `board.messageField` is on. The stored `board.mascot` choice is kept while the field is hidden and
   comes back with it. It is separate from the notch mascot.
4. **The approval bar on a card uses the same code as Chat and the Up next row.** A request on the board
   is not a second approval path; it reuses the answer path of the record about answering agent requests
   from the Up next row (ADR 0042) and of the Claude Code permission hook.
5. **Allow is one time only.** The Allow button on the card answers the one request in front of the user.
   There is no "always allow" on the board.
6. **The approval bar and the far-zoom agent faces are for every user**, with no option, because they
   show state that a person must see. The model name shows in full or not at all; it is never shortened.

## Alternatives considered

- **Start a new agent with no terminal node.** Rejected: the user could not see it, stop it or read its
  messages.
- **A second approval path for the board.** Rejected: two pieces of code answering the same request is how
  a stale answer reaches a live agent.
- **Allow with memory ("always for this tool").** Rejected: a lasting rule must be a deliberate act, not a
  button on a card.
- **More than one mascot, or a mascot without the field.** Rejected: an endless walk on each card has a
  cost on each card, and the notch pattern already used about 15 % of a processor.

## Consequences

- The field is one more owner of the board files; its lane had them alone.
- The mascot needs the motion level: no loop at rest, it walks to the terminal one time and then sits there and shows
  the state.
- A new approval kind must be added in the one shared answer path, so the board gets it at no cost.
- The far-zoom faces and the approval bar change the board for every user at all defaults.

## Revisit trigger

A second mascot, a start from the field with no visible node, or an approval answer on the board that
does not go through the shared path.

## Related material

- The record about answering agent requests from the Up next row (ADR 0042) and the record about
  appearance options and the three looks (ADR 0068)
- [`canvas-interaction.md`](../references/canvas-interaction.md),
  [`appearance-options.md`](../references/appearance-options.md),
  [`chat-attachments.md`](../references/chat-attachments.md)
- `Sources/RafuApp/Canvas/MessageField/`, `Sources/RafuApp/Canvas/Mascot/`
- The phase document [`look-and-feel.md`](../plans/phases/look-and-feel.md)
