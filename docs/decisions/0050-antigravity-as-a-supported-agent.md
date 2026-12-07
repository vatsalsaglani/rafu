# ADR 0050: Antigravity as a supported agent

- **Status:** Accepted (2026-11-29) on the user's direction. Part of it is built on `main`: the roster case, the
  adapter, the `-i` launch form and the folder-trust answer (merge `f7926bd7`), Agent History, resume and handoff
  (merge `29701f41`), and the usage and skills work of merge `82999e76` (the usage run has its own record, 0051).
  **Built later on 2026-11-29:** the activity hooks, the OSC 7501 handler, session end by process exit, the global
  tool-server entry (inert unless three gates hold), `agent_configure` for `agy` (effort in place, model by resume)
  and the official icon; see [`antigravity-activity-and-bridge.md`](../references/antigravity-activity-and-bridge.md).
  **Built on 2026-11-30:** the Up next answers and their answer hook (the `PreToolUse` entry `rafu-answers`; see the
  amendment in the decision about answering agent requests from the Up next row, 0042, section "Built form"). Hand
  tests T-A1 to T-A4 are open (see "Open"). **Amended 2026-11-30** by the decision record about Antigravity
  receiving Ensemble messages (0055): messages no longer only wait; see the amendment at the end. Antigravity as a
  meeting agent is **not** part of this record; it stays a draft.
- **Date:** 2026-11-29
- **Amended 2026-12-07:** Rafu re-points its own tool entry with no review sheet when it names a Rafu app that is gone
  or temporary; Start on Ensemble and a drag of the row arm the folder-trust watch (see the end of this record).
- **Amends in words:** the roster of the decision about external agent CLIs in the Ensemble
  ([`0018-conductor-external-agent-orchestration.md`](0018-conductor-external-agent-orchestration.md)) gets an eighth
  CLI; and the rule "Rafu never answers folder trust" of the decision about live session links
  ([`0026-canvas-live-session-links.md`](0026-canvas-live-session-links.md)) gets one narrow exception for `agy`.
- **Related:** the decision about Agent Terminals ([`0021-agent-terminals.md`](0021-agent-terminals.md)), the
  decision about full access for agents in Ensemble terminals
  ([`0041-full-access-agents-in-ensemble-terminals.md`](0041-full-access-agents-in-ensemble-terminals.md)), the
  decision about pre-approving Rafu's own tools ([`0044-pre-approve-rafu-tools-for-codex.md`](0044-pre-approve-rafu-tools-for-codex.md)),
  the decision about answering agent requests from the Up next row
  ([`0042-answer-agent-requests-from-up-next.md`](0042-answer-agent-requests-from-up-next.md)), the decision about the
  hidden usage run ([`0051-hidden-antigravity-usage-run.md`](0051-hidden-antigravity-usage-run.md)), the notes
  [`antigravity-cli.md`](../references/antigravity-cli.md) and
  [`antigravity-folder-trust-answer.md`](../references/antigravity-folder-trust-answer.md).

## Context

The user wants the Antigravity command line program (`agy`) in each place where Claude Code and Codex are agents:
terminals, Ensemble, usage, Agent History, the notch, the menu bar, widgets and voice.

`agy` copies most of the Claude Code command line. Four facts make it different (all CHECKED live with `agy` 1.5.20
on macOS 27.2):

- It has **no flag for a tool server for one start**. `--settings` refuses the key `mcpServers`. A folder with
  `.agents/mcp_config.json` given with `--add-dir` does not give the tools to the interactive screen: the server does
  not start and `/mcp` shows "No MCP servers configured". Only an entry in the global file
  `~/.gemini/config/mcp_config.json` works.
- Its hooks have **no permission-request event**. A `PreToolUse` hook can hold and deny a tool. It can never approve
  one (`allow`, and `allow` with `permissionOverrides`, still show the question).
- It tells the terminal its state with the escape sequence OSC 7501 (set `AGY_CLI_OSC7501=on`):
  `ESC ] 7501 ; state=<state>[:kind=<kind>]:app=antigravity[:msg=<base64>] BEL`. States seen: `working`, `idle`,
  `done`, `blocked` with kind `auth` or `permission`.
- It has **no variable for a second configuration folder**. One account only.

Two existing rules are touched:

- "Rafu writes no file in an agent's configuration folder without a reviewed, user-approved change."
- The rule that Rafu never answers folder trust (decision about live session links, 0026).

## Decision

