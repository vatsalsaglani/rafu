# Ensemble Chat

Status: in progress. Design saved 2026-12-23. The chat is on `main`; subagent
rows and attachments were added on 2026-12-26 (see "Subagent rows and
attachments"). Frames in the side panel are built and merged on 2026-12-27 (see
"Frames in the side panel"). Hand tests are open.

A chat view of an Ensemble. The same agents, terminals, message links and cards
as the board, shown as conversations. Prototype with sample data:
[`../ensemble-chat/prototype.html`](../ensemble-chat/prototype.html) (open it in
a browser; the striped strip at the top is a mock control, not part of Rafu).
Useful addresses: `#frame`, `#fill`, `#fillgo`, `#empty`, `#board`, `#theme=khadi`.

## Choices the user made

| Topic | Choice |
|---|---|
| Layout | Chat first: one reading column, a panel on the right for cards. |
| View switch | Board / Chat in the toolbar row of the Ensemble tab. In Chat the drawing tools hide. |
| Agent list | A rail of agent icons at the left of the conversation. The Ensembles sidebar keeps Nodes. |
| Agents | One flat list. No "main agent". Each shows who started it. |
| Routing | A message that names an agent goes directly to it. Other messages go to the open agent, which may delegate. |
| Subagents | Subagents of the same program show as steps. Only another program or model family gets its own terminal. |
| Messages between agents | Shown in both conversations, in every direction, with held messages on a paused link. |
| Terminal | Live. Text typed into it also shows in the chat. |
| Cards in replies | Native cards from a JSON spec (the json-render path). |
| Icons and buttons | Rafu's four agent SVG icons, each in the colour of its program (it replaces "one colour", see "Colour and look"). Secondary buttons are icons with tooltips. |
| Add (`+`) | In the toolbar and the rail: agents only. In the right panel: Note, File, Image, Web App, Frame, Diagram. Terminals and shells stay on the board. |
| Right panel | Resizable by dragging its edge; also a full size. |
| Frames | The user can make a frame, draw in it, or ask an agent to fill it. Agents make diagrams only. |
| Diagrams on request | An agent asked in chat to build a diagram uses the Rafu board tools, as in a terminal today. The chat shows the result as a card with Open and Undo. |
| Empty Ensemble | "Start the first agent": program, model, effort, first instruction. |
| Themes | Indigo and Khadi (corrected for contrast), plus three new ones: Moss, Slate, Chalk. |
| Chat history | Read live from the session files. Message text stays in memory, with a size limit, and is never logged. SQLite (the macOS library) holds only an index: session files for each agent, read position, unread marks. No message text on disk. |
| Attachments | Images and any other files, several at once, by paste or drop. The chat sends their paths with a request to read them. |
| First release | All four programs, frames, the three new themes, attachments. |

## Not decided

- Whether `+` starts an agent at once (proposed: yes, options behind a second button).
- Which view a new Ensemble opens in (proposed: the current one).
- The shortcut for the view switch (proposed: Control-Command-B).

Answered with the frames work (2026-12-27):

- An agent adds beside the user's items in a frame. It never changes them.
- The name in the `+` list stays "Frame".

## Effort and lanes

From a read-only review of the code on 2026-12-23. Sizes are relative (S, M, L).
CLI behaviour marked "spike" is not verified and must be captured first.

### Is it only UX and UI work?

No. Transport, approvals, agent start, cards and the live terminal exist. The
chat content does not exist as a live feed:

- Agent History reads a transcript once; nothing follows it
  (`Sources/RafuCore/AgentHistory/`).
- Hooks keep only a short preview of the last reply
  (`Sources/RafuCore/AgentTracking/AgentHookEvent.swift`).
- The message bridge does not keep message text
  (`Sources/RafuApp/Canvas/Integration/CanvasLiveBridge.swift`).

### What exists, by program

| Chat item | Claude Code | Codex | Antigravity | Grok Build |
|---|---|---|---|---|
| Reply text, steps, thinking | Parser, not live | Parser, not live | Parser, not live | Weak transcript |
| Approvals in Rafu | Answerable | Answerable | Folder trust only | Some; no plain Deny |
| Send a message | Typed line | Typed line or queue | Typed line | Typed line when idle |
| Task list, context percent | Missing | Missing | Missing | Missing |

