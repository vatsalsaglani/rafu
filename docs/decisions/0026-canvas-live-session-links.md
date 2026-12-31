# ADR 0026: Live session links on Canvas

- Status: Accepted through the user's explicit direction, 2026-10-18.
- Supersedes ADR 0025's restriction that all relationships are visual only.

## Decision

Any two Canvas nodes can have a relationship. A new link between terminal nodes
permits messages in both directions between their live Claude Code or Codex
sessions. Other node types remain labeled relationships; a file, app, or shell
is not an agent message endpoint. No file text or app capture is sent by a link.

There is no separate Agent card, task form, role selection, or Start Run action.
The user starts a normal Canvas terminal and types `claude` or `codex`. Private
shell startup files add wrappers for these commands without changing the user's
shell configuration. The wrappers preserve the visible interactive CLI and its
authentication and approval controls. They do not start inference themselves.

Claude uses its supported MCP channel interface. Codex uses a private app-server
for the same visible TUI, and queues messages to that server's exact thread.
For a new plain Codex launch, the supervisor creates and names an empty thread,
then opens that exact thread in the visible TUI. This starts no model turn.
A private TUI transport stops the link before a conversation change reaches
Codex. The terminal still works, but its link needs a new terminal after `/new`,
resume, fork, or another thread becomes visible to the transport. Explicit
resume/fork launch forms cannot yet establish a safe live link. Sessions started
without the bridge need a new prepared terminal launch. Provider
consent and unsupported versions remain visible, not silently bypassed.

A private, same-user launcher socket carries bounded messages. A random token
binds each terminal lifetime; a separate client identity binds each MCP process.
The app checks current Canvas membership and live edges on every send. There is
no terminal-output scraping, synthetic typing, hidden replacement conversation,
permission relay, or inference credential storage. An agent sends a message by
calling a tool; ordinary output is never automatically forwarded.

Each terminal inbox holds at most 16 messages of at most 16 KiB. The app allows
at most 20 sends per minute. Pause or removal prevents future sends and drops
undelivered Claude messages for that edge. A message already accepted by a
provider cannot be recalled. Queued delivery is not a model acknowledgement.

Saved links restore paused. Runtime tokens, message bodies, thread identities,
server endpoints, and enabled state are not part of Canvas persistence. Existing
Ensemble runs keep their independent run and worktree controls.

## Consequences

Provider launch adapters are version-dependent and need direct verification.
Claude custom channels currently require its visible development-channel consent.
Codex needs a private server because MCP config overrides do not use its shared
daemon. These servers are tied to the terminal process, with bounded shutdown.
See `docs/references/canvas-live-sessions.md` for verified interfaces and limits.

## Link resilience and off-screen edits (2026-10-22)

By the user's explicit direction, links must keep working while the Ensemble is
not on screen and while the screensaver runs. This amendment changes three
parts of the decision above.

**Suspension scope.** Suspension applies to one route, not for ever to the
terminal capability. The Codex supervisor sends a `release` operation after its
visible TUI exits, which clears the route and the suspension. A `bind` from a
new supervisor endpoint replaces a route that is dead, stale, released, or
suspended; it is still refused while a live agent holds the route. A normal
Ctrl-D exit therefore no longer needs a new terminal: the user runs `codex`
again. The MCP bridge also stays alive through a lost launcher link and
reconnects with bounded backoff instead of exiting.

**Off-screen mutation.** Mutating tools need an Ensemble that is open in the
workspace, not an Ensemble that is on screen. Notes, nodes, edges, diagrams,
frames, and export apply while the tab is not selected. (Superseded on
2026-11-12, see the last amendment below: tools that start a terminal no
longer need the Ensemble shown.) Off-screen edits in Allow mode apply
without the user watching; they stay undoable and recorded.

**Power.** While a terminal holds a live, non-suspended agent route, the app
holds a `ProcessInfo` activity with
`.userInitiatedAllowingIdleSystemSleep`. It stops App Nap, sudden termination,
and automatic termination. It never prevents idle system sleep or display
sleep, so the user's power settings still decide when the Mac sleeps.

