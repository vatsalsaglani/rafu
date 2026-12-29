# Grok Build (`grok`) as a Rafu agent

- Applies to: the Grok Build roster entry (`ConductorCLIID.grokBuild`, which replaced the Cursor CLI row), its
  identity rules, activity hooks, Agent History, the Ensemble tool entry and the message status channel. The hidden
  usage run has its own decision record (ADR 0059); the answers from Up next are in
  [`grok-build-permission-answers.md`](grok-build-permission-answers.md).
- Last verified: `grok` 2.0.13, Swift 6.4.2, macOS 27.2.x, 2026-12-07. Both test modes passed on the combined branch
  `grok-integration` at `04711342` (serial and parallel: RafuApp 5318 tests, RafuCore 1554; the serial run before the
  last review fix had 5317 and 1553). Hand checks in Rafu Lightning are open. The idle screen rule (items 17 to 20)
  was checked again on 2026-12-07 with `grok` 2.0.13 on branch `grok-auto-line`.
- Updated 2026-12-16 with `grok` 2.0.21 (item 21, the idle session recap). Evidence for item 21 is one observed screen
  and binary strings; the Space that Rafu sends on it is UNPROVEN on 2.0.21. After the merge to `main` both test modes
  passed (serial and parallel: RafuCore 1,571 tests, RafuApp 5,527 tests).
- Updated 2026-12-16 (later) with `grok` 2.0.21, Swift 6.2 and macOS 27.3 for the daemon route (items 22 to 28; decision
  record about the Grok Build reminder through its private local interface, ADR 0063). After the merge to `main` (together
  with the Antigravity background wait task) both test modes passed (serial and parallel: RafuCore 1,630 tests, RafuApp
  5,562 tests). **Hand checks still open:** `/new` and `/resume` inside a running window, the recap screen, and two
  windows in one folder (see item 28).

## Rule or observed behavior

**Identity and roster**

1. **Grok Build replaces the Cursor CLI row, with no legacy row** (user decision 2026-12-07). xAI says that Grok Build
   combines the Grok CLI and the Cursor CLI. On the checked install `cursor-agent`, `agent` and `grok` are one
   program. Roster id `grokBuild`. The Cursor **editor** usage card is another thing and stays; it keeps the icon
   `agent-cursor.svg` through `ConductorCLIIcons.cursorEditor`.
2. **Probe and sign-in.** Installed means `grok --version` whose first line starts with `grok `. Sign-in is
   `grok whoami --format json`, and Rafu reads only `isAuthenticated`: the output holds a name and an email.
3. **Identity words** `grok`, `gork` and `cursor-agent`. The title rule: a title that is `grok` or ends with ` - grok`.
   The icon is `agent-grok.svg` (SHA-256 in [`agent-icon-assets.md`](agent-icon-assets.md)).
4. **The kernel process name is `agent-host-<version>-<platform>`**, not `grok`; only `argv[0]` is `grok`. The
   foreground probe matches through `argv[0]`. The hook helper has an `agent-host-` prefix rule, because the version is
   in the name and an exact name would break at each update.
5. **Stored state moves once.** A one-time `UserDefaults` migration, guarded by `rosterMigration.grokBuild.done`,
   moves the keys that carried the Cursor id. Grok Build is not a hand-off target in Agent History
   (`AgentHistoryProvider.handoffTargets`).

**Why a running `grok` showed as "Claude Code"**

6. `grok` also runs the hooks of `~/.claude/settings.json` (its Claude compatibility) and sets `GROK_HOOK_EVENT` for
   them. Rafu's Claude Code entries therefore ran inside `grok` and the helper wrote `claude` events, which beat the
   foreground probe. Fix: the helper drops a `claude` event when `GROK_HOOK_EVENT` is set (always, also when Rafu's own
   Grok hooks are not connected).
7. **`grok` does not pass `GROK_HOOK_EVENT` to commands that its shell tool runs** (checked with `printenv`,
   2026-12-07). So a `claude` started inside `grok` keeps its own activity.

**Hooks**

8. Rafu writes its own file `~/.grok/hooks/rafu.json` (`rafu-lightning.json` for Rafu Lightning); `GROK_HOME` is
   honoured. Old Rafu entries in `~/.cursor/hooks.json` are removed only inside the reviewed Grok Build Connect
   (backup, byte-for-byte check before the write, symbolic link refused).