Also missing: a log of messages between agents, a record of who started an agent,
drawing in a frame outside the board, an empty frame, filling an existing frame,
and the view switch. A send on a paused link is refused today, so "held on a
paused link" is a behaviour change. A new bundled theme needs a JSON file, an
enum case and loader in `RafuTheme.swift`, a check in `script/build_and_run.sh`
and the contrast test arguments.

### Spikes first (real sessions on the user's Mac)

| Spike | Unblocks | If it fails |
|---|---|---|
| When each line appears in a transcript during a turn | Transcript as the source of chat content | That program shows the reply only at turn end, as a short preview |
| Whether Grok Build writes a transcript for each session | Grok Build in the chat | State and live terminal only |
| Session identity for Claude Code across `/clear`, resume, compaction | Chat without a hook Connect | Chat needs connected hooks |
| A line typed into a busy agent of each program | Composer behaviour | Rafu holds the message until the turn ends |
| Task-list and token lines in each transcript | Task strip and context figure | No task strip; tokens without a percent |
| How a received Ensemble message shows in a transcript | Removing double entries | Messages show twice |
| A second viewport of one board, clipped to a frame (code only) | Drawing in the panel | A frame opens on the board |

### Spike results, 2026-12-23

Real sessions on the user's Mac: Claude Code 2.1.356 (Sonnet), codex-cli 0.178.0,
agy 1.6.3, grok 2.0.21. One harmless run each. Only the test sessions were read.

| Question | Claude Code | Codex | Antigravity | Grok Build |
|---|---|---|---|---|
| Session file | `~/.claude/projects/<folder>/<id>.jsonl` | `~/.codex/sessions/Y/M/D/rollout-*.jsonl` | `~/.gemini/antigravity-cli/brain/<id>/.system_generated/logs/transcript_full.jsonl` | `~/.grok/agent-host/projects/<folder>/agent-transcripts/<id>/<id>.jsonl` |
| Written during a turn | Yes, block by block | Yes, item by item | Yes, step by step | Yes |
| Line typed during a command | Same turn; the command moved to the background | Same turn | Not tested: the command was already in the background | Held until the turn ended, recorded about 40 s later |
| Line typed while it wrote text | Not tested | Not tested | Held until the turn ended | Not tested |
| Image given as a path with a space | Read; image in the file | Read; image in the file | Read; image in the file | Read; only the read call in the file |
| Thinking text | Blocks are empty | None seen | Present | Mixed into reply text, not marked |
| Task list | No task tool in this session | No plan tool found | `update_steps` | `TodoWrite` |
| Context figure | Tokens, no window size seen | Tokens, window size, weekly limit | Tokens, no window size seen | None |
| Tool results, times | Yes | Yes | Yes | No results; no time field |

What follows for the design:

- A session file can feed the chat for all four programs.
- Replies arrive as whole blocks. No word-by-word text: a 900-word story from
  Antigravity was one line, written at the end.
- The chat must show its own "waiting" entry for a sent message. Only Claude Code
  records that a line is queued.
- Thinking and the task list cannot be promised for every program.
- Images: the composer saves a pasted or dropped image to a file and sends the
  path. All four read such a path, also outside the workspace.
- Rafu's history reader must find Grok Build files under `agent-host/`. The
  location list already names that folder; the live reader must use it.

### Second spike, 2026-12-23: `/clear`, resume, compaction, messages

Same Mac. Claude Code (2.1.357) and Codex (0.180.0) had updated themselves by the
resume step. The first lines typed after `codex resume` were not recorded; a later
start worked. The cause is not established.

| Question | Claude Code | Codex | Antigravity | Grok Build |
|---|---|---|---|---|
| After `/clear` | New file, new session id; a `derived-from` record named the old id (see the note) | New file, new id; the old id is not in it | New folder, new id; the old id is not in it | New folder, new id; the old id is not in it |
| Resume | Same file, same id, lines appended | Same file, same id, lines appended | Same conversation, lines appended (third spike) | Same id, lines appended (third spike) |
| Compaction (`/compact`) | Same file; `compact_boundary` record and a summary as a user line | Same file; `compacted` record | Not tested | Not tested |
| Message from another agent | User line marked `isMeta`, `origin` = channel `rafu` | User line that starts "Ensemble message from" | Result of the `receive_messages` tool | The `receive_messages` call only; the message text is not in the file |