See [`../references/ensemble-bridge-resilience.md`](../references/ensemble-bridge-resilience.md).

## Named peers (2026-10-18)

The user requested names and `@mentions` for multiple terminal sessions. Card
names define readable aliases in the bridge tools; exact card UUIDs remain the
routing identity. Alias lookup is restricted to current authorized peers and
rejects ambiguity. Native CLI input and file mention controls remain owned by
the CLI. No terminal text is intercepted to implement routing.

## Rafu voice typing (2026-11-07)

Rafu voice acts for the user, so it may type into any terminal card on the
board after the user's consent: a Confirm card in Ask mode, or Allow. MCP
agents keep the rule that they type only into terminals they created or over
a live message link. See [ADR 0035](0035-voice-through-gpt-live.md).

## Amendment (2026-11-07): Rafu answers its own development-channel dialog

The user asked for an automation that selects "yes" when Claude Code shows
"Loading development channels" in an Ensemble terminal in Allow mode. Rafu
starts Claude with `--dangerously-load-development-channels=server:rafu`, so the
dialog appears on every start. This amendment allows one keypress for that one
dialog. The decision above still holds: no terminal text is intercepted to
implement routing, and the amendment does not change tool permissions.

Rules:

- Gates: Rafu's own launcher started this Claude with the Rafu channel flag
  (a `launch` bridge request over the terminal's private token, never an
  inference from output); the Ensemble's Agent control is Allow; and Settings ▸
  Ensemble ▸ "Confirm Rafu's development-channel prompt automatically" is on
  (default on).
- Watch: at most 60 s after the launch (30 s until the 2026-11-09 amendment
  below), at most four samples a second of the visible rows only. No timer runs
  after the window. One attempt per launch.
- Match: the exact dialog for the single channel `server:rafu` with option 1
  selected. Any other channel, extra entry, selected option, or dialog gives no
  match. Folder trust, MCP consent, and tool permission prompts are never
  answered. (One exception since 2026-11-29, for Antigravity folder trust only:
  see the last amendment.)
- Action: exactly one Return through the existing terminal input path, then a
  visible board notice. If the dialog stays 2 s, Rafu stops and tells the user
  to answer it.
- Terminal content is read for this match only. It is never logged, stored, or
  sent anywhere.
- Token holders: an agent in the terminal can read the private token, so
  (1) a `launch` request is refused while a Claude client is bound and fresh on
  that terminal (the `register` freshness rule, 15 s), and (2) the matcher needs
  the "Enter to confirm" row to be the last non-empty row of the sample. An
  agent therefore cannot open or replace a watch for its own Claude, and dialog
  text it prints above a tool-permission prompt does not match.
- If the folder-trust dialog comes first and the user takes more than 60 s, the
  window ends and the channel dialog is not answered.

Amendment, 2026-11-09: the watch window is 60 s, not 30 s. In a live test the
dialog went unanswered in Allow mode with no notice; a slow Claude start or a
folder-trust dialog first can use most of 30 s. The watch now logs, with states
only, whether it started and why it ended (`docs/references/canvas-live-sessions.md`,
"Diagnostics"). All other rules stand.

Amendment, 2026-11-12: the user still had to answer the dialog in Allow mode:
"if the user has selected allow on top right we should just by ourselves 'select
yes' to communication channels and not wait for the user at all. Same goes in
voice as well." The one-keypress rule stands. Four parts of the rules above
change; where they differ, this amendment wins:

- **Gates are read at every sample, not once at the launch.** The watch always
  starts at a recorded launch. While the board is Off or Ask, or the setting is
  off, it reads nothing from the terminal, presses nothing, and looks again once
  a second. If the user switches the board to Allow later in the window, the
  watch answers a dialog that still waits. Before, a launch in Ask or Off never
  started a watch, so a switch to Allow after the start did nothing. The board is
  looked up by terminal at every sample, so a terminal moved to another Ensemble
  uses the new board's Agent control. The window is still 60 s from the launch.