9. `tool_use_id` contains a line break; the event cleaner removes control characters.
10. A `Stop` with reason `shutdown` comes **after** `SessionEnd`; the helper drops a `Stop` whose reason is not a turn
    end, or the session would come back after it ended.

**Usage (ADR 0059, facts only)**

11. `grok usage --json` starts Grok's own service for about 3 s per run. Rafu runs only `grok`, never `cursor-agent`,
    and its locator keeps the link path because `grok` reads `argv[0]`. Consent moved to Connect
    (`usageProviderNetworkConsent.grokBuild`), so a user who had the old card on presses Connect again.

**Agent History**

12. Sessions: `~/.grok/agent-host/sessions/<id>/meta.json`. Rafu never opens `session.sqlite`. Transcripts:
    `projects/*/agent-transcripts/<id>/<id>.jsonl`. The `~/.grok/sessions/<encoded-cwd>/` folder that the bundled
    guide describes does not exist on a daemon install. A session may have no transcript file; the transcript view then
    shows a notice (`AgentTranscript.notice`). Resume is `grok --resume <id>`. Settings switch `agentHistory.showGrokBuild`.

**Ensemble tools and messages (ADR 0060, facts only)**

13. The tool entry is a reviewed `[mcp_servers.rafu]` table in `~/.grok/config.toml`. Values are references of the
    form `${NAME:-}` and hold no secret, and they include `RAFU_CANVAS_BRIDGE_CLI`. **`grok mcp add` rewrites the whole
    file and drops its comments**, so the status read accepts the form that `grok` writes. The wrapper adds
    `--allow 'MCPTool(<entry>__<tool>)'` for Rafu's tools so no permission dialog shows for them.
14. `grok` sends the OSC 7501 query `?` about 0.2 s after start and reports its state only after an answer. Reports
    use `app=grok`; the states used are `clear` and `kind=question`. **Each terminal answers the query at most once each
    second** (`TerminalStatusQueryGate`): the answer is the same bytes as the query, and an echo would loop.
15. Deliver and the automatic line for a Grok Build node use `GrokPromptScreen` (see "Idle screen rule" below). The
    automatic typed line is on for Grok Build since 2026-12-07 (it was held until the second capture round). One switch,
    "Tell an idle agent when a message waits (Antigravity, Grok Build)", covers both agents and keeps the old stored key.

**Idle screen rule (second capture round, `grok` 2.0.13, 2026-12-07)**

17. **Captured screens and the verdict of the rule.** Hidden pty, 40 to 100 columns, OSC 7501 query answered. Fixtures:
    `Tests/RafuCoreTests/Fixtures/Grok/GrokIdleScreenCaptures.swift` (local paths replaced).
    - Idle: the end of a turn in the default, auto (`Auto · auto-review`, the same screen as a live Rafu terminal) and
      plan modes; plan mode before a turn; the shortcuts menu, the `/` menu and typed text after they close; Space from
      the scrollback back to the prompt; widths 50, 60, 70, 79 and 100; the welcome screen at 100 (`[unified]` alone)
      and at 70 columns (`Grok Build  2.0.13 [unified]` under the frame).
    - Not idle: a running turn at 40 to 100 columns; typed text; the `/` menu; the shortcuts menu (Ctrl+x); keyboard
      focus in the scrollback (Tab; placeholder `Build anything`, hint row `Ctrl+e:expand thinking │ Space:prompt …`;
      since 2026-12-16 `GrokPromptScreen` gives this screen its own verdict `scrollbackFocus`, and see item 21);
      the todo pane (Ctrl+t) and the scrollback focus that stays after it closes; the Agent Dashboard (Ctrl+\\;
      placeholder `Dispatch a new agent`); the folder-trust dialog (no input frame; status `blocked`, kind
      `permission`, "Trust this folder?"); Escape on the welcome screen (placeholder `Type a message…`); idle at 40
      columns (see 18).
