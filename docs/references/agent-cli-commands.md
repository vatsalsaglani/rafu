# Agent CLI commands for `agent_configure`

Applies to: `Sources/RafuCore/CanvasBridge/CanvasAgentConfigure.swift` (allowlists, plans, readback matcher,
readiness), `Sources/RafuCore/CanvasBridge/CanvasAgentTools.swift` (`agent_configure`, the `terminal_create`
`model`/`effort` launch flags), `Sources/RafuCore/AgentHistory/AgentHistoryResumeCommand.swift`
(`arguments(for:model:effort:mode:)`), `Sources/RafuApp/Canvas/Integration/CanvasAgentConfigureRunner.swift` (the
runner and the queue), `Sources/RafuApp/Canvas/Integration/CanvasAgentActions+Configure.swift` (gate and dispatch),
`Sources/RafuApp/Voice/VoiceToolExecutor.swift` and `VoiceConfirm.swift` (voice path).
Last verified: Swift 6.4.2, macOS 27, 2026-11-10, against Claude Code 2.1.319 and codex-cli 0.167.0
(`--help`, `strings` on the binaries, `codex app-server generate-json-schema`, on 2026-11-09). The Codex speed: codex-cli 0.180.0, macOS 27.3, 2026-12-25. Rows marked
**unverified** were not run against a live CLI; the manual checks below confirm them.

## CLI facts

| CLI | Command | Form | Status |
|---|---|---|---|
| Claude Code | `/model <model>` | takes the argument directly; no picker | verified (binary metadata, argumentHint `<model>`) |
| Claude Code | `/effort <low\|medium\|high\|xhigh\|max\|auto>` | takes the argument directly | verified |
| Claude Code | `/fast [on\|off]` | takes the argument directly | verified; not used by Rafu |
| Claude Code | permission mode | Shift+Tab cycles; `/permissions`; `/config key=value`; no `/mode <name>` | verified that these exist; Rafu uses `--permission-mode` on resume only |
| Claude Code | `/exit` | quits to the shell | **unverified** name; Ctrl+D is the usual fallback (Rafu does not send it) |
| Claude Code | `/status` | exists | output text **unverified**; Rafu does not read it |
| Claude Code | `claude --resume <id> --model X --effort Y --permission-mode Z` | keeps the conversation | flags verified |
| Claude Code | launch `--model`, `--effort low\|medium\|high\|xhigh\|max`, `--permission-mode` | — | verified (`auto` is not a launch effort) |
| Codex | `/model` | opens a picker (model + reasoning effort); no argument form found | verified; Rafu never drives the picker |
| Codex | `/quit` | quits to the shell | **unverified** name (`/exit` is a likely alias) |
| Codex | `/status` | exists; Rafu reads it back after a resume | output format **unverified** |
| Codex | `codex resume <id> -c model="X" -c model_reasoning_effort="Y"` | keeps the thread, and since 2026-12-23 its Ensemble tools and links too | `-c` verified again on a `--remote` resume with 0.180.0 (there `-m` works too; it did not before); the key `model_reasoning_effort` is the one Codex itself keeps in `~/.codex/config.toml` (seen 2026-12-23 with 0.180.0) |
| Codex | `-c sandbox_mode="read-only\|workspace-write"` on resume | mode change | **refused** by `codex --remote … resume` in 0.170.0 ("Permission overrides are not supported when resuming a remote task"), also in 0.180.0. Rafu starts such a resume without the bridge: that session has no Ensemble tools or links, and the result says so; see [`codex-full-access.md`](codex-full-access.md) |
| Codex | `--dangerously-bypass-approvals-and-sandbox` | full access; the launcher always removes it from the terminal UI and, only with the app's one-time grant for an approved request, starts the private app server with `-c approval_policy="never" -c sandbox_mode="danger-full-access"` | verified 0.170.0, 2026-11-19 ([`codex-full-access.md`](codex-full-access.md)) |
| Codex | launch `-m/--model`, `-c key=value`, `-a on-request\|never`, `-s read-only\|workspace-write\|danger-full-access` | — | verified |
| Codex | `-c check_for_update_on_startup=false` | no "Update available" question at the start. Codex waits there before its prompt, so no message arrives. `CanvasCodexSession.terminalLaunch` adds it | checked 2026-12-31 with 0.180.0 in an empty `CODEX_HOME` whose `version.json` names a newer version: with `--remote`, with `resume`, and with both |

## Codex speed (`service_tier`)

Checked on 2026-12-25 with codex-cli 0.180.0 and the model `gpt-6.2-sol`, in live sessions. The checksum of
`~/.codex/config.toml` was the same after each run.