What follows:

- Correction: in the Claude Code test, `/clear` came after `/compact`, and the
  record looks like a product of the compaction. It is not proven for `/clear`
  alone. The chat takes Claude Code's session id from the hooks.
- The live reader must follow a change of session id after `/clear`. It cannot
  read the link from the file for any of the four programs with certainty. It needs the
  program's hook, or must watch the session folder for a new file from the same
  terminal. Which of the two works for each program is not yet tested.
- The reader must label an agent message by these four forms, and must not show
  it as the user's own text. For Grok Build the incoming text comes from the bridge log.
- After compaction the old lines stay in the file. The chat must not show the
  summary as a user message.

### Third spike, 2026-12-23: Antigravity and Grok Build sessions

The running process shows which session it holds, also after `/clear`:

- **Antigravity:** the process keeps `conversations/<id>.db` open (`lsof`). After
  `/clear` it held both the old and the new one; the newest is current.
- **Grok Build:** `~/.grok/active_sessions.json` lists `pid`, `session_id` and
  `opened_at`. After `/clear` the same pid had two entries; the newest
  `opened_at` is current.

So Rafu can link a terminal to its session by the agent's process id, with no
hook. Hooks of both programs also send a session id (code reading, not tested).
Resume (`agy --conversation=<id>`, `grok --resume <id>`) keeps the id.

Grok Build writes a turn to its file when the first reply block is ready, not
when the line is sent (about 8 s in one run). Once, after `/clear`, the file
stayed empty for about 50 s and only the first of two typed lines was in it. The
cause is not established. The chat must show a sent message before the file
does, and must cope with a line that the program never records.

Still not tested: the same process-id link for Claude Code and Codex, and
Antigravity and Grok Build compaction.

### Frame in the side panel (code reading)

Feasible, size L. A second copy of the board view does not work: viewport,
selection, drawing tool, undo and the live-content owner live on the board
object. The design is to move the board surface into its own view that takes a
viewport from its host, filtered and clipped to one frame, with tools keyed by
presenter. A frame's members are an explicit list, an empty frame is valid in
the model, and adding members after creation does not exist yet
(`addFrameMembers` and a `frame_id` argument for the agent tools are new).
The risk that only a prototype settles: the 29 direct reads of the board
viewport, key handling between two surfaces, and drawing performance.

### Frame prototype result, 2026-12-23

Branch `worktree-agent-a02df02b75800782c` (throwaway, not merged). One frame draws
in a second surface 420 pt wide with its own viewport and the Pen tool. 16
viewport reads changed. Checked by tests and an offscreen render only; no stroke
was drawn by hand.

The real lane must fix:

- A stroke and its frame membership are two edits, so undo takes two steps.
- Selection and edit requests are shared: a stroke in the panel becomes the board
  selection, and a board shape's label editor can open in the panel.
- The link-delete key monitor does not check focus: Delete in the panel can
  delete a link that is selected on the board.
- A note in edit mode on the board can take the focus back.
- Panel state must be per surface, not per board id.

A board holds at most 100 cards. Debug, offscreen, 100 cards: board pan 12.6 ms
median with the panel closed, 14.2 ms open. This does not prove smooth drawing.

Hand test by the user, 2026-12-23 (screen recording, debug build): drawing feels
smooth; strokes show on the board at once; a stroke past the border grows the
frame and the board view does not move. The status bar memory figure rose from
about 177 MB to 273 MB during the session; measure it in the real lane against
the idle budget. Links changed their route around new strokes; whether the board
does this without the panel is not checked. Scroll, pinch, undo and keys were not
checked from the recording.

The user also confirmed: scroll, pinch zoom and undo work in the pane. Redo
(Command-Shift-Z) does not work there; the cause is not checked. Add it to the
fix list above. The user approved the fan-out of all lanes on 2026-12-23.

Frames stays size L, in two parts: (1, M) panel with drawing tools, one-step
undo, state per surface, key fix; (2, M) select, move and edit in the panel,
empty frame, agent fill tool. Part 1 can ship alone.

