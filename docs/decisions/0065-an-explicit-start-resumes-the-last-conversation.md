# ADR 0065: An explicit Start resumes the last conversation of an Ensemble agent

- **Status:** Accepted (user request, 2026-12-23). Source and unit tests; hand checks open (see "Open").
- **Date:** 2026-12-23
- **Amends:** the decision record about full access agents in Ensemble terminals
  ([0041](0041-full-access-agents-in-ensemble-terminals.md)): `codex resume <thread UUID>` no longer skips the grant.
  The decision record about a Codex link that recovers on its bound conversation
  ([0062](0062-codex-link-recovers-on-its-bound-conversation.md)) kept a supervised `codex resume <id>` out of
  scope; this record adds it.
- **Related:** the Terminal Group decision (explicit start, no process restoration,
  [0023](0023-terminal-groups-and-saved-layouts.md)), [`agent-history.md`](../references/agent-history.md),
  [`codex-full-access.md`](../references/codex-full-access.md),
  [`grok-build-cli.md`](../references/grok-build-cli.md),
  [`ensemble-chat.md`](../plans/phases/ensemble-chat.md).

## Context

The user closed Rafu, or closed an Ensemble, and started an agent again. The agent had a new conversation. The board
file knows only which program a node was added for. The user wants the last conversation to go on.

## Decision

1. **Nothing starts when a board opens.** Start on the board or in Chat, or a message that the user sends to a stopped
   agent, continues the last conversation. `terminal_start` of an agent still starts only a shell.
2. **Rafu keeps one pointer for each board, node and program** in its own index (`agent_resume` in
   `EnsembleChat/index.sqlite`, schema version 2): session id, folder, agent profile id, time. No message text. It is
   not in the board file: that file can be shared, and an id is of use only on this Mac. The recorder works with Chat
   closed. A session with no file (no message yet) does not replace the pointer before it.
3. **Rafu continues a conversation only when each fact agrees**: a safe id; the saved folder is in the workspace and is
   the folder where the shell starts; the same agent profile; no terminal in any window shows it; its file is there.
   If one fact does not agree, nothing starts and the notice says which one. With no pointer, Rafu looks one time at
   the newest session of the node in the chat index (`chat_session`). It continues that one with the same checks, but
   only from recorded data: the folder that the program wrote, and the agent profile whose folder has the file. Claude
   Code and Codex record the folder. Antigravity counts only with one workspace folder. Grok Build counts since
   2026-12-28: its folder comes from the `meta.json` of the session, and an empty session does not count.
   Else Start is a new conversation. Rafu does not save this pointer; the recorder does when the program runs.
4. **One line for each Start**: `claude --resume <id>`, `codex resume <id>`, `agy --conversation=<id>` or
   `grok --resume <id>`, with no model, effort, mode or access option. One exception: a model or an
   effort that the user chose in Chat for the next start goes on that one line (not for Grok Build). When the program is not in front 8 seconds after
   the line, or it quits at once, Rafu says so and types nothing more. It never starts a new conversation by itself.
   Messages that wait stay held.
5. **"Start New Conversation" is a separate item** on the card, in its menu, in the Ensemble menu and in Chat. It
   forgets the pointer. The row stays with an empty session id, so that the chat index does not bring the old
   conversation back after Rafu starts again.
6. **Codex resumes with its link.** The launcher binds `codex resume <thread UUID>` to that thread on its private
   server, the same as a thread that Rafu makes. When the app refuses the bind, Codex does not start. `--last`, a name,
   no id, `fork` and the user's own `--remote` stay unlinked. A permission option also stays unlinked, because Codex
   refuses it on a remote resume; the launcher prints one line that says so.
7. **Full access.** The resume line never has the bypass flag. A Codex conversation keeps its own access, so the badge
   stays and the button says "Resume Codex (Full access)".

## Alternatives considered

- **The pointer in the board file.** Rejected: a copied or shared board would carry ids of another Mac.
- **Resume when a board opens.** Rejected: it breaks the rule that the user starts each process.
- **`--continue` or `--last`.** Rejected: two nodes in one folder would get the same conversation.
- **A new conversation when a resume fails.** Rejected: the user would not see that the old one is gone.
- **One pointer for each node.** Rejected: one use of a second program would lose the conversation of the first.

## Consequences

- A copy of a board has a new id and so no pointer. Two live terminals do not share a conversation: Rafu checks the
  terminals of all windows and holds a claim during a start.
- An Ensemble from before this change has no pointer until its agents run one time. The chat index gives one for the
  agents that a chat showed.
- Claude Code needs its activity hooks: without them Rafu does not know its session id, and Start is a new
  conversation.
- The model change of a Codex agent also uses `codex resume <id>`, so that agent now keeps its tools, messages and
  approval cards. A change to `read_only` or `workspace_write` does not, and the result says so.
- `codex resume <thread UUID>` with the bypass flag now needs the grant of the app. `codex resume --last --yolo` is
  still the accepted gap.
- When Rafu cannot read its index, it knows no pointer and Start is a new conversation.

## Open

Hand checks: a Codex agent that resumed sends and gets a message, uses a Rafu tool and shows an approval card; Claude
Code with a large or old conversation can ask a question before it continues; Antigravity starts its wait task again;
`~/.grok/config.toml` does not change.

## Revisit trigger

A program that changes its resume command, a Codex release that accepts permission options on a remote resume, or a
program that can continue one conversation in two terminals.