| Command or file | Result |
|---|---|
| `codex -c service_tier="fast"` | starts Fast. The session file has `event_msg` lines with `payload.type` `thread_settings_applied` and `payload.thread_settings.service_tier` `priority`: Codex writes `priority` for `fast`, and `default` for normal speed |
| `codex resume <id> -c service_tier="fast"` | an existing conversation goes from `default` to `priority` |
| `codex resume <id> -c service_tier="default"` | it goes from `priority` to `default` |
| `-c service_tier="ultrafast"` | accepted, recorded one time as `ultrafast`, then `default`, with no error. It had no effect |
| `~/.codex/models_cache.json` | each `models[]` entry has `slug`, `display_name`, `additional_speed_tiers` (`["fast"]`) and `service_tiers` (`[{"id":"priority","name":"Fast","description":"2x speed, increased usage"}]`, some say 1.5x). No model on this Mac had an ultrafast tier. The file has 0.6 MB, because it has the instructions of each model |
| `/fast` | switches Fast. A third-party report says that it saves to `config.toml` (**unverified**). Rafu never types it |
| a resume with no `service_tier` of a Fast conversation | **unverified** |
| how soon after a resume Codex writes the settings line | **unverified**; it can wait for the first turn |

- **Model list (2026-12-26):** the same file is the list of the Codex picker. Each entry also has `visibility` (`list` or
  `hide`; `hide` is for a retired model and for one that Codex uses itself) and `priority` (the order). Rafu shows the
  `list` entries in place of the models that ship in `CodexAdapter`, which are only the fallback when the file cannot be
  read. It reads the file again when a picker opens, so a new model needs no Rafu update.