1. **Name.** The user-visible name is "Antigravity". The agent name in tools, wrapper scripts and the bridge is `agy`.
   The roster case is `ConductorCLIID.antigravity`, at the end of the list. `antigravity` is accepted as a second
   name in `terminal_create` and in voice. The Gemini CLI (`gemini`) stays a different agent. The roster of the
   decision about external agent CLIs (0018) now has eight CLIs.
2. **Rafu's tool server: one global entry, after a reviewed Connect.** Settings shows the exact change to
   `~/.gemini/config/mcp_config.json` (one `mcpServers` entry: Rafu's command line program with the arguments
   `_canvas-mcp agy`, and no `env` block; the server process inherits the environment of `agy`). Rafu writes it only
   after the user approves the review. Disconnect removes only that entry. The file is merged, never replaced:
   other entries and their content stay. Rafu writes JSON with sorted keys, so key order does not stay. The entry
   name is `rafu` for the release app and `rafu-lightning` for Rafu Lightning, and each app removes only its own.
3. **The entry gives no tools outside a Rafu Ensemble terminal.** The server is active only when all three are true:
   the `RAFU_CANVAS_*` token and socket variables are present; the marker `RAFU_CANVAS_AGY=1` is present (only
   Rafu's `agy` wrapper sets it, for an interactive start); and `RAFU_CANVAS_BRIDGE_CLI` names the same executable as
   the entry. In each other case (a hand-typed absolute `agy`, `agy -p`, the other app variant) the server answers
   `initialize`, gives an empty tool list, and opens no socket. No token is written to disk.
4. **Tool approval.** Ensemble Agent control (Off, Ask, Allow) decides each Rafu tool call. When the entry is
   connected and the user gave no `--settings` of their own, the wrapper passes `permissions.allow` rules
   `mcp(rafu/<tool>)` with `--settings` for that one start. It never writes `~/.gemini/antigravity-cli/settings.json`.
   One constant turns the rules off. UNVERIFIED: that a `--settings` rule removes the prompt, and that a wildcard
   works (hand test T-A1). Until it passes, `agy` asks for each Rafu tool and the user answers.
5. **Activity: a global hooks file, after its own reviewed Connect.** Destination `~/.gemini/config/hooks.json`.
   Rafu adds one named hook (`rafu-activity`, and `rafu-lightning-activity` for Rafu Lightning) with the events
   `SessionStart`, `PreInvocation`, `PostInvocation` and `Stop`, in the **flat** handler form. Only `PreToolUse` and
   `PostToolUse` use the grouped form with `matcher` (the answer hook, see 0042). The helper prints `{}` on every
   path, also on an error, with a time limit of 1 s. It drops `lastUserInput`. There is no session-end event, so Rafu
   ends an `agy` session when the `agy` process is gone; the helper records the process id of the nearest ancestor
   named `agy` (a process name, never a command line). The helper must obey the marker key
   `RAFU_AGENT_EVENTS_IGNORE=1` (the hidden usage run sets it); the helper does not read it yet.
6. **"Needs you" comes from OSC 7501.** Rafu reads the sequence only from the terminal's own output, and only while
   `agy` is the front process. Rafu sets `AGY_CLI_OSC7501=on` in three places: the `agy` wrapper (Ensemble
   terminals), the Agent Terminal specification, and the plain shell environment. The message is decoded with a size
   limit, cleaned like other request text, kept in memory only, and never logged. `blocked:kind=auth` shows once at
   each start, also when signed in; Rafu stores it and shows nothing for it. The message of `done` is the final
   answer text; Rafu never decodes it.
7. **Launch rules.** A first prompt uses `-i <prompt>` (a positional prompt is refused; `CanvasAgentLaunch` is the
   one place that builds the argument vector). Rafu passes no `--mode` unless the user or `agent_configure` asks.
   Rafu never adds `--dangerously-skip-permissions`, `--remote-control`, `remote-control start` or `mic-serve`. The
   Full access switch stays for Codex only.
8. **Model, effort and mode.** Effort changes in place with `/effort <level>`. A model change uses the resume
   strategy: `/exit`, then `agy --conversation=<id> --model <slug>`. A resume always runs **in the folder of the
   session**, because `agy` makes the current folder the workspace (from another folder it asks for trust again).
   The first delivery of `agent_configure` leaves mode out for `agy` (the coordinator may change this). With no hook
   session, the conversation id for a resume comes from the line `agy --conversation=<id>` that `agy` prints when it
   quits; only a line that is new since the quit counts.
9. **Folder trust is answered for terminals that Rafu starts.** `agy` asks "Do you trust the contents of this
   project?" in a new folder. Rafu presses Return once to choose the preselected "Yes, I trust this folder", with the
   same mechanism as the Claude Code channel prompt: a launch record made by Rafu (never an inference from terminal
   text), a bounded watch (at most four samples a second, 60 s), an exact match of the whole dialog as the tail of the
   screen, one key press, one notice on a board. The gates, as built:
   - the Settings switch "Trust the folder automatically when Rafu starts Antigravity" is on (key
     `agents.antigravity.trustFolder`, **on by default** by the user's decision);
   - Rafu's own code started this `agy` (an Agent Terminal specification for Antigravity, or an `agy` launch line
     that an Ensemble tool typed). A hand-typed `agy` is never answered;
   - a terminal that is not on a board (an Agent Terminal tab) is answered, because the user's own action started
     it. On a board, only Agent control Allow answers (Off and Ask do not), as for the channel prompt.
   Rafu never answers the folder-trust dialog of another agent. For Claude Code the rule of the decision about live
   session links (0026) is unchanged: Rafu never answers it.
10. **One account.** The agent-profiles work (0053) shows no profile choice for Antigravity.
11. **Up next answers.** See the amendment of the same date in 0042. Lasting grants stay off. The answer hook now
    exists (built 2026-11-30): a `PreToolUse` entry that prints `{"decision":"allow"}` and never waits; Rafu types one
    digit into the terminal after a check.

## Alternatives considered

- **A tool server for one start through `--add-dir`.** Rejected: FAILED live (the interactive screen had no server).
- **No tool server; a plain terminal agent on the board.** Rejected by the user.
- **A workspace file `<workspace>/.agents/mcp_config.json`.** Rejected: it writes into the user's repository and
  shows as a Git change.
- **Terminal text rules only for state** (as for OpenCode). Rejected by the user: no session identity, no exact state.
- **Pass the trusted folder with `--settings '{"trustedWorkspaces":[…]}'` for one start, and press no key.** Not
  chosen; UNVERIFIED (hand test T-A3). It would be the better design if it works: no screen read, no key press, and
  nothing saved in the `agy` settings. If it works, replace the key press.
- **Never answer folder trust** (the rule before this record). Changed by the user for Antigravity only.

## Consequences

- Rafu will keep two lasting entries in a vendor configuration folder (the tool server and the hooks). Each has a
  review, a Disconnect and a test that a second Connect changes nothing. Both entries are built since 2026-11-29.
- The global hooks file is read by each Antigravity surface (desktop app, editor plugins). The helper ignores an
  event whose `transcriptPath` is not below `antigravity-cli`.
- A slow or broken helper stops each `agy` turn for up to 1 s. The helper must print `{}` on every path.
- **Folder trust is a real trust transition.** A trusted folder lets `agy` load `.agents/hooks.json`,
  `.agents/mcp_config.json` and plugins from that folder, which can run code. With the switch on, a repository that
  the user only opened to read gets this trust when Rafu starts `agy` there. The switch, the notice and the board
  Allow gate are the protection. The Return also makes `agy` save the folder in `trustedWorkspaces`: a lasting entry
  that Rafu causes and cannot remove.
- Rafu Lightning and the release app share `~/.gemini/config`. The entry names above keep them apart.
- If the user turns on Antigravity remote control in an Ensemble terminal, Rafu's tools are reachable from the remote
  dashboard. The documentation must say this.
- An `agy` peer has no channel push. A message waits until the peer calls `receive_messages`; the sender tells an
  idle peer with `terminal_send`. **Superseded 2026-11-30** by the decision record about Antigravity receiving
  Ensemble messages ([`0055`](0055-antigravity-receives-ensemble-messages.md)); see the amendment below.
- `agy` changes fast. Each fact above is for 1.5.20.

## Open

- Hand tests: T-A1 (does a `--settings` rule remove the tool prompt; does `mcp(rafu/*)` work), T-A2 (the exact rows
  of the trust dialog at 80 and 120 columns, and which key accepts), T-A3 (does `--settings` with
  `trustedWorkspaces` skip the dialog and leave `settings.json` unchanged), T-A4 (with the global entry present,
  `agy` outside Rafu shows the server with no tools and no error text). Also UNVERIFIED and first to test: that the
  tool-server process gets the terminal environment in the **interactive** screen (CHECKED in print mode only).
- The plan proposed one more gate for the trust answer: the terminal's folder is at or below a folder that the user
  opened as a Rafu workspace. The code on `main` has no such gate (see the folder-trust note). The user has not
  decided whether to add it.
- The dialog text came from two screenshots. No live hand test of the Return answer is in the handoff.

## Revisit trigger

An `agy` release with a flag for a tool server for one start (then the global entry goes), with a permission-request
hook, with a configuration-folder variable, or with a changed trust dialog or OSC 7501 form.

## Amendment 2026-11-30: Connect and the link reason

The decision that agents and their setup live in the Agents pane
([`0054`](0054-agents-and-their-setup-live-in-the-agents-pane.md)) changes two things here.

1. The Connect for the hooks entry and the Connect for the tool-server entry are one combined Connect in the Agents
   pane (hooks, Rafu's tool entry and skills, one review sheet). Disconnect removes the two entries and leaves the
   skill files.
2. A Disconnected link has a new reason, `tools_not_connected` (`linkReason` in `list_connections`): Antigravity runs in
   an Ensemble terminal and the tool entry is not connected (or names another copy of Rafu). An unknown state never
   gives this reason. Agents must tell the user to connect it in Rafu and must not retry.

## Amendment 2026-11-30: messages reach an `agy` peer without a visit

The decision record about Antigravity receiving Ensemble messages through a turn-end note and an optional typed line
([`0055`](0055-antigravity-receives-ensemble-messages.md)) changes two things here.

1. The consequence "an `agy` peer has no channel push; a message waits; the sender tells an idle peer with
   `terminal_send`" no longer holds. A busy `agy` is told at the end of its turn (a one-shot `Stop` continue with a
   fixed note); an idle one gets one fixed typed line when the user turned that on for the Ensemble, or the user
   clicks "Deliver" on the node, its context menu or the Up next row. The message text still reaches `agy` only through
   `receive_messages`.
2. Decision 5 ("the helper prints `{}` on every path") has one exception: the `Stop` entry runs the helper with
   `--message-note`. It reads the event first and prints `{}` or the fixed continue object; its alarm prints `{}`. An
   older `Stop` entry reads as outdated and the Agents pane offers a reviewed Update.

## Amendment 2026-12-07: Rafu re-points its own tool entry; Start on Ensemble arms the folder-trust watch

Two changes, both on the user's direction of 2026-12-07 and built on `main`.

1. **Exception to "no write in an agent's configuration folder without a reviewed change" (Context, and decision 2).**
   Rafu re-points the `command` of its own tool-server entry with no review sheet, at launch and after "Move and
   Restart", when the entry names a Rafu app that is gone or temporary. All of these must hold:
   - the entry is `mcpServers.rafu` (or `rafu-lightning` for Rafu Lightning, each app only its own name) in
     `~/.gemini/config/mcp_config.json`;
   - the entry is exactly Rafu's: `args` is `["_canvas-mcp","agy"]` and the only keys are `args` and `command`
     (an entry that the user edited stays for the reviewed "Update…");
   - `command` names a Rafu bundle that no longer exists, or one in Downloads, on the Desktop or in AppTranslocation,
     while the running bundle is in none of these places. An entry that names another installed copy that exists is
     left alone.

   Rafu never creates the entry and writes no other part of the file or any other agent file. The write goes through
   the same plan and apply code as Connect (other servers kept, backup, no symbolic link, refusal when the file changed
   after it was read). The record about updates ([`0058`](0058-app-updates-with-sparkle-and-signed-releases.md),
   amendment of the same date) holds the shared rule and the inventory.
2. **A new launch record for decision 9.** An `agy` that the user starts from the Agents pane ("Start on Ensemble" or
   the main Start button with an Ensemble selected) or by dragging its row onto a board now arms the same folder-trust
   watch, as an `agy` line typed by an Ensemble tool does. The advisor's first recommendation was to leave the trust
   question to the user for these starts (the same as Resume in Ensemble); the user decided on 2026-12-07 to arm the
   watch. The switch and the board Allow gate of decision 9 are unchanged by this amendment. A hand-typed `agy` is
   still never answered.

## Related paths

`Sources/RafuApp/Conductor/Adapters/AntigravityAdapter.swift`, `Sources/RafuCore/CanvasBridge/AntigravityTrustPrompt.swift`,
`Sources/RafuApp/Canvas/Integration/CanvasChannelPromptConfirmer.swift`, `Sources/RafuCore/CanvasBridge/`,
`Sources/RafuCore/AgentTracking/`, `Sources/RafuAgentEventHelper/`.
