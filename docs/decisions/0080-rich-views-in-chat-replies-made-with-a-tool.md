# ADR 0080: Rich views in chat replies made with a tool

- **Status:** Accepted (2026-12-30, the coordinator for the user). Built. **On for all users**
  (`CanvasAgentTool.offersReplyView`): the user tested views from Claude Code, Codex, Antigravity and Grok Build in
  Rafu Lightning, and said yes for the next release on the same day.
- **Date:** 2026-12-30
- **Related:** [0079](0079-views-in-chat-replies.md), [0036](0036-generated-views-on-the-ensemble-board.md),
  [`../references/chat-reply-views-and-message-field.md`](../references/chat-reply-views-and-message-field.md),
  [Ensemble Chat](../plans/phases/ensemble-chat.md).

## Context

Tabs, a sortable table, a chart or a form need more than a `rafu` block. The JSON of such a view must not be in
the reply.

## Decision

1. The tool `reply_view` takes a title and a spec and gives a short random name. With the name, it takes a new
   spec or patches.
2. The agent writes a `rafu` block of kind `view` with the title and the name.
3. **The copy is the proof.** Only the app writes it, after validation (`ChatViewStore`, under
   `Application Support/<app>/ChatViews`, folders 0700, files 0600). Rafu does not read the spec from a tool
   record of a program.
4. A name works only for the board, the terminal and the conversation that made the view. The caller gives the
   place; no argument can. One answer covers each failure to find a view.
5. Limits: 40 views for one terminal, 200 changes for one view, 64 MiB and 2,000 files, 90 days after the last
   change. One view: 32 KiB, 80 elements, depth 8, 100 repeat rows.
6. No approval in Ask or Allow. Agent control Off refuses. "Views in replies: Off" refuses. A voice call cannot
   use it. A view changes nothing on the board, so it has no undo step.
7. The chat has its own catalog: no `Dialog`, `Drawer`, `Popover`, `Carousel`, `Image`, `Figure`, `Mermaid`,
   `CardLink`, `TerminalStatus`, `AgentStatus` or `IconLibraryIcon`; no password input; no `watch`; no
   `focus_node` or `open_url`. `open_file` and `draft_answer` run only from a press.
8. The answer of a form becomes a draft that Rafu writes. Only the user sends it. It refuses an `@name` and an
   `@` before a path.
9. Text of an agent loads no picture. (2026-12-30: [0082](0082-chat-shows-local-pictures-that-an-agent-shares.md) permits a
   local picture that an agent shares with an explicit act.)
10. A view closes when the user sends a message to the agent, the agent makes a newer view, the conversation
    changes, the agent stops or Rafu quits. A closed view cannot change.

## State on `main` (2026-12-30)

- Built: the store, the tool action, the catalog, the row, the draft and the "sent" state of a form, the closing
  rules, deletion (with the Ensemble, for one view, and all in Settings, page Ensemble), the line on the board, the
  instructions and the skill text.
- **One switch** (`CanvasAgentTool.offersReplyView`) controls the tool, the instructions for the `rafu` blocks and
  the marked part of the skill files. It is on in the release and in Rafu Lightning. Installed skills from an older
  version show "Needs update" in Settings; until the update, the instructions of the tool server still name the tool.
- A reply that the user types directly in the terminal closes no view. After a restart, a sent form shows its start
  values, because Rafu does not save the values of a form.
- For a release with the switch off: hide the row "Saved views" in Settings, and take the page out of What's New.

## Alternatives considered

- **Extend `view_render`.** Rejected: a board tool makes a card, an undo step and an approval.
- **Read the spec from the session file.** Rejected: four private formats, and Grok Build records no tool result.
- **SQLite or the board file.** Rejected: the index holds no content and a board file can be shared.

## Consequences

- Text of an agent stays on disk on this Mac for up to 90 days.
- A state seed of a spec can hold text that no control shows, and `draft_answer` reads the state. The text shows
  in the draft before Send (accepted risk).

## Revisit trigger

Live tests show that a program cannot pass a large spec, or that agents often write no block.
