# Rafu Ensemble tools

All tools come from the `rafu` MCP server. Arguments are JSON objects;
unknown keys are rejected. IDs are the UUIDs that `ensemble_describe`
returns. Results are JSON with snake_case keys.

Risk column: **read** never asks; **edit** asks in Ask mode (the user may
choose "Always for This Ensemble"); **sensitive** asks every time in Ask mode.
**view** changes only what the user sees: it never asks. Off blocks view, edit
and sensitive tools.

| Tool | Risk | Arguments |
|---|---|---|
| `list_connections` | read | — |
| `send_message` | Live link; with no link, edit (Rafu makes the link) | `destination` (@mention or node ID), `text` (≤ 16 KiB) |
| `receive_messages` | read | — (Claude Code, Antigravity and Grok Build only; Antigravity and Grok Build get one message for each call and must call it to read, and Rafu tells them at the end of a turn that one waits; Codex has no inbox: its messages arrive as new turns) |
| `ensemble_describe` | read | `query`? (words; only the nodes that have them) |
| `ensemble_show` | view | `place` (board, chat, panel, panel_closed), `node_id` (not for panel_closed) |
| `ensemble_edit` | edit | `action` (tidy_up, undo, rename), `title` (for rename) |
| `note_read` | read | `node_id`, `offset`?, `length`? (≤ 4000 scalars) |
| `note_write` | edit | `node_id`, `text` (≤ 16 KiB), `mode` (append, prepend, replace, insert_after_heading), `heading`? |
| `note_create` | edit | `title`, `markdown`?, `near`?, `x`?, `y`? |
| `node_create` | edit | `kind` (note, terminal, file, image, web, mermaid, shape, text, service_icon, frame) and per kind: `text`, `path`, `url`, `shape`, `pack_id`+`icon_id`+`label`, `member_ids`; `title`?, `width`?, `height`?, `near`?, `x`?, `y`? |
| `node_update` | edit | `node_id`, `title`?, `x`?, `y`?, `width`? (96–2000), `height`? (64–2000), and for a note `cover`? and `icon`? |
| `node_remove` | sensitive; one question for the whole call | `node_id`, or `node_ids` (≤ 20); not your own node |
| `terminal_create` | edit; sensitive with `agent` or `command` | `title`?, `cwd`? (workspace-relative folder), `agent`?, `command`? (argument array, ≤ 32 items, ≤ 1,024 bytes each), `prompt`? (claude, codex, agy or grok, ≤ 1,024 bytes; claude, codex, agy and grok join message links; agy and grok only after the user connects them in the Agents pane), `model`? and `effort`? (claude, codex, agy or grok), `speed`? (codex only: `default`, `fast` or `ultrafast`, only when the user asks for it), `access`? (codex only: `default` or `full`), `profile`? (claude or codex: the name of one of the user's account profiles, not Codex's `--profile`; without it a new agent of your kind uses your own profile; a different profile always asks the user, also in Allow; `ensemble_describe` lists the names), `link`? (true adds a message link, returns `edge_id` and `mention`), `near`?, `x`?, `y`? |
| `agent_configure` | sensitive; a resume, and an agent in a terminal you did not create, always ask | `node_id`, and `model`?, `effort`?, `mode`?, `speed`? (codex only); `strategy`? (`in_place` for Claude Code and for an agy effort, `resume`), `queue`? |
| `agents_resume` | sensitive; one question for the whole call | `node_ids`? (default: every agent of the Ensemble), `links`? (default true: your message links to them turn Live) |
| `agents_stop` | sensitive; one question for the whole call | `node_ids` (≤ 20), or `all` true; never your own node |
| `agent_read` | edit | `node_id` of another agent; returns the first 8 KiB of its last reply |
| `terminal_start` | sensitive | `node_id`, `start`? (`resume`, `new_conversation`, `shell`) |
| `terminal_send` | Live link, else sensitive | `node_id`, and `text` (≤ 4 KiB) or `command` (argument array) |
| `edge_create` | edit | `from`, `to`, `kind` (relationship, message), `label`? |
| `edge_remove` | sensitive | `edge_id` |
| `link_set_state` | edit | `edge_id` or `all` true, `state` (live, paused) |
| `mermaid_set` | edit | `node_id`, `source` (≤ 16 KiB) |
| `icon_search` | read | `query`, `limit`? (1–50) |
| `frame_create` | edit | `title`, `member_ids` (≤ 100) |
| `diagram_build` | edit | `spec` {`nodes` (≤ 40), `edges` (≤ 80), `frame`?, `direction`?}, and `near`?, `x`?, `y`? for a new diagram, or `frame_id` (no `spec.frame`) to add to a frame |
| `export` | sensitive | `format` (png, pdf, gif), `target`? (board, selection, frame), `frame_id`?, `scale`? (png 0.5–4), `seconds`? (gif 1–10), `fps`? (gif 1–30) |
| `view_render` | edit | `spec` {`root`, `elements`, `state`?} (≤ 48 KiB per call), `title`?, `near`?, `x`?, `y`? |
| `view_update` | edit | `node_id`, and one of `spec`, `patches` (JSON Lines), `reset` (true) |
<!-- rafu:reply-views -->
| `reply_view` | view | `title` and `spec` for a new view in your reply, or `name` with `spec` or `patches` (see the rafu-view skill) |
<!-- /rafu:reply-views -->
| `action_status` | read | `request_id` |