### Fixes after the first real try, 2026-12-23

- **Start, Stop and Remove.** The agent header, the context menu of the agent
  rail and the Ensemble menu have them. A stopped agent also has a Start button
  beside the "Not sent" line. Stop closes the terminal after the usual question;
  the node stays. Remove uses the popup of the board.
- **Names.** A node that has the title "Terminal" shows the name of its program
  in the chat. A new agent from the chat gets that name as its title, so its
  `@name` is different too. Older nodes keep their title and their `@name`.
- **A start that did not work.** The chat keeps the last 16 starts in memory
  (never saved, never logged). When the terminal is not running, did not take the
  line, or shows no agent after 90 s, the chat says so in place of "No messages
  yet" and shows the first instruction. It shows only while the conversation has
  no item. It cannot tell why: Rafu does not read the terminal output.
- **No start line into a live shell.** "Start again" shows only when the terminal
  is stopped or gone. In a live shell the program can wait at a question that
  Rafu cannot see, and a typed line would answer it.
- **Start resumes the last conversation** (changed on 2026-12-23; before, each
  Start was a new conversation). Rafu keeps the last session of each node and
  program in the index, also with Chat closed. "Start New Conversation" is a
  separate item. When a resume does not work, Rafu types nothing more and holds
  the messages. Decision record: an explicit Start resumes the last conversation
  ([`0065`](../../decisions/0065-an-explicit-start-resumes-the-last-conversation.md)).

### A stopped agent after Rafu starts again, 2026-12-23

- **Its last conversation shows.** When the user selects an agent that does not run, the chat reads its newest session
  from the index, and at most two sessions before it. It reads the files one time, with no file watch and no process
  (`ChatFileSourceFactory(follows: false)`). The header gets the model. When the agent continues the session, the feed
  goes on after the last line. The separator between two sessions says "Session started", because the index does not
  know if it was `/clear`.
- **Start continues it** also with no resume pointer, for Claude Code, Codex, and Antigravity with one workspace
  folder. Rules: decision record 0065 (an explicit Start resumes the last conversation).
- **Parked.** Grok Build: its transcript has no folder, so Start is a new conversation. Antigravity with two or more
  workspace folders: nobody knows in which one it started, and a wrong one makes it ask for trust. The unread badge of
  a stopped agent that the user did not open: the read mark loads with the conversation, and Rafu does not read the
  file of each agent for a badge.

### Second round of fixes, 2026-12-23

- **Paste wrapper.** Claude Code 2.1.357 records a long paste as
  `<pasted_content id="X">` … `</pasted_content id="X">`, with the id also in
  the closing tag. The reader removes only this exact form. With the tags the
  text did not match the chat copy, so the message showed two times.
- **Antigravity 1.6.3 asks for approval of `rafu-wait-messages`** when it starts
  the command with `BypassSandbox`. Version 1.5.32 did not ask. The turn stops at
  that question. Antigravity gives Rafu the state but no request, so the chat
  shows a card with the open step and "Open terminal", and no Allow or Deny.
  Parked: a permission rule for that one command. It needs a test on 1.6.3 first.
- **Order.** Each message that the session file does not have is at the time of
  its send, also a held or a waiting one.
- **Steps.** A group closes when a reply follows it; the user's choice wins. A
  `send_message` step hides when a "Sent to" card shows the same text.
- **Names.** The board file keeps the card of the agent that started a node
  (`agentCardID`, optional). A new agent node with no title gets the name of its
  program, also from the board and from `terminal_create`. Old nodes keep theirs.
  Such a node keeps that name on the board, in place of the live task title that
  a node called "Terminal" shows.
- **Deliver.** A Deliver to Grok Build can fail some seconds after the click. The
  card now shows the reason. The screen rules did not change.

### Model, effort and tokens, 2026-12-23

- **Header.** Line one: program, model, effort and who started the agent. Line two: input, output and cache of the
  last model call (Grok Build: of the last turn), and for Codex the part of the context. The tooltip has the full
  figures. No program gives a total for the conversation. "in" is input that did not come from the cache.
