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
    (the spinner row of a running turn) rules out the idle prompt. Under 50 columns the idle prompt therefore reads
    "not idle": Rafu offers "Open terminal".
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

**Swift nuance found in this work**

16. **`"\r\n"` is one `Character` in Swift.** A line splitter that compares a `Character` with `"\n"` or `"\r"` never
    splits a CRLF pair. This was a real bug in the line splitter of this work and was fixed. Split on the UTF-8 bytes or
    on unicode scalars when a CRLF may occur, and add a test with a CRLF input.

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
- Phase: [`ensemble-canvas.md`](../plans/phases/ensemble-canvas.md), status 2026-12-07 (Grok Build).

**Addendum 2026-12-16 (evening): the recap bar.** The `grok` 2.0.21 recap block is drawn with the `┃` bar that question cards and permission dialogs use. Rafu's rule 1 refused every screen with a `┃` row, so delivery failed while a recap was on screen, also after the person clicked back into the prompt (Rafu Lightning log: `refused screen bar-or-stop`, three looks at 17:05). A card or dialog replaces the input frame; the recap sits above an intact frame. Rule 1 now refuses only `┃` rows at or under the last input frame top (or anywhere when there is no frame). Tests: `GrokPromptScreenTests` "A recap bar above the input frame is history…". The delivery log (`category == "EnsembleDelivery"`, read with `/usr/bin/log`, not the zsh `log` builtin) names the refused check in fixed words. This is a stopgap: a protocol route through `--leader-socket` is under investigation.