## Limits

- **Typed lines.** Rafu types a launch line, a `command` or `text` into a
  terminal as one line. `command`: at most 32 items, 1,024 bytes per item,
  4,096 bytes for the whole quoted line (quoting can grow it), no control
  characters, never a shell string. `prompt` becomes one item of the launch
  line, so it holds at most 1,024 bytes and its newlines become spaces.
  `terminal_send` `text` holds at most 4,096 bytes. A refused call names the
  limit and the item and leaves no node behind.
- **Long briefs go in a file or a note.** Write the brief, then send a
  one-line prompt or message that names the path or note title and what to do
  with it. `send_message` and note-node `text` hold 16 KiB, `note_write` 16 KiB
  per call, a note 64 KiB.
- **Mermaid.** A diagram renders up to 8000 x 8000 pt (scaled down to a 4 M
  pixel raster); a larger one shows its raw source. `mermaid_set` source holds
  16 KiB. Split big diagrams.
- A note holds at most 64 KiB of UTF-8 text. A board holds at most 100 nodes
  and 200 links.
- Titles and labels: at most 120 characters, one line.
- About 30 changes per minute per agent session; at most 4 questions can wait
  for the user on one Ensemble.
- A question that the user does not answer within 12 seconds returns
  `pending_approval`. It stays open in the Agents panel for 10 minutes.
- Agents change the Ensemble only while it is open in a Rafu window.

## The look of a note

`node_update` `cover`: thread, dusk, field, stitch, weave, yarn, paper, grid,
contour, dawn, ink, mist, the workspace path of a picture, or none. `icon`: the
name of an SF Symbol, one emoji (Rafu puts it first in the `# ` title, and it
wins over a symbol), or none.

## Web pages

`node_create` kind `web` takes an `http` or `https` address on this Mac
(localhost, 127.0.0.1), or an `https` address outside it. For an outside address
Rafu asks the user each time, also in Allow, with no "Always", and Off refuses.
Rafu removes the query, the fragment, and a user name or a password; the rest is
at most 256 bytes. The page can go to other pages of the same site only.
`node_update` does not change an address: add a new node.

## The last reply of an agent

`agent_read` returns `text` (secrets that Rafu knows are removed) and a
`message` with its source: the agent, its program and the time. `truncated` is
true when the reply was longer than 8 KiB. When Rafu does not know the
conversation, ask the agent with `send_message`.

## Terminal results

`agents_resume` returns `agents`, one row for each agent: `node_id`, `title`,
`agent`, `state` (`resuming`, `starting_new_conversation`, `already_running` or
`skipped`), `reason` for a skipped one, and `link` (`live`,
`live_when_connected`, `paused`, `disconnected`, `failed` or `none`). The view
of the user does not move.

`terminal_create`, `terminal_start` and `terminal_send` return `state`:

- `starting` (only `terminal_start`): Rafu starts the agent of the node, with
  its last conversation when it knows one. Wait until `list_connections` shows
  it `connected`.
- `running`: the node's shell is up. For `terminal_create` and
  `terminal_send` Rafu is typing the line (it waits for the shell to be
  ready, up to about 10 seconds, after the reply). Check `ensemble_describe`
  before you report that an agent runs.
- `stopped`: the shell did not start in 2.5 seconds. The line is **queued,
  not typed**; Rafu keeps up to 8 lines per node for 15 minutes and types
  them when the shell starts, by `terminal_start` or by the user. The
  message gives the reason (the node has no shell profile, or a refused
  start) and the next call. Rafu sets no limit on live terminals; an
  Ensemble holds at most 100 nodes of all kinds.

A terminal starts even when the Ensemble is not on screen. When the Ensemble
is on screen, starting moves the user's view to the node (it pans, or zooms in
when the board is zoomed out) so the node shows; the result says so. Results
never repeat the typed line.