- **The footer is not part of the match.** The dialog must still be the tail of
  the screen: after the selected `❯ 1. I am using this for local development`
  row come only blank rows, the `2. Exit` row, and at most a key-hint footer
  (`Enter to confirm · Esc to cancel`, or any row made only of `<Key> to
  <action>` parts). Claude Code builds that footer from its active key bindings,
  so its words can change; the old rule that the last row must say "Enter to
  confirm" could stop the match. Text below the dialog, such as a tool-permission
  prompt or agent output, still gives no match. The `Channels:` list also ends at
  the first option row, so a layout with no blank row still parses.
- **The folder-trust dialog extends the window.** While Claude's folder-trust
  dialog ("Quick safety check", "Yes, I trust this folder") is on screen, the
  60 s window restarts at every sample, up to 600 s after the launch. Rafu never
  answers that dialog; the user does. This replaces "the window ends and the
  channel dialog is not answered" for a slow answer.
- **Voice.** Rafu voice starts Claude with `terminal_create`, which makes an
  ordinary terminal card and types `claude` into it. The `claude` wrapper sends
  the same `launch` request, so the board's Agent control decides. Voice has no
  allow/ask setting of its own, so no new setting is added: Settings ▸ Ensemble ▸
  "Confirm Rafu's development-channel prompt automatically" and the board's Allow
  apply to Voice-started terminals too. In Ask, Voice's spoken yes confirms the
  action, not Claude's dialog; the dialog waits for the user.

The diagnostics now log at notice level, so they persist; before, info-level
lines were not kept and a failed run left no evidence. They still hold states
only. See `docs/references/canvas-live-sessions.md`.

## Cross-reference (2026-11-10): `agent_configure`

The MCP server `instructions` string gained one sentence about `agent_configure`. It adds no bridge operation. The
tool is `sensitive` (like `terminal_send`), keeps the creator rule, and always asks for a resume; see the ADR 0035
amendment "`agent_configure`" and
[`../references/agent-cli-commands.md`](../references/agent-cli-commands.md).

## Cross-reference (2026-11-08): view tools

The MCP server `instructions` string gained one sentence about `view_render` and
`view_update`. It adds no new bridge capability and no new permission rule; both
tools follow the same Off / Ask / Allow rules as the other edit tools. See
[ADR 0036](0036-generated-views-on-the-ensemble-board.md).

The bridge gains one operation, `launch`, sent by the `claude` wrapper before it
replaces itself with Claude. Existing operations and their shapes are unchanged.
See [`../references/canvas-live-sessions.md`](../references/canvas-live-sessions.md).

## Amendment (2026-11-15): the Codex relay survives a dropped TUI connection

The user saw Codex in an Ensemble terminal print "Reconnecting to server…" and
then "Reconnect failed". The relay stopped listening after the first accept, and
nothing restored the link after a drop. This amendment changes the suspension
rules above for Codex.

- The relay listener lives for the whole supervisor run. One TUI connection is
  active; a newer connection replaces it without counting as a loss. A failed
  connection closes only itself.
- A connection failure still suspends the route at once with reason
  `transportLost`. A new bridge operation, `resume`, clears it. The relay sends
  `resume` once per connection, when the reconnected TUI sends a request with
  `params.threadId` equal to the bound thread. The app clears the suspension
  only for provider codex, the same endpoint, the same thread, and reason
  `transportLost`; it refuses every other case.
- A changed conversation (`sessionChanged`) is final: it is never resumed, and
  an explicit `sessionChanged` overrides an earlier `transportLost`.
  Superseded on 2026-12-16 by the decision record about a Codex link that
  recovers on its bound conversation
  ([ADR 0062](0062-codex-link-recovers-on-its-bound-conversation.md)): a
  changed conversation recovers with proof that the terminal shows the bound
  thread again, and the app accepts `resume` for it. The override rule stays.
- The relay removes the compression offer from the forwarded upgrade request,
  because its frame checks need a plain-text stream.
- Security: any same-user process that reaches the 0700 relay directory can
  replace the active connection. Each connection gets the full frame checks.

Evidence, limits and open questions:
[`../references/ensemble-bridge-resilience.md`](../references/ensemble-bridge-resilience.md),
"Codex relay reconnect (2026-11-15)".