- **Change.** The menu below the message field changes the agent that gets the message, also one that another agent
  started. Claude Code changes in place. Codex, and a model of Antigravity, restart and continue the conversation:
  Rafu always asks first. A busy agent with hooks gets the change when its turn ends, and the user can cancel it.
- **Stopped agent.** The menu keeps a choice for the next start of that node ("Opus at next start"). Nothing starts.
  The next Start, send or "Start New Conversation" types it one time. A start that types nothing keeps it. It is in
  memory only. The "Default model" item clears it.
- **Grok Build** shows its values, but its menu is off: a change would change the default of all sessions.
- Rules: [`agent-cli-commands.md`](../../references/agent-cli-commands.md) and
  [`grok-build-cli.md`](../../references/grok-build-cli.md), items 29 and 30.
- Not checked by hand: a live change in each program, and what `/effort` does to the Antigravity slug.

### Model and effort picker, 2026-12-23

- One popover, `RafuModelPickerPopover`, takes the place of the menus in the chat, the start form and the Agents pane.
  `ModelPickerValues` has its rules and `ChatAgentSettingsActions` still makes each change.
- Compact form (user direction, 2026-12-25): 248 pt wide, one line for each model, and one effort slider below the
  list for the highlighted row. The highlight starts on the current model, or on the choice that waits. The slider
  applies when the pointer lets go, because a change can ask for a restart. `auto` is a button, not a stop. The search
  field shows only for more than 10 models.
- Slider look (2026-12-25): a 22 pt track with a gradient of the agent tint, "Faster" and "Smarter" below its ends, and
  small glowing squares. The squares are drawn at 12 frames each second, only while the popover is open. They stay still
  with Reduce Motion, and Increase Contrast has none.
- Codex speed (user request, 2026-12-25): one row below the slider with a bolt, "Fast", the words of the Codex model
  list and a switch; three steps when the model has Ultrafast too. It applies like an effort click. Down goes to it after
  the last model; Left/Right set it and Return applies it. The header and the chip show a "Fast" tag from the session
  file. The Agents pane has no default speed: it needs its own saved setting. Facts:
  [`agent-cli-commands.md`](../../references/agent-cli-commands.md).
- Antigravity has one row for each base model ([`antigravity-cli.md`](../../references/antigravity-cli.md)). A full
  Claude id shows on the row of its alias ("Running as claude-sonnet-5-6"). An unlisted model keeps its own row.
- Up/Down: model. Left/Right: effort, not applied yet. Return: applies the two in one change. Escape: closes. A click
  applies at once. The picker stays open after a click only when nothing restarts and the model has an effort to set.
- Motion is for the pointer only: slider to a step 160 ms, thumb 1.12 while held, chip label 160 ms, press 0.97.
  Keys are immediate. Reduce Motion keeps only fades.
