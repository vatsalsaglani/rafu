# ADR 0060: Grok Build receives Rafu's tools and Ensemble messages

- **Status:** Accepted (2026-12-07). Built on branch `grok-wp4-ensemble` and combined on branch `grok-integration`.
  Hand checks are open (see "Open").
- **Date:** 2026-12-07
- **Related:** the decision record about Antigravity receiving Ensemble messages
  ([`0055-antigravity-receives-ensemble-messages.md`](0055-antigravity-receives-ensemble-messages.md)),
  which this record copies; the decision record about Antigravity as a supported agent
  ([`0050-antigravity-as-a-supported-agent.md`](0050-antigravity-as-a-supported-agent.md)); the
  decision record about the Ensemble board and agent control (0035); the decision record about
  agents and their setup in the Agents pane (0054).

## Context

Grok Build (`grok` 2.0.13) has no channel push. A tool server cannot start a turn. The tool server
child of `grok` gets a minimal environment and does not inherit the Ensemble token, but a value in
the entry's `env` table is expanded from Grok's own environment. A `Stop` hook can continue a turn.
Grok reports its state on OSC 7501 (`state=<s>[:kind=<k>]:app=grok[:msg=<base64>]`) only after the
terminal answers its query `ESC ] 7501 ; ? BEL`, which it sends about 0.2 s after start. At exit it
sends `state=clear` with no app.

## Decision

1. **Tool entry.** After a reviewed Connect in the Agents pane, Rafu writes one table
   `[mcp_servers.rafu]` (Rafu Lightning: `rafu-lightning`) in `<grok home>/config.toml`. The table
   names Rafu's command line tool (`_canvas-mcp grok`) and passes four values by reference:
   `${RAFU_CANVAS_TOKEN:-}`, `${RAFU_CANVAS_SOCKET:-}`, `${RAFU_CANVAS_BRIDGE_CLI:-}` and
   `${RAFU_CANVAS_GROK:-}`. The file never holds a token.
2. **Inert outside Ensemble.** The server gives tools only when the token, an absolute socket path
   and the marker `1` are there, and the bridge program named in the environment is the program that
   runs. Only Rafu's `grok` wrapper in an Ensemble terminal sets the marker, and only for an
   interactive start when the entry reads as connected. In each other start the server lists no tool
   and opens no socket. The fourth value (the bridge program) keeps the release entry inert in a
   Rafu Lightning terminal, and the reverse.