18. **Narrow windows cut the hint row from the right.** At 40 columns a running turn shows `Shift+Tab:mode  [unified]`,
    the same row as the idle prompt at 40 columns (which lost `Ctrl+x:shortcuts`). The old rule ("starts with
    `Shift+Tab:mode` and has no busy hint") read that running turn as idle. The rule now asks for exactly
    `Shift+Tab:mode │ Ctrl+x:shortcuts` (and an optional bracket tag at the end), and any row that ends with `[stop]`
    (the spinner row of a running turn) rules out the idle prompt. **Changed 2026-12-23 (`grok` 2.0.25):** a frame
    under 56 columns also reads idle with `Shift+Tab:mode` alone, after the `[stop]` check. Captured again: idle at
    30, 40 and 45 columns shows the short row, 60 and 100 show both hints, and a running turn at 30, 40 and 60
    columns ends its spinner row with `[stop]`. Before this, "Deliver" typed nothing in a narrow side panel.
    A terminal that was wider keeps old cells past its edge, so screen reads stop at the current column count.
19. **The Agent Dashboard reports `state=idle`** when it opens, and closing it with Escape leaves the keyboard focus in
    the scrollback with no new report. The status alone never shows where the keys go; the screen rule does.
20. **Ctrl+g (tasks pane) with no task changes nothing on the screen.** The tasks pane with a task, the prompt queue
    (Ctrl+; needs a key protocol the driver did not send) and vim keys were not captured. Vim keys are a setting in
    `~/.grok/config.toml` (`[keys] vim`; `/vim-mode` writes that file), with no flag or variable, so the capture did
    not turn them on. An unknown screen reads "not idle".
21. **`grok` 2.0.21 shows an automatic idle session recap, and its bottom rows are the scrollback-focus rows**
    (observed 2026-12-16). After about 1 hour idle the screen showed a `◆ Recap` block, the input row `❯ Build anything`
    and the hint row `Ctrl+e:expand thinking │ Space:prompt [unified]`. These bottom rows are the same as the
    "keyboard focus in the scrollback" screen of item 17, so the old rule read the recap screen as "not idle" and
    neither Deliver nor the automatic line typed ("Open terminal"). The binary of 2.0.21 holds the strings
    `session_recap_config`, `idle_threshold`, "auto SessionRecap" and "CLI not idle for recap". A screen recording
    showed that losing the keyboard focus of the window only makes the cursor hollow; it does **not** cause this
    screen, so the recap is the cause. What Rafu does now: `GrokPromptScreen.classify` gives `idle`,
    `scrollbackFocus` or `other`. On `scrollbackFocus` Rafu sends **one Space** (at most once for each batch of
    waiting messages, only to Grok Build, refused while a Return is owed), reads the screen again after 0.5 s with all
    checks, and types the line only if the screen is then the normal idle prompt. Rafu does not require the
    `◆ Recap` row: only a screenshot of it exists, and the bottom rows are the proven part. So Rafu also sends the
    Space when the person left the focus in the scrollback; the 5 s key wait protects the automatic line, and Deliver
    is the person's own click. **UNPROVEN:** that Space returns the focus to the prompt after a recap on 2.0.21. It is
    proved only for 2.0.13 (item 17; fixtures `promptAgain70` and `promptAgain60`). If it does not work, the screen
    stays `scrollbackFocus`, Rafu types nothing and offers "Open terminal". Hand check still open: record in Rafu
    Lightning whether the Space gives the normal idle prompt on 2.0.21. The retries and the confirmation that follow
    are in [`antigravity-message-delivery.md`](antigravity-message-delivery.md), Parts B and C.

**The daemon route (`grok` 2.0.21, 2026-12-16; ADR 0063)**

The route replaces the typed line for the fixed reminder when every check passes. The facts below are live results on
this Mac. The interface and the lease files are private to `grok` and have no compatibility promise.

22. **One daemon for each window.** Each `grok` process serves gRPC over HTTP/2 on its own owner-only Unix socket,
    `~/.grok/agent-host/daemon-<grok pid>.sock`, with no application authentication. The live `grok` is its own process
    group leader and the terminal's foreground group (pid = pgid = tpgid). Rafu finds the socket by that process id, never
    by folder. All daemons read **one shared session store**, so a daemon also lists the sessions of other windows.
23. **`ListSessions` scope rules (all PROVEN on 2.0.21).**
    - A request with **no scope is refused: gRPC status 3** (INVALID_ARGUMENT), not an empty list. `active_only` (field
      11) alone is refused the same way.
    - `all_workspaces` (field 8) = 1 gives 8 rows, the page limit, from the shared store.
    - The **folder filter** (fields 4 and 5) on each daemon of two windows in the **same folder lists both sessions**.
      A row count therefore cannot say which session belongs to a window.
    - `active_only` lists a session only while it has a running turn, RUNNING or AWAITING_INPUT. **It finds no idle
      session** (0 rows while both windows were idle).
    - A **lookup by id** (`all_workspaces` = 1 and `session_id`, field 1000) gives exactly one row on each daemon, also
      for a session that another window owns. For a session that this daemon has loaded, `last_event_id` (row field 3) is
      above 0 (seen: 2, 17, 20). For a session of another window it is 0 (the catalog row). The counter shows "loaded
      here"; it does **not** prove which session the window shows after a switch.
    - The protobuf tag of field 1000 is two bytes (`0xC2 0x3E`): write a tag as a varint, not as one byte.
24. **Session lease files bind a process to its session.** Each `grok` process holds exactly one open file
    `~/.grok/agent-host/session-leases/<session id>.lock` (folder mode 0700, owned by the user), for the session it
    shows. A `grok --resume <id>` window held the lease of the resumed session and not the lease of the other window.
    One `SendAction` (QUEUE) to that session on that window's daemon ran one turn there (turns one to two, COMPLETED);
    the other window did not change. Rafu reads the **open files of the process**, never a folder listing or the newest
    file, because another process of the user can create a file with a lease name but cannot put it into the open files
    of the `grok` process. Rafu never selects a session by count, folder, recency or `active_only`.
25. **The `libproc` two-call reader** (in-process, no `lsof`, no helper process; `ProcessOpenFiles.paths(processID:)`).
    `proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)` returns the byte count; allocate that many entries plus slack (the
    list can grow between the two calls) and call again to fill the buffer. Then, for each entry of type
    `PROX_FDTYPE_VNODE`, `proc_pidfdinfo(pid, fd, PROC_PIDFDVNODEPATHINFO, …)` with `vnode_fdinfowithpath` gives the
    path in `pvip.vip_path`; a return value other than the struct size means the descriptor closed in between (skip it).
    **Checked against `lsof`** on a live `grok` of the same user (Swift 6.2, macOS 27.3): 59 descriptors, 22 files, one
    lease path with a UUID name, and the result was equal to `lsof`. Paths are resolved paths, so compare with the
    `realpath` of the home folder from `getpwuid`, not the `HOME` variable. This reads another process of the same user;
    in an App Sandbox it would fail (result `fds`, typed line).
26. **Version allow-list.** `GrokDaemonSchema.verifiedVersions` holds `2.0.21` only. The version comes from the last
    component of the executable path of the foreground process, `agent-host-<version>-macos-<arch>` (no `--version`
    run). Any other version uses the typed line (log reason `version`). A new version goes on the list only after
    the live checks of items 23 and 24 and one queued turn.
27. **Log words** (category `EnsembleDelivery`, fixed words only; never the line, a path or a session id):
    `nudge <terminal id> protocol sent`, `… protocol fallback <reason>` (no byte of `SendAction` left Rafu: the typed
    line follows after the screen check) and `… protocol uncertain <reason>` (a byte left and no clean result came:
    nothing is typed, the notice opens). Reasons in the brief: `no-target`, `not-grok`, `version`, `fds`, `lease=0`,
    `lease=many`, `lease-unlisted`, `lease-unloaded`, `lease-changed`, `target-changed`, `path-length`,
    `socket-missing`, `socket-owner`, `connect`, `timeout`, `http2`, `grpc-status`, `decode`, `state=<number>`,
    `cancelled`. A `state=<number>` (the session is not idle) types nothing and retries at 5, 15 and 40 s.
    **A Grok terminal that Rafu started from the Agents pane (a process spec, not a typed shell line) gives
    `no-target` and uses the typed line.**
28. **Queue facts and the open checks.** `SendAction` QUEUE on a visible `grok` terminal ran a turn with no key typed.
    A second action during a running turn waited (`ListQueuedTurns` listed it) and ran once after the first. In Ask
    mode (`AWAITING_INPUT`, a dialog open) a QUEUE returned success and waited behind the unanswered dialog. Two Grok
    windows in two distinct folders: only the target advanced. **UNPROVEN, and the reason the route is not released
    before a hand check:** (a) `/new` and `/resume` inside a running window (the process may hold one new lease, two, or
    only the old one; only the old one would send a turn to a session the window does not show); (b) what the window
    **shows** after a queued turn (rendered rows, scrollback focus, the recap screen); (c) two windows in one folder in
    Rafu Lightning; (d) a new window before its first turn (lease and `last_event_id` unknown); (e) equality of the
    daemon session id and the hook `session_id` (not used by Rafu). Hand check, Rafu Lightning only, count leases with
    `lsof -a -p <grok pid> -Fn | grep -c session-leases` (a manual tool only): `/new` and `/resume` (record the lease
    count before and after, then one delivery: the turn must show in that window or the log must say `lease=many`), the
    recap screen (one normal turn, no Space sent), two Grok terminals in one folder (only the target runs a turn).
    **All open: record the results here and in the decision record before release.**

**Swift nuance found in this work**

16. **`"\r\n"` is one `Character` in Swift.** A line splitter that compares a `Character` with `"\n"` or `"\r"` never
    splits a CRLF pair. This was a real bug in the line splitter of this work and was fixed. Split on the UTF-8 bytes or
    on unicode scalars when a CRLF may occur, and add a test with a CRLF input.

**Model, effort and tokens of a session (2026-12-23, `grok` 2.0.25)**

29. **`<grok home>/agent-host/sessions/<id>/` has the facts that the transcript does not have.** `grok-session-model`
    has the model, or `default`, which names none. `grok-session-effort` has the model on line one and the effort on
    line two; line two is empty when the user chose none. `usage.json` has `sessionId`, and `turns[]` with
    `inputTokens`, `cachedReadTokens` (inside the input), `outputTokens` and `totalTokens`. Do not use
    `session.primaryModelId`: it keeps the first model. Rafu shows them only when the id is safe, the folder exists
    and `usage.json` names the same id (`GrokSessionFacts`). It reads these files and never writes them.
30. **Never pass `-m` or `--reasoning-effort` with a Grok resume.** One test of `grok -r <id> -m …` changed the user's
    saved default in `~/.grok/config.toml`. So Rafu does not change the model of a Grok session, and
    `AgentHistoryResumeCommand` gives nil for each option (`GrokSessionFactsTests` pins this). An explicit Start of a
    Grok Build node types exactly three words, `grok --resume <id>` (`CanvasAgentResumePlanTests` pins this). The id is
    the session whose lease file the process holds open.
    **Open question:** nobody checked if a new session, `grok -m <id>`, also writes that default. The start form of a
    new agent types this line. Hand check: copy `~/.grok/config.toml`, start one new session with `-m`, quit, and
    compare the two files. Until then the Model menu in Chat stays off for a stopped Grok Build agent too.
    **Parked:** after Rafu starts again, a stopped Grok Build agent with a row in the chat index and no resume pointer
    shows its last conversation, but Start is a new one. The transcript does not have the folder. Grok's own index has
    it (`projectPath`), and this needs a lookup by session id. **Closed 2026-12-28:** see item 33.

**Version 2.0.25 (captures at 78 columns, 2026-12-28)**

31. **The empty input row and the idle hint row also show while `grok` loads a session.** Only the rows above the
    input frame tell the difference: `Resuming session…` behind a spinner, or `▾ Queued 1` with `#1 <text>` for a
    prompt that waits for the session. `GrokPromptScreen` reads these rows as "not idle". The hint row under
    `Queued` differs at 78 columns; a narrow screen of it was not captured.
32. **`grok` writes an empty session file at each start.** So a file alone is no proof of a conversation: Rafu does
    not save a session with a 0-byte file as the resume pointer.
33. **The folder of a session is in `~/.grok/agent-host/sessions/<id>/meta.json`** (`workspacePaths`).
34. **`grok --resume <id>` with 2.0.25 opens a chat that 2.0.21 made, with its history.** It shows the welcome screen
    first, then `Resuming session…`, then the chat.
35. **Direct delivery through the daemon is verified only for 2.0.21** and stays off for each other version
    (`GrokDaemonSchema.verifiedVersions`). Another version gets the typed line, with the screen rule.

**How to check a new version**

1. Capture the screens in a pty at 78 columns: the welcome screen, a resume, a busy turn and its end.
2. Add them as fixtures in `Tests/RafuCoreTests/Fixtures/Grok/`. Replace the folder, the branch and the session id.
3. Run the tests. The busy and resume screens must read "not idle", and the old fixtures must not change.
4. Only then record the version. Add it to `verifiedVersions` only after a live check of the daemon protocol; a
   screen capture does not prove that protocol.

## Why it matters

A wrong identity makes Up next and the notch show the wrong agent (the "Claude Code" symptom). A wrong process-name
rule breaks at each `grok` update (2.0.9 to 2.0.13 took about a week). The config file edit touches a file that the
user and `grok` also write.

## Reproduction or evidence

Idle screen rule: the second capture round used the pty driver of the spike with a resize step (`TIOCSWINSZ` and
`SIGWINCH`, so one turn gives screens at several widths), in the trusted repository folder and, for the folder-trust
dialog, in a new empty folder that was left with Ctrl+C and not trusted. Six short turns ("Reply with the word ok. Do
not use tools."). Process name: `proc_name` and `ps -o ucomm` of a running `grok`. Environment: `printenv` in a command that `grok`'s
shell tool ran. The Claude Code hook symptom: the spool held `provider: claude` events whose parent chain contained the
`grok` process. Captures and probe scripts: `.rafu/plans/spikes/grok-captures/` (outside the repository; local to the
coordinator's Mac). Spike: `.rafu/plans/spikes/grok-build-spike.md`.

## Verification

`swift test` and `swift test --no-parallel` on the combined branch; hand checks (Rafu Lightning only): type `grok` with
Claude Code connected and Grok Build not connected, then connect Grok Build; `grok inspect --json` lists Rafu's hooks
with the source `~/.grok/hooks`.

## Related code, ADRs, and phases

- Decision records: the agent CLI roster (ADR 0018, amendment 2026-12-07), agents and their setup in the Agents pane
  (ADR 0054, amendment 2026-12-07), the hidden Grok usage run (ADR 0059), Grok Build receiving Ensemble messages (ADR 0060).
- Code: `Sources/RafuApp/Conductor/Adapters/GrokBuildAdapter.swift`, `Sources/RafuApp/Support/AgentIdentity.swift`,
  `Sources/RafuAgentEventHelper/`, `Sources/RafuCore/AgentTracking/`, `Sources/RafuCore/AgentHistory/`,
  `Sources/RafuCore/CanvasBridge/GrokToolServerConfiguration.swift`, `Sources/RafuApp/Services/GrokBuildRosterMigration.swift`.
  The daemon route: `Sources/RafuCore/CanvasBridge/GrokDaemon/`, `Sources/RafuApp/AgentTracking/GrokProtocolDelivery.swift`,
  `Sources/RafuApp/AgentTracking/AntigravityMessageNudge.swift`. The platform trap found while testing it:
  [`so-nosigpipe-einval-closed-peer.md`](so-nosigpipe-einval-closed-peer.md).
- Decision record about the Grok Build reminder through its private local interface (ADR 0063; amends decision 7 of the one about Grok Build receiving Ensemble messages).
- Phase: [`ensemble-canvas.md`](../plans/phases/ensemble-canvas.md), status 2026-12-07 (Grok Build).

**Addendum 2026-12-16 (evening): the recap bar.** The `grok` 2.0.21 recap block is drawn with the `┃` bar that question cards and permission dialogs use. Rafu's rule 1 refused every screen with a `┃` row, so delivery failed while a recap was on screen, also after the person clicked back into the prompt (Rafu Lightning log: `refused screen bar-or-stop`, three looks at 17:05). A card or dialog replaces the input frame; the recap sits above an intact frame. Rule 1 now refuses only `┃` rows at or under the last input frame top (or anywhere when there is no frame). Tests: `GrokPromptScreenTests` "A recap bar above the input frame is history…". The delivery log (`category == "EnsembleDelivery"`, read with `/usr/bin/log`, not the zsh `log` builtin) names the refused check in fixed words. This is a stopgap: the route through the daemon socket (items 22 to 28) is now the first choice for a verified version, and this rule stays for the typed fallback.

