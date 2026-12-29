# ADR 0075: Replies of agents show above the message field on the board

- **Status:** Accepted (2026-12-28) on the user's approval of the prototype.
  Built on `main`; hand checks open. Amended 2026-12-29 after the first real test
  (messages between agents, the terminal with the keyboard, short requests).
- **Date:** 2026-12-28

## Context

A reply of an agent changed only the tick on its card and the unread count. To
read it, the user had to go to Chat or to the terminal. The board has one message
field (see the record about the board message field and mascot, ADR 0069).

## Decision

Replies show in a stack on top of the board, above the message field. Setting:
Settings > Appearance > "Replies on the board" (`appearance.board.replies`).

- **Flow** is the standard: slips, and one of them can be the open sheet.
- **Slips** is the quiet option: slips only; one opens while the pointer is on it.
- **Off** keeps only the tick and the count.

A missing key means Flow. This is an exception to the rule that a missing key
gives the earlier look (see the record about appearance options, ADR 0068). It has
effect only where the message field or its small button shows. A user who never
turned the field on sees no change.

**Rules.**

- Only an agent that the user addressed since the app started shows replies: from
  the field, from Chat, or typed in its terminal. This also holds in a turn that
  the message of another agent started. Example: the user asks Claude to ask
  Codex; the answer of Claude shows, and no reply of Codex shows. A subagent shows
  none.
- A message that one agent sends to another shows as a quiet slip, in Flow and in
  Slips. Two agents have one slip, with a count and the newest line. Only a click
  opens the messages. The slip leaves after 4 to 8 seconds. At most two are in view,
  and they fold before a reply does. They mark nothing read, are not in the count of
  replies that the user did not see, and VoiceOver does not speak them by itself.
  Rafu shows a message when it is delivered, and only while the board shows.
- An agent whose terminal has the keyboard gets no reply object while the user can
  read the terminal: the middle of its card is in view, and the zoom is 50 percent or
  more (`CanvasTerminalLiveRule.readableScale`). When the user moves the board away
  or makes it smaller, the replies of the last 10 seconds show. Rafu looks at the
  board when a reply comes and when the board rests, not at each step of a move.
- A request of an agent shows after it is open for 0.7 seconds, and the notice about
  messages that wait after 3 seconds. VoiceOver speaks at the same time. A slip that
  shows stays at least 1 second; when its request closes in that second, it has no
  buttons and says "Answered".
- Replies stay in memory only. No reply text goes to a file or a log.
- A reply never takes the keyboard, changes the addressed agent, or changes the
  draft. "Reply to this agent" is the one action that addresses an agent, and the
  user starts it. The text of a reply on the board cannot be selected.
- No menu key answers a request: there is no key for Allow or Deny. A question
  uses the same answer store and views as the card and Chat.
- The question about the Ensemble link (see the record about which Claude Code
  session has the link, ADR 0074) is answered only by its two buttons, "Use New
  Session" and "Keep". Its row also has "Show the card", "Open in Chat" and
  "Later", which do not answer it.
- A reply causes no new draw of a card.
- Flow uses Apple's glass on macOS 26 and later and a SwiftUI material on macOS 15.
  Slips uses the material on each version. The surface is solid while the board
  moves, with Reduce Transparency and with Increase Contrast.
  `CanvasReplyGlass.standard` is the one constant that changes the form. See the
  amendment of 2026-12-28 to the record about the frosted window base (ADR 0038).

## Alternatives considered

- **Only a sheet** (prototype). Rejected.
- **The reply on the card** (prototype). Rejected.

- **Replies of agents that the user did not address, as replies.** Rejected. The
  messages between the agents show the exchange, and a reply stays an answer to the
  user.

## Consequences

- A second surface above the board can be translucent.
- Glass over live terminals, its cost, VoiceOver, a second window, frame rate and
  memory are not checked by hand.
- The slip on the link between two agents is not built.

## Revisit trigger

Revisit if the glass does not show the terminals behind it or does not follow the
shape, or if its cost is too high.

## Related

- Code: `Sources/RafuApp/Canvas/Replies/`
- Reference: [`board-replies.md`](../references/board-replies.md)
- Phase: [`look-and-feel.md`](../plans/phases/look-and-feel.md)