3. **Narrow writer.** Rafu has no TOML library. It appends, replaces or removes its own block and
   changes no other byte (CRLF files stay CRLF). It refuses a file that it cannot reason about
   (multi-line strings, a second header, a dotted or inline entry, a sub-table away from its table,
   a command path with `"`, `\`, `$` or a control character) and shows the manual
   `grok mcp add … -e 'NAME=${NAME:-}' …` command. Rafu does not run `grok mcp add`.
4. **The form that Grok writes reads as connected.** `grok mcp add` rewrites the whole file: it drops
   every comment, writes `args` on several rows, adds `enabled = true` and moves `env` to a
   `[mcp_servers.<entry>.env]` sub-table. The status read accepts that form. The launch repair after
   an app move changes only a block whose text is exactly the block that Connect wrote.
5. **No prompt for Rafu's own tools.** The wrapper adds `--allow 'MCPTool(<entry>__<tool>)'` for each
   Rafu tool, unless the user gave an allow rule (`--allow`, `--allowedTools`, `--allowed-tools`).
   It never adds a mode flag.
6. **Turn-end note.** Rafu's `Stop` hook entry prints `{"decision":"block","reason":…}` only for a
   real turn end, in an Ensemble terminal, when a one-shot marker for that terminal exists. The text
   is fixed and holds no message text. The bridge writes and clears the marker for a `grok` peer as
   it does for an `agy` peer.
7. **Typed line.** When a message waits and Grok is idle, the Deliver action types one fixed line on
   a user click. Deliver needs: status idle or done from a Grok report, the empty-prompt screen rule,
   no key in the quiet time, and `grok` still in the foreground. **Amended 2026-12-07:** the
   automatic line (the Ensemble switch, the same eight checks as for Antigravity) is now on for Grok
   Build too. It was held until the idle screen rule was checked on more screens. A second capture
   round with `grok` 2.0.13 (plan mode, keyboard focus in the scrollback, the todo pane, the Agent
   Dashboard, the folder-trust dialog, the shortcuts and `/` menus, typed text, widths from 40 to 100
   columns) made the rule stricter: the hint row must be exactly `Shift+Tab:mode │ Ctrl+x:shortcuts`
   (and a bracket tag), and a `[stop]` spinner row rules out the idle prompt. Details in
   [`grok-build-cli.md`](../references/grok-build-cli.md). **Amended 2026-12-16:** for verified `grok` versions
   the line first goes as one queued turn through Grok's own daemon socket, and the typed line is the fallback
   (the decision record about the Grok Build reminder through its private local interface,
   [ADR 0063](0063-grok-build-reminder-through-its-private-local-interface.md)).
8. **One switch for both agents.** The Ensemble switch "Tell an idle agent when a message waits
   (Antigravity, Grok Build)" covers both agents. The stored key (`tellsIdleAntigravity`) does not
   change, so a saved board keeps its value.
9. **Query answer.** Rafu answers the OSC 7501 query in each terminal. The answer has no data. Rafu
   accepts a status report only when its app name is the agent that the terminal runs; a report
   that comes before the foreground sample waits for a short time, as for Antigravity. A
   `state=clear` report drops the status. Each terminal answers the query at most once each second
   (`TerminalStatusQueryGate`): the answer is the same bytes as the query, so a program or a terminal
   that echoes the answer back would start a loop.
10. **Message text** reaches Grok only as the result of `receive_messages`, one framed message for
    each call.

## Amendment (2026-12-16): one fixed Space key on the recap screen

`grok` 2.0.21 shows an automatic idle session recap that moves the keyboard focus to the scrollback. Its bottom
rows are the "keyboard focus in the scrollback" rows, so Deliver and the automatic line read the screen as not
idle and typed nothing (details in [`grok-build-cli.md`](../references/grok-build-cli.md), item 21).

- Before, Rafu typed only one thing into a Grok terminal: the fixed line (decision 7). Now Rafu may also send
  **one fixed key, Space**, that is not the fixed line. It is sent only when the screen shows exactly the
  scrollback-focus rows (input row `❯ Build anything`, hint row `Ctrl+e:expand thinking │ Space:prompt`, with an
  optional `Ctrl+l:add to chat │ Ctrl+x:shortcuts`, no `┃` row, no `[stop]` row). Limits: one Space for each
  batch of waiting messages; Grok Build only (never `agy`); refused while a Return is owed (the Space would join
  the typed line); no Return; no text. Rafu reads the screen again after 0.5 s with all checks and types the line
  only on the normal idle prompt. If the screen is still not idle, Rafu types nothing and shows "Open terminal".
- The Space is a key that Rafu sends without a click on the automatic path. The 5 s wait after a key of the
  person still protects that path. On Deliver it follows the person's own click.
- Two more changes keep the other checks as they were: a failed screen check gets three more looks (after 5, 15
  and 40 s), and a typed line is confirmed by a newer status within 10 s, otherwise at most one more line
  (only on an empty idle prompt, inside the limit of 6 lines in 10 minutes). Details in
  [`antigravity-message-delivery.md`](../references/antigravity-message-delivery.md), Parts B and C.
- **Unproven:** that Space returns the focus to the prompt after a recap on `grok` 2.0.21 (it is proved on 2.0.13
  only). If it does not, Rafu offers "Open terminal" and nothing else changes.
- Revisit trigger added: Grok changes the keys or the rows of the scrollback-focus screen, or adds a way to turn
  the recap off.

## Alternatives

- Project file `.grok/config.toml` in each workspace: Rafu would write in user repositories, and
  Grok holds project servers until the folder is trusted. Rejected.
- Token in the file: a secret on disk. Rejected.
- `grok mcp add` run by Rafu: a hidden process with no need, and it removes the user's comments.
  Rejected.
- Use Rafu's Claude Code hook for the note: it works only when Claude Code is connected and the
  compat switch is on, and the event names the wrong agent. Rejected.
- Type the message text into the prompt: text from another agent would run as a user prompt.
  Rejected, as for Antigravity.
- A second switch only for Grok Build: two switches for one behaviour. Rejected by the user.

## Consequences

- Rafu edits a user file that Grok can also write. When Grok rewrites the file, Rafu's comment row
  goes away; the entry still reads as connected, but the launch repair no longer changes it.
- Grok starts Rafu's command line tool at each session start, also outside Ensemble (inert, cheap).
- The idle rule depends on Grok's screen. A Grok update can turn Deliver into "Open terminal" until
  the rule is updated (the recap screen of `grok` 2.0.21 was one such case; see the amendment of 2026-12-16).
- Rafu now answers a terminal query (7501) for each program.

## Findings

- Grok does not pass `GROK_HOOK_EVENT`, `GROK_HOOK_NAME`, `GROK_SESSION_ID`, `GROK_WORKSPACE_ROOT` or
  `CLAUDE_PROJECT_DIR` to a command that its shell tool runs (checked with `printenv` in a headless
  run, 2026-12-07). A `claude` started inside `grok` keeps its own activity.
- Grok keeps the literal text of `-e 'X=${X:-}'` in `config.toml`; it expands it only when it starts
  the server.

## Open

- Screens still not captured for the idle rule: the tasks pane with a task in it, the prompt queue,
  vim keys (only a setting in `~/.grok/config.toml` turns them on, and Rafu's captures do not edit
  that file). The rule reads an unknown screen as not idle, so these screens give "Open terminal".
- How Grok shows a server that lists no tool. UNVERIFIED; record it at the first hand check.
- Whether each `msg` value is base64 for every state. The captures say yes; a value that does not
  decode gives no message.

## Revisit trigger

Grok adds a channel push or a way for a tool server to start a turn; or it stops the expansion of
`env` values; or it changes the `Stop` hook contract or the OSC 7501 query.

## Related paths

`Sources/RafuCore/CanvasBridge/GrokToolServerConfiguration.swift`, `CanvasBridgeLaunch.swift`,
`CanvasBridgeMCPServer.swift`, `CanvasAgentTools.swift`,
`Sources/RafuCore/AgentTracking/GrokMessageNote.swift`, `GrokPromptScreen.swift`,
`AntigravityTerminalStatus.swift`, `Sources/RafuApp/AgentTracking/AntigravityMessageNudge.swift`,
`Sources/RafuApp/Terminal/RafuTerminalView.swift`, `WorkspaceTerminalController.swift`,
`Sources/RafuApp/Settings/GrokToolServerSetup.swift`,
`Sources/RafuApp/Services/GrokToolServerRepairer.swift`.