## Amendment (2026-11-12): agent starts without a visible card, and messages to a starting peer

By the user's direction ("until the user starts the terminal it doesn't start
that has to be updated"; "the edges go failed"). This amendment changes two
parts of the "Link resilience and off-screen edits" section above.

**Start without a card view.** The clause "Tools that start a process ... still
need the Ensemble shown, because a terminal card starts its process only
through its view" is superseded. A permitted start (Allow, or Ask after the
user approved) starts the node's shell whether or not the Ensemble is on screen.
When no card can host the terminal (the board is behind another tab, or the
window is hidden) Rafu starts the same Terminal Group pane itself and creates
its terminal view without placing it in a window, so the shell runs. A card that
is shown later reuses that view. The invariant stays: a process starts only in a
terminal node that exists on the board, visible there, and recorded in the
Agents panel; the node need not be on screen. No lease is taken and the user's
view and focus do not move. ADR 0025's presentation lease is unchanged: it
governs which surface shows the view, not whether the process runs.

**Held messages.** A message sent over a Live link to a peer that is still
starting is held, per target terminal, at most 8 messages for 2 minutes, and is
delivered in order when the peer's client registers (or, for Codex, when its
thread and route are known). It no longer turns the link Failed. A Codex
`queue` refusal within 45 seconds of the client connecting is retried every 3
seconds. Failed now means a real failure: a message the peer never took in 2
minutes, a refusal after the start-up window, a full inbox, or the send limit.
A quit agent, a suspended route and a plain shell are not "starting": their
senders still get an error. Held messages are never saved or logged and a
paused or removed link drops them.

The agent guidance (MCP instructions, `rafu-ensemble` skill) tells agents to
start a peer, wait until `list_connections` shows it connected, and then send
the next message. The start prompt is a launch argument typed with the launch
line, so it is already ordered before any channel message.

## Amendment (2026-12-31): a chat message goes when Claude Code's input box shows

A chat message of the user to a new Claude Code waited for the whole 60 s watch, because the watch ended early only
when Rafu itself answered the channel warning.

**Not changed.** With Agent control Ask or Off, or with the setting off, the watch reads nothing and answers nothing.
There is no new automatic answer.

**Changed.** Where these differ from the rules above, this amendment wins.

- **The chat may read the screen too, on each of these boards.** It reads the visible rows of a Claude Code terminal,
  in memory only, only while a message of the **user** waits, and only until the first turn after the start (or until
  Rafu typed a message). It looks for the input box or for a known start question (the channel warning, the folder
  question). It never logs or keeps the rows. This widens "Terminal content is read for this match only".
- **The 60 s watch ends early** when the input box stays for 1 s. If the channel warning shows, the warning wins. The
  watch still reads only while its gates are open.
- **The 15 s refusal after a restart in the same terminal ends at once** when the kernel proves (process id and start
  time) that the old Claude Code ended. A Claude Code that runs keeps its place, so an agent cannot open a new watch
  for itself.

Screen form, waiting reasons and limits:
[`../references/canvas-live-sessions.md`](../references/canvas-live-sessions.md), "2026-12-31: a chat message waits
for the input box of Claude Code".

## Amendment (2026-11-29): Rafu answers the Antigravity folder-trust dialog

On the user's direction. The rule "Folder trust ... prompts are never answered" and the sentence "Rafu never answers
that dialog; the user does" stay true for **Claude Code**. For **Antigravity** (`agy`) there is one narrower
exception, in the decision about Antigravity as a supported agent
([`0050-antigravity-as-a-supported-agent.md`](0050-antigravity-as-a-supported-agent.md), decision 9). Rafu presses
Return once on "Do you trust the contents of this project?" to choose "Yes, I trust this folder", only for an `agy`
that Rafu's own code started (a launch record, never an inference from terminal text), only while the Settings
switch is on (default on), and, on a board, only with Agent control Allow. It never answers this dialog for a
hand-typed `agy`, and never answers the folder-trust dialog of another agent. It uses the same bounded watch as the
channel prompt above. Details: [`../references/antigravity-folder-trust-answer.md`](../references/antigravity-folder-trust-answer.md).