- **Efforts (checked 2026-12-26, codex-cli 0.180.0):** `-c model_reasoning_effort="ultra"` with `gpt-6.2-sol` and
  `"max"` with `gpt-6-luna` took effect: `turn_context.effort` had the same word, and `config.toml` did not change.
  Each entry of `models_cache.json` has `supported_reasoning_levels` (`[{"effort","description"}]`), and the picker
  shows those. `ultra` is "Maximum reasoning with automatic task delegation". `persistent` (only `gpt-6.3-astra`, "Keep
  working on long-running tasks") is left out. What Codex does with an effort that the model does not have is
  **unverified**, so Rafu refuses it, or uses the nearest lower one when the user changes the model.
- `CodexSpeed` has the three tokens and `CodexSpeedCatalog` reads the model list: read-only, at most 8 MB, away from
  the main actor, and again only when the file changed (`CodexSpeedStore`). It reads the default Codex folder, also for
  an agent of another account profile.
- Fast is offered when the model lists it, and also when the model or the file is not there. Ultrafast is offered only
  when a listed tier has that id or name. Else Rafu refuses it, because Codex would silently use normal speed.
- A speed is always a `resume`. `/status` is not used for it. Rafu confirms it only from a `thread_settings_applied`
  line that is new since the resume line, within 2 seconds (0.5 seconds after a `/status` readback). Else `confirmed`
  is false.
- When Rafu restarts a Codex conversation for another change (model, effort, mode, or Start of a stopped agent), it reads
  the newest recorded speed (`CodexSessionSettings`) and passes Fast again. Rafu saves no speed itself. Resume from
  Agent History passes nothing.

## Rules

- **Allowlists, never free text.** `model` matches `^[a-z0-9][a-z0-9._-]{0,63}$`. `effort`: Claude
  `low medium high xhigh max auto`; Codex `low medium high` until more are verified. `mode` is a per-agent enum of
  wire tokens: Claude `default accept_edits plan` (`--permission-mode default|acceptEdits|plan`), Codex
  `read_only workspace_write full` (`sandbox_mode`; `full` is the bypass flag, gated by the Settings switch "Allow
  Full access agents" and asked every time, see [`codex-full-access.md`](codex-full-access.md)). Claude
  `bypassPermissions` is deliberately absent. Every typed agent line is a fixed template (`/model `, `/effort `,
  `/status`, `/exit`, `/quit`) plus one allowlisted token. Shell lines are argument vectors quoted by
  `CanvasAgentShell` (its refusal checks apply), never a shell string.
- **Strategies.** Claude default `in_place`: type `/model <m>`, then `/effort <e>`, as separate lines through the
  board's queued-line path (bracketed paste, Return 250 ms later). A Claude mode change and every Codex change use
  `resume`: type the exit line, wait up to 6 s for the shell (no agent in the process sample, or the hook session
  `ended`, and 1 s without output), then type the resume vector from `AgentHistoryResumeCommand`. If the shell does
  not come back, Rafu stops and never types the resume line (it would reach the agent as a prompt). Codex then waits
  up to 8 s for Codex to be in front and sends `/status`. There is no picker drive (Phase B2) and no fresh restart
  rung: a "start over" is `terminal_create` with `model` and `effort`.
- **Busy gate.** Only an idle agent takes a change: hook state `finished`, or, without a hook session, no output for
  3 s (`CanvasAgentConfigureReadiness`). `working` gives `agent_busy`. `waitingForPermission` and `needsInput` also
  give `agent_busy`: `/model` plus Return would answer the dialog. Without hooks the agent must be the process in
  front, or the line would reach the shell. A stale `working` session (no event for 10 minutes) counts as no session.
- **Queue.** `queue: true` on a busy agent with a hook session stores one change per node
  (`CanvasAgentConfigureQueue`; a newer one replaces it). The queue watches the hook state with
  `withObservationTracking`, re-armed after each change; no timer. It runs on the next `finished`, drops the change
  when the session ends or disappears, and drops it after 15 minutes. At run time the board must still be open and
  not Off, and the gate runs again. The user confirmed the change when it was queued; the result goes to the activity
  log only. Without hooks, `queue` is refused ("connect agent hooks").
- **Readback.** After the last line Rafu waits for the queued lines to be typed, then reads the newest 12 viewport
  lines for up to 2 s. A line counts only when it is new since the step began and does not hold a typed command
  (`/model`, `/effort`, `/status`, `codex resume`, `model=`), so the echo never confirms itself. Each token must
  appear as a whole word. `readback` is the fresh lines after `VoiceOutputScrubber`, joined with " / ", at most 200
  characters. `confirmed: false` means "not seen", and Rafu never retries. A Claude resume has no readback.
- **Consent.** Risk `sensitive`, like `terminal_send`. MCP: Ask asks every time, Allow runs, Off denies, and the
  creator rule holds (only a terminal the caller created). Voice: the ADR 0035 §9 rules (any terminal, Confirm in
  Ask). A `resume` always asks, in Allow too, and its voice Confirm is destructive ("Restart", no session grant,
  its own grant key). The gate runs before the question, so a busy agent never shows a card.
- **The user, from Ensemble Chat** (2026-12-23). `CanvasAgentActions.userConfigure` uses the same plan, busy gate and
  queue. It differs in four points: `CanvasAgentCaller.isUser` passes the creator rule (never `provider`, which a
  connected program can set); there is no Agent control question, and Off does not drop a queued change; a change
  that resumes always has its own confirmation in the chat; and the change stops when another program is in the
  terminal than the one the user saw. Two choices that wait become one change (`ChatAgentSettingsStore`). The menu has
  no effort for Antigravity (its slug has it), and it is off for Grok Build.
- **Where the present model comes from.** Claude Code: `message.model` and the top-level `effort` of an `assistant` line
  (skip `<synthetic>` and side lines). Codex: `payload.model` and `payload.effort` of a `turn_context` line, and the speed of `thread_settings_applied`.
  Antigravity: `model` of a `PLANNER_RESPONSE` line. Grok Build: [`grok-build-cli.md`](grok-build-cli.md), item 29. The
  chat keeps the newest value apart from the events, because the item limit removes old events. It shows a new value
  only when the session file has it.
- **IPC budget.** The MCP call has a 20 s IPC timeout; Ask can use 12 s of it. An in-place change takes about 1–5 s;
  a Codex resume can take up to about 18 s (6 s exit, typing, 8 s start, 2 s readback). Past the timeout the agent
  sees an IPC error while the change still completes; its outcome is in the activity log.

## Why it matters

Typing into an agent is input on the user's behalf. A line in the wrong place (a running turn, an approval dialog,
or the shell after a failed exit) is a prompt, an answer, or a command the user did not mean. The gates above keep
each line where it was meant to go.

## Verification

```bash
swift test --filter CanvasAgentConfigureTests      # RafuCore: allowlists, plans, readback
swift test --filter CanvasAgentConfigureAppTests   # MCP path, busy, queue
swift test --filter CodexSpeed                     # speed: argv, model list, session file, refusals
swift test --filter VoiceAgentConfigureTests       # voice Confirm, Codex resume
swift test --filter ChatAgentSettingsActionsTests  # the user in Ensemble Chat
```

## Manual checks (the user; Rafu Lightning only)

1. Running Claude, idle, Ask: say "Switch Build to Sonnet, low effort". Confirm, then `/model sonnet` and
   `/effort low` are typed, the reply says whether the terminal confirmed it, and the conversation continues.
   Record Claude's exact answer lines.
2. The same while Claude is working: the reply says it is busy and offers to queue. Accept: the change runs after
   the Stop (Activity tracking must be connected in the Agents pane).
3. Running Codex: say "Use gpt-5 with low reasoning in Tests". The destructive Confirm names the restart; Codex
   quits and resumes with its history intact. Record whether `/quit` quits, and whether `model_reasoning_effort` is
   accepted.
4. Running Codex: select Fast in the model picker of the chat and confirm. The conversation continues, and the Fast tag
   shows. Record how soon it shows, and if a message is necessary first.
5. Record the exact `/status` output of both CLIs here, and whether `/exit` quits Claude Code.

## Related

- ADR: [`0035-voice-through-gpt-live.md`](../decisions/0035-voice-through-gpt-live.md) (amendment
  "`agent_configure`"), [`0026-canvas-live-session-links.md`](../decisions/0026-canvas-live-session-links.md)
  (MCP instructions cross-reference).
- Phase: [`voice-control.md`](../plans/phases/voice-control.md).
- Notes: [`agent-history.md`](agent-history.md) (resume command quoting).