`send_message` returns `delivered: true` when Rafu queued the message. It does
not mean the peer read it. `delivered: false` means Rafu holds the message (at
most 8 per peer, 5 minutes) and sends it when it can, so do not send it again.
The result names the cause: the peer is not connected yet, its agent cannot take
messages yet, or the agent refused it while it starts. After 5 minutes Rafu
drops the message and the link shows Failed; `list_connections` shows
`pending` (held messages) and `lastDelivery` (`expired` or `failed`) for each
peer. Wait until `list_connections` shows a started peer `connected` before you
send.

A Disconnected link also has `linkReason`: `agent_not_running`,
`tools_not_connected`, `session_ended`, `conversation_changed` or
`connection_lost`. `tools_not_connected` means the user must connect that agent
in Rafu; do not retry and do not restart the terminal. `conversation_changed`
means the Codex terminal shows another conversation (for example after `/new`).
The link comes back by itself when the user goes back to the linked
conversation in that terminal and sends a message. Do not restart the
terminal; tell the user. `link_set_state` with `live` gives the same reason
when the link does not turn Live.

Codex takes a queued message as a new turn when its current turn ends. If
Codex waits idle at its prompt and does not answer, start it with
`terminal_send`.

A received message begins with "Ensemble message from @name (peer id ...)".
Answer with `send_message` to that `@mention` or peer ID. When you finish the
work, send the result to the sender, unless the message says not to reply.

## Changing a running agent

`agent_configure` changes the model, effort, mode or Codex speed of a claude, codex or agy
agent, also in the middle of its conversation. For an agent in a terminal that
you did not create, Rafu always asks the user. Grok Build has no model change
from Rafu.

- **Claude Code, in place (default):** Rafu types `/model <model>` and
  `/effort <effort>`. Efforts: low, medium, high, xhigh, max, auto. A `mode`
  (default, accept_edits, plan) needs `strategy: resume`.
- **Codex, resume (default):** Codex quits and resumes the same conversation
  with `-c` config. Efforts: low, medium, high, xhigh, max, ultra (Rafu refuses
  one that the model does not have; `ultra` lets Codex start its own subagents,
  so use it only when the user asks for it). Modes: read_only,
  workspace_write, full (see Full access below).
- **Codex speed:** `speed` is `default`, `fast` or `ultrafast`, on
  `terminal_create` and here (always a resume). Use it only when the user asks
  for it: `fast` uses more of the user's Codex usage. "Turbo", "fast mode" and
  "fastest" mean `fast`. `ultrafast` is refused when the Codex model list does
  not have it for the model. Another change keeps a Fast conversation fast.
  Never type `/fast`: it can change the user's Codex settings.
- **Antigravity (`agy`):** an effort change runs in place (Rafu types
  `/effort <effort>`). A model change uses `strategy: resume`: Antigravity
  quits with `/exit` and resumes the same conversation in the same folder with
  `--model`. Efforts: low, medium, high, xhigh, max. No modes: Rafu does not
  change the Antigravity mode.
- **Busy:** while the agent is mid-turn, or waits on an approval or a
  question, the call fails with `agent_busy`. Pass `queue: true` to run it
  when the turn ends (needs agent hooks; one change per node; 15 minutes).
- **Result:** `strategy` (`in_place`, `resume`, `queued`), `confirmed` (the
  terminal, or for a speed the Codex session file, showed the new value), `readback` (the newest lines, scrubbed, at
  most 200 characters). `confirmed: false` means not seen; report it and do
  not retry.
- To start an agent with a model, use `terminal_create` with `model` and
  `effort` (claude `--model`/`--effort`; codex `-m` and
  `model_reasoning_effort`; agy `--model`/`--effort`; grok `-m`/`--effort`, effort low, medium, high or xhigh).

## Full access (Codex only)

`terminal_create {"agent": "codex", "access": "full"}` starts Codex with no
approval prompts and no sandbox. `agent_configure` with `mode: "full"`
switches a Codex agent you started.

- Off by default. The user must first turn on **Settings > Ensemble > Allow
  Full access agents**. While it is off, Rafu refuses the call and names the
  switch. Tell the user; do not retry.
- Rafu asks the user every time, also when Agent control is Allow. There is
  no "Always" for it.
- `access` for another agent is refused. A `command` or `terminal_send`
  text that holds `--dangerously-bypass-approvals-and-sandbox`, `--yolo` or
  `danger-full-access` is refused, and so is a `prompt` that starts with `-`.
  A flag typed into a shell gives no full access: Rafu's launcher removes it
  unless the user approved a full request for that node.
- The node and its Up next row show a **Full access** badge. A saved
  Ensemble never starts it again by itself.

## Placement

Without `x`/`y`, a new node appears to the right of `near` (or of your own
node) and steps down past other nodes. With `x`/`y`, that point is the new
node's centre. `node_update` takes the top-left corner.

A frame fits its members by itself. `node_update` on a frame moves the frame
and its members; its `width` and `height` are ignored.