- The chat hides a line of a Codex reply that is only `::name{...}` (a directive for Codex's own app), outside a code
  block. The stored events keep it.
- Not checked by hand: the popover in the app, Full Keyboard Access and VoiceOver.

### Subagent rows and attachments, 2026-12-26

Built, on `main`:

- **Subagent rows** for Claude Code (also nested), Codex, Antigravity and Grok
  Build: one row for each subagent, a group header with counts, the last 40 steps
  when a row is open. Rafu reads a subagent file only while a view shows the
  conversation, and follows at most three working ones (plus open rows). A
  working one shows as stopped when the session ends. Facts and limits:
  [`chat-subagent-records.md`](../../references/chat-subagent-records.md).
- **Images and files:** paste, drop or the paperclip; up to 10 files; one typed
  line of at most 4,096 bytes. Dropped files stay in place; pasted pictures are
  saved in the app data of Rafu. Facts:
  [`chat-attachments.md`](../../references/chat-attachments.md). Decision record:
  Rafu saves pasted chat pictures in its app data
  ([`0067`](../../decisions/0067-chat-pictures-in-app-data-and-typed-paths.md)).
- **Codex link:** the relay keeps the message link when Codex starts subagents
  ([`canvas-live-sessions.md`](../../references/canvas-live-sessions.md)).

Verification: format lint clean. The parallel and `--no-parallel` test runs pass,
with the counts 1,777 and 5,882 in each mode. Rafu Lightning was rebuilt and
runs.

Open:

- Model change for Grok Build from the chat.
- Hand tests in the running app: a real paste, a drop from Finder, a send to a
  running and to a stopped agent, VoiceOver, input methods.
- macOS 15.

### Frames in the side panel, 2026-12-27

Built and merged on `main`, in two parts:

- **Draw** (commit `9c7d803a`, merge `66842825`). The `+` list of the panel has
  Note, File, Image, Web Page, Frame and Diagram. The panel has the drawing tools
  of the board, the icon library, Fit and full size, its own viewport and its own
  selection. Each edit is one undo step in the history of the board. Redo
  (Shift-Command-Z) now works, also on the board.
- **An agent fills a frame** (commit `3cfbfd45`, merge `d370b90b`).
  `diagram_build` takes `frame_id`. The agent adds beside what is in the frame.
  The chat shows the question and then a result card. The voice can also fill a
  frame, but it makes no card.

What differs from the mock:

- The approval is above the composer.
- The `+` list says "Web Page" in place of "Web App".
- Links are dashed curves.
- There is no "History of this item".

Facts and limits: [`canvas-interaction.md`](../../references/canvas-interaction.md)
(the panel) and [`canvas-diagrams.md`](../../references/canvas-diagrams.md)
(the agent fill).

Verification: on `main` with the two parts, format lint is clean, the build
passes and 136 focused frame and chat tests pass. Before its merge, each part
passed its own parallel run (drawing: 1,777 + 6,319 tests; agent fill: 1,783 +
6,318 tests). The agent fill part also passed its `--no-parallel` run. The full
test suites on `main` with the two parts have not run.

Open hand checks (the running app and a real agent are not checked):

- In the panel and on the board: draw, scroll, pinch, Undo and Redo.
- The full flow with Claude Code, Codex, Antigravity and Grok Build, with Agent
  control on Ask, Allow and Off.
- The message shows one time and without the ID.
- VoiceOver on the new cards.
- Large text sizes on the new cards.
- Memory while you draw.
- A note in edit mode on the board must not take the keyboard back from the panel
  (seen in the prototype, not checked again).

The other fault of the prototype is gone in the code: Delete in the panel removes
only the items of the panel's own selection, and never a link that is selected on
the board.

Open problem: the memory of the board view grows while it scrolls.

### Colour and look

- Claude Code has its own orange, `#D97757`. The other marks take theme colours:
  Codex `info`, Antigravity `remoteIndicator`, Grok Build `violet`. `violet` is a
  new optional theme token; a theme without it gets a default.
- A mark that does not reach 3:1 on the editor background is mixed toward the
  text colour until it does. In Khadi this makes Claude's orange a little darker.
  A state word has its colour only at 4.5:1. A word or a glyph always says the same.
- Gradient lines are in two places only: the composer in focus and a card that
  waits for the user. No blur and no material.
- Increase Contrast or Reduce Transparency: solid, thicker lines, no light at the
  top and no tinted fills. Reduce Motion: no motion.
- The code is `ChatStyle.swift` and `ChatAgentTint.swift`; `ChatStyleTests` checks
  the contrast in the ten bundled themes.

### Lanes

Land first (coordinator, one Opus implementor): a provider-neutral chat event
model and source protocol with capability flags in `Sources/RafuCore/EnsembleChat/`,
the Board/Chat value on the Ensemble tab, and the two decision records below.

| Lane | Delivers | Needs | Size | Model |
|---|---|---|---|---|
| Attachments | Paste or drop files and images in the composer; bounded storage and clean-up; send the paths | Chat interface, live feed | S | Sonnet |
| Live feed | Bounded, incremental events for each terminal; SQLite index | Contract, first three spikes | L | Opus |
| Chat interface | Rail, column, composer, routing, steps, approvals, empty state (on fixture data) | Contract | L | Opus |
| Bridge log and send | Message log, hold on pause, user send, creator records | Contract, busy-agent spike | M | Opus |
| Side panel | Cards and terminal in a resizable panel | Contract | M | Opus |
| View switch | Toolbar switch, hidden tools, menu and key | Contract | S | Sonnet |
| Themes | Moss, Slate, Chalk | Nothing | S | Sonnet |
| Cards in replies, task strip, context | Second round | Live feed, Chat interface | M | Opus |
| Frames | Frame in the panel, fill tool | Frame spike | L | Opus |

Live feed, bridge log and side panel need both test modes.

### First release

Decided by the user on 2026-12-23.

- Claude Code, Codex, Antigravity and Grok Build.
- View switch, agent rail, replies and steps, composer with `@name`, approvals,
  messages between agents, live terminal, resizable right panel with cards.
- Frames: make, draw, and ask an agent to fill one.
- Moss, Slate and Chalk.
- Attachments: paste or drop any mix of files and images. The composer sends one
  message that asks the agent to read the listed paths. A pasted picture with no
  file is saved first (bounded storage, cleaned up).

Later: cards in replies, task strip.

Checks still open inside the first release:

- Frames are size L. The frame prototype runs first; it can change the date.
- Antigravity and Grok Build: resume and the session link after `/clear` work by
  process id (third spike). Grok Build can be late to write its file.
- Attachments: closed on 2026-12-26. All four programs read a picture with a
  PDF, and eight mixed files in one line
  ([`chat-attachments.md`](../../references/chat-attachments.md)). The longest
  tested line was 513 bytes; a line near 4,096 bytes was not tested.

### Decisions and risks

- **Privacy rules change.** Chat reads transcripts live and keeps message text in
  memory only, bounded, never logged; the SQLite index has no message text. The
  user accepted this on 2026-12-23. Two decision records.
- **Hooks.** Chat for Claude Code may need the user to connect hooks.
- **Weaker programs.** Antigravity and Grok Build may show less than the others.
- **Version drift.** Each transcript format is private to its program and can
  change with an update.
- **Memory.** Each conversation needs a hard item limit to stay in the idle budget.

## Close a tab of the side panel (2026-12-29, user request)

Each tab except the message links has a close button: always on the open tab, on hover on a tab that shows its name.
Close hides the tab and keeps the card on the board. The menu at the end of the tabs lists the closed tabs, and any
other way to open the card brings its tab back. The right-click menu also has Close Other Tabs and Remove from the
Board… (the same question as on the board). Delete closes the open tab when the tabs have the keyboard. The closed
tabs are kept for each board as card IDs in `ensembleChat.closedTabs`. Picture:
`docs/plans/look-and-feel/comparisons/chat-panel-close-tab.png`.

## Tags, voice, links and views in replies (2026-12-30)

| Part | State on `main` | Still needs a live test |
|---|---|---|
| Files as tags, `[Image 1]` ([ADR 0067](../../decisions/0067-chat-pictures-in-app-data-and-typed-paths.md)) | Built | The new line in Claude Code, Codex, Antigravity, Grok Build |
| Voice in the message field ([ADR 0035](../../decisions/0035-voice-through-gpt-live.md)) | Built | A real microphone and the voice service |
| `rafu` blocks, looks, choice drafts ([ADR 0079](../../decisions/0079-views-in-chat-replies.md)) | Built; on for all | Passed by the user, 2026-12-30 |
| Rich views with `reply_view` ([ADR 0080](../../decisions/0080-rich-views-in-chat-replies-made-with-a-tool.md)) | Built; on for all | Passed by the user, 2026-12-30 |
| Closing rules, Settings delete button, board line, instructions for rich views | Built; on for all | Passed by the user, 2026-12-30 |
| Link after `/resume` | Built; the user passed the test | Resume after a stop |

Facts: [`chat-reply-views-and-message-field.md`](../../references/chat-reply-views-and-message-field.md).

## Shared pictures and files, step one (2026-12-30)

Built and on `main` at commit `a2ab265b`: the chat shows the pictures that Claude Code shares with `SendUserFile`, as
rows that keep their shape, with cards for files that are not pictures, a "Shared files" tab in the side panel with
zoom and a slider for a comparable pair, the Show / Always Show buttons, and Settings ▸ Ensemble ▸ Pictures in Chat to
see and remove the allowed folders. Facts and limits:
[`chat-shared-files.md`](../../references/chat-shared-files.md); decision record about Chat showing a local picture
that an agent shares ([ADR 0082](../../decisions/0082-chat-shows-local-pictures-that-an-agent-shares.md)), whose
points 3 and 5 were corrected to the built rules.

Open for a next step: the same for Codex, Antigravity and Grok Build through one block kind in the reply; Quick Look;
previews of PDF, CSV, Markdown, source and video; adding a shared file to the board. Not checked yet: the real app
with a real conversation, VoiceOver, a trackpad pinch, a second window, an SSH workspace.

Test gate on `main`: serial 1,994 and 7,131 tests pass. Parallel, with the Mac awake, 1,994 pass and 7,130 of 7,131
pass; the one failure is a board note-menu test that is not understood and was not changed
([`time-sensitive-tests.md`](../../references/time-sensitive-tests.md)).

## Resume into a background conversation (2026-12-29, user report)

The chat now follows the conversation that the terminal shows after `/resume` in Claude Code, and reads only the last 32 MB of a large session file at first; hand checks are open ([note](../../references/claude-resume-background-conversation.md), decision record about the session that a terminal shows, [ADR 0078](../../decisions/0078-one-value-for-the-session-that-a-terminal-shows.md)).

## A message goes when Claude Code's input box shows (2026-12-31)

Built and merged on `main`: a chat message to Claude Code goes as soon as its input box shows, and a message that waits
says why ([note](../../references/canvas-live-sessions.md), the section of 2026-12-31; amendment of the same date to the
decision record about Ensemble live session links, [ADR 0026](../../decisions/0026-canvas-live-session-links.md)).
Open: the resume question was never recorded. No test result for this change is recorded here.

## A file opens beside the chat, in its own format (2026-12-31)

Built and merged on `main`: a click on a file in Ensemble Chat (a link in a reply, a file row of a view) opens it in
one tab beside the chat. From the Ensemble board, a link still opens in the editor. Facts and limits:
[`chat-shared-files.md`](../../references/chat-shared-files.md); amendment of the same date to the decision record
about Chat showing a local picture that an agent shares
([ADR 0082](../../decisions/0082-chat-shows-local-pictures-that-an-agent-shares.md)).

Tests: 210 focused tests passed on the joined tree. Not checked by hand: a real click, VoiceOver, a second window,
PDFKit's own drawing, memory. Limits: SVG shows as text; UTF-16 text shows as "other"; a table does not keep its
scroll place on Back; with more than one folder, "Edit" goes to the line only for the first folder.

Also merged (2026-12-31): the reader of `rafu` blocks repairs clear layout faults, and a relative path finds its file
in a Git worktree. Not proved: a click in the running app, and the shell folder with a real Antigravity or Grok Build
agent.

## An agent corrects a broken view, and text selection in replies (2026-12-31)

Self-correction: at `Stop`, Claude Code, Codex and Grok Build get one note about a `rafu` block that Rafu cannot draw;
the button "Ask to fix" does the same by hand (decision record about an agent that corrects its own view,
[ADR 0084](../../decisions/0084-an-agent-corrects-its-own-view-that-rafu-cannot-draw.md);
[note](../../references/chat-view-self-correction.md)). Open: the full loop in the running app, and the live check of
Grok Build. If that check fails, remove Grok Build from the automatic check.

Text selection: the TextKit 2 text view (still off) and the typed quote line are on `main`. The selection bar, the
comment card and the quote rows are being built (decision record about read-only TextKit 2 reply text and typed quotes,
[ADR 0085](../../decisions/0085-chat-replies-are-read-only-textkit-2-text-and-a-quote-is-a-typed-tag.md)). The typed
line passed a live test with the four programs.

## Sounds and videos play in the chat (2026-12-31)

Reviewed and merged on `main`: a shared sound plays in a list in the reply, and a shared video plays in the side panel,
only on a press. Facts and limits: [`chat-shared-files.md`](../../references/chat-shared-files.md); decision record
about Chat playing a local sound or video that an agent shares
([ADR 0087](../../decisions/0087-chat-plays-a-local-sound-or-video.md)). Not tested: real sound and video in the
running app, VoiceOver, a second window, a real external volume, iCloud files, macOS 15. Open: a Markdown picture link
to a video still shows "Picture: tour.mp4". No test counts for this change are recorded here.
