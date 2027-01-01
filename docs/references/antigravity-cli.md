# Antigravity CLI (`agy`): verified facts for Rafu

- Applies to: everything Rafu does with the Antigravity CLI (`agy`): the roster case `ConductorCLIID.antigravity` and `AntigravityAdapter`, the `-i` launch form, terminal identity, Agent History and handoff, and the later packages (tool server, hooks, Up next, usage, skills, Meetings).
- Last verified for the section "Antigravity 1.6.7 dialog": macOS 27.3 (Darwin 27.3.0), `agy` 1.6.7, 2027-01-01.
- Last verified for the other sections: macOS 27.2 (Darwin 27.2.0), `agy` 1.5.20 (arm64, `~/.local/bin/agy`), 2026-11-29. Source: the advisor spike and two rounds of live hand tests by the user in Rafu Lightning terminals (the plan file `.rafu/plans/antigravity-agent.md`, sections 4, 14 and 14.1). `agy` is new and changes fast (1.5.x). Check each fact again after an update.

Labels: CHECKED = seen on this Mac. DOC = in the vendor documentation, not run. UNVERIFIED = not seen.

## Rule or observed behavior

### Names and launch

- Roster case `antigravity` (last case; raw values are stored). User-visible name "Antigravity". Binary `agy`; the process name is `agy` (native binary, CHECKED with `ps`). The Ensemble wire name is `agy`; `antigravity` is an alias in `terminal_create` and in voice. `gemini` (Gemini CLI) is a different product that shares the `~/.gemini` folder; never read Gemini CLI files as Antigravity files.
- The first prompt must be `-i "<text>"` (`--prompt-interactive`). It answers and stays interactive (CHECKED). A positional prompt is refused: `Error: unexpected argument ... Prompts are read only from -p/--print, -i/--prompt-interactive, or stdin` (CHECKED). `CanvasAgentLaunch` is the one place that builds the vector, so a positional prompt cannot be made.
- The Agent Terminal launch passes `--model <slug>` only. Rafu passes no `--mode`, no `--dangerously-skip-permissions` and no `--remote-control`.
- Default mode is `auto`: "edits & safe commands auto-approved (shift+tab to cycle)" (CHECKED). Rafu passes no `--mode` unless a later package does it for the user.
- There is no `agy auth status` command (CHECKED). The adapter answers `.unknown()` for sign-in; the CLI is the authority.

### Models (`agy models`)

- One status line "Fetching available models..." goes to standard error. Then one `<slug><TAB><label>` row for each model goes to standard output (27 rows in 1.5.20, about 1 KB). It needs the network and a sign-in. A slug carries its effort (`gemini-4-neon-high`, `claude-opus-5-5-medium`).
- The adapter probe merges standard output and standard error into one bounded capture, so the parser keeps only rows with a tab and drops every other line. Caps: 64 KiB, 512 rows, 256 bytes for an id or a label.
- `discoverModels()` never returns `nil`: every failure gives the curated list, also on a Mac with no `agy` (the capability test needs a non-nil answer).
- The capability test (`CapabilityMatrixTests`) runs the real `agy models` on a Mac that has `agy` installed. It therefore needs the network and a sign-in there, and its result depends on the account. A failure on such a Mac is not always a code fault; check the sign-in first.

- Seen again 2026-12-23 (23 rows): the labels lost their version (`gemini-4-neon-high` is "Gemini Neon (High)"), some ids have no version (`gemini-helium-high`), and "Orchestrator (Neon)" / "Orchestrator (Carbon)" (`gemini-pro-orchestrator-neon`, `gemini-pro-orchestrator`) are models, not efforts.
- **Grouping rule (`ModelPickerCatalog.grouped`).** The model picker shows one row for each base model. A choice joins a group only when its label is `Base (Effort)`, the word is `low`, `medium`, `high`, `xhigh` or `max`, and the id ends with `-<effort>`. All others stay alone, with no gauge. Read the list; never use a fixed table and never build an id from a base and an effort: Gemini Carbon has no `xhigh`. A curated label can be older than the live one, so a curated id takes the base name of the live ids with the same stem. Tests: `ModelPickerCatalogTests`.

### Effort and model in a running session (for `agent_configure`, later package)

- `/effort <level>` applies at once: "Effort set to medium" (CHECKED).
- `/model` opens a "Switch Model" picker with search, a model list and an effort slider. It needs arrow keys (CHECKED). Rafu cannot type a model into it. Model change by the resume strategy: `/exit`, then `agy --conversation=<id> --model <slug>`.
- On exit `agy` prints `agy --conversation=<id>` (CHECKED). That line is usable as a session id source.

### Resume

- `agy --conversation=<id>` (aliases `-r`, `--resume`). From another folder it resumes the conversation, but the workspace becomes the new current folder and `agy` asks to trust it (CHECKED). Rafu must resume in the session's own folder. The existing Agent History rule already holds this (the folder must exist and be at or below the window's primary folder); a test keeps it.

### Permission questions and rules

- Prompt for an MCP tool: six options (1 allow once, 2 always allow in this conversation, 3 always allow and persist to `settings.json`, 4 deny, 5 deny in this conversation, 6 deny and persist). The persisted rule form is `mcp(<server>/<tool>)` in `permissions.allow` of `~/.gemini/antigravity-cli/settings.json` (CHECKED). Wildcards are UNVERIFIED. That `--settings` permissions remove the prompt is UNVERIFIED.
- Prompt for a shell command with `--mode accept-edits`: "Run this command?" with 1 "Yes, run command", 2 "always allow ... in this conversation for commands that start with ...", 3 the same persisted to `settings.json`, 4 "No, cancel" (CHECKED). The option list differs for each tool, so the order is a vendor UI detail. Persist options are lasting grants.

### MCP tool server for one launch: not possible in 1.5.20

- `--settings` refuses MCP keys: `Error: --settings: unknown setting "mcpServers"` (CHECKED).
- A folder with `.agents/mcp_config.json` given by `--add-dir` FAILS (live test, interactive): the server does not start and `/mcp` shows "No MCP servers configured". In print mode the server starts and lists tools, but the agent has no tool to call it. The earlier spike claim only covered the server start.
- A global entry written by `agy mcp add <name> -- <command> <args>` to `~/.gemini/config/mcp_config.json` WORKS in the interactive screen; `/mcp` and a tool call work. `agy mcp add` has no project or session scope.
- The MCP server process inherits the environment of `agy` (CHECKED), so a global entry needs no `env` block.
- The user's decision: one global entry that Rafu writes after a reviewed Connect, which gives no tools outside a Rafu terminal (the bridge needs the `RAFU_CANVAS_*` variables). Built 2026-11-29; see [`antigravity-activity-and-bridge.md`](antigravity-activity-and-bridge.md). Since 2026-12-07 Rafu re-points the `command` of its own entry (only the exact two-key entry, only when it names a Rafu app that is gone or temporary) with no review; see [`app-self-update-and-release-pipeline.md`](app-self-update-and-release-pipeline.md), "Which user files hold a path into the app bundle".

### Hooks

- Hooks cannot approve. In 1.5.20 a `PreToolUse` hook can hold and deny, never approve. Interactive tests, grouped form: `deny` blocks with no question ("tool call denied by pre-tool hook: <reason>"). `allow` does NOT skip `agy`'s own "Run this command?" question. `allow` plus `permissionOverrides: ["command(<CommandLine>)"]` does NOT skip it either (CHECKED, user). A hook that waits 20 s holds `agy`, then the question still shows.
- `PreToolUse` and `PostToolUse` need the grouped matcher form: `{"<name>":{"PreToolUse":[{"matcher":"*","hooks":[{"type":"command","command":"...","timeout":<s>}]}]}}`. The flat form never runs (the first user test used it and the hook never ran). Default timeout 30 s. Output keys: `decision` (`allow`, `deny`, `ask`, `force_ask`), `reason`, `permissionOverrides`, `overwrite`. Payload has `toolCall{id,name,args}` and `stepIdx` besides the common fields (from the embedded documentation text in the binary, CHECKED with `strings`).
- Hooks block the agent and must print a JSON object on standard output. There is no permission-request, notification, user-prompt, session-end or subagent event. Print mode still lists a tool that needs permission in `denied_actions`, whatever the hook says.
- Note (2026-11-29): the activity hooks built later use the **flat** handler list for `SessionStart`, `PreInvocation`, `PostInvocation` and `Stop`; the grouped form above is for the tool events. See [`antigravity-activity-and-bridge.md`](antigravity-activity-and-bridge.md).
- Up next answers (built 2026-11-30; see "Up next key press" below): the first plan was Reject = a `PreToolUse` hook returning `deny`. As built, Rafu never denies in the hook. Run and Deny are both a digit typed into the terminal ("1" and "4"). The decision record about answering requests from Up next (ADR 0042) says lasting grants are not approved from Up next unless the user decides otherwise, so options 3 and 6 stay out.

### OSC 7501 terminal status (CHECKED with `AGY_CLI_OSC7501=on`)

- Format: `ESC ] 7501 ; state=<state>[:kind=<kind>]:app=antigravity[:msg=<base64>] BEL`.
- Seen: `state=blocked:kind=auth:...:msg=<base64 "Sign in required">` once at start (sign-in check); `state=working`; `state=idle`; during a shell-command question `state=blocked:kind=permission:app=antigravity:msg=<base64 "Approve Bash: date > b.txt">`; after the answer `state=working`, then `state=done:...:msg=<base64 final answer text>`, then `state=idle`.
- CHECKED 2026-12-07, `agy` 1.5.25 (hidden pty, `AGY_CLI_OSC7501=on`, in this repository): for a plain turn, typed or from `agy -i`, `agy` sends `state=working`, then `state=done:...:msg=<base64>`, and then **no** `state=idle` for at least 60 s. The idle prompt is on the screen while the status is `done`. So the Ensemble message nudge (`AntigravityMessageNudge.idleAgent`) counts `done` as idle for `agy`, as it does for Grok Build; the screen rule (`? for shortcuts` on the bottom row) stays the second check. Before this fix, Deliver and the automatic line failed ("Open terminal") after the first turn of every `agy`. Test: "agy: done counts as idle, because agy sends no idle after a turn" in `AntigravityMessageNudgeTests`.
- `AGY_CLI_OSC7501_MESSAGES=brief` removes details such as the pending command (DOC). A `msg` can hold the agent's answer text, so a handler must not log or keep it.
- In auto mode a file edit needed no approval, so the approval form was first seen with `--mode accept-edits`.

### Captures for the Up next key press (2026-11-29 and 2026-11-30, `agy` 1.5.20)

Source: the hand captures in the advisor brief `.rafu/briefs/agy-2-hooks-upnext-brief.md` (sections "Capture results"), done by the user in Rafu Lightning board terminals. Last verified: macOS 26 / Swift 6.2 baseline per the coordinator; the `agy` facts are from those captures. The Up next key-press answers were built on 2026-11-30 (next section).

- **Modes.** `agy` has `accept-edits`, `auto` and `plan`. There is no mode called "default".
- **Start-up status.** Every start emits OSC 7501 `state=blocked:kind=auth` with the message "Sign in required", then `idle` (within about 1.3 KB of output), **also when signed in**. A handler must not show "Needs you" for an auth block that is followed by idle.
- **Permission dialog (command).** Four rows: 1 Yes, run command; 2 Yes, and always allow in this conversation for commands that start with `<prefix>`; 3 Yes, and always allow for commands that start with `<prefix>` (Persist to settings.json); 4 No, cancel. The prefix is the first word (`mkdir`, `echo`), or the whole command for `rm`. **One digit answers at once; Return is not needed.** Plan mode asks with the same four rows. In `accept-edits` a file create is not asked and in `auto` nothing is asked; the Rafu MCP tool did not ask (an allow rule from earlier tests may exist).
- **Two asks in a row.** The status runs working, blocked(permission), working, blocked(permission), working, done: **a `working` always comes between two asks.**
- **Brief messages.** With `AGY_CLI_OSC7501_MESSAGES=brief` the OSC message is only "Approve Bash" (12 characters); the command is not in the message. The dialog body cuts a 500-character command with "...".
- **A `PreToolUse` hook that prints `{}` blocks the tool in every mode** ("pre-tool hook did not allow"), for a command and for a file create. **`{"decision":"allow"}` is the pass-through:** `agy` asks, or does not ask, exactly as with no hook (accept-edits: the command still asks, the file create does not). So the pass-through constant for a future answer hook is `{"decision":"allow"}`, never `{}`. This corrects the old note above that said only "allow does not skip the question".
- **Hook payload (names only).** Top keys: `artifactDirectoryPath`, `conversationId`, `cwd`, `hookEventName`, `lastUserInput`, `modelName`, `stepIdx`, `toolCall`, `transcriptPath`, `workspacePaths`. Tools: `run_command` (args `CommandLine`, `WaitMsBeforeAsync`, `toolSummary`); `write_file` (args `Path`, `Content`, plus `Overwrite` and `ArtifactMetadata`); `read_file` (args `Path`). The MCP tool name was not captured. The OSC message stays "Approve Bash" for `run_command`.
- **Not verified.** What `agy` does when a hook times out, crashes or prints nothing (the brief asks that it be checked and documented; no result is in the handoff). The activity hooks that Rafu builds print `{}` for `SessionStart`, `PreInvocation`, `PostInvocation` and `Stop`, not for `PreToolUse`; indirect evidence (2026-11-29/30) says `{}` does not block on those events: with Rafu's activity hooks installed, `agy` sessions ran prompts, commands and edits normally and Rafu showed Working and Done. A direct capture of each event is still open.

### Up next key press (built 2026-11-30)

Code: `Sources/RafuCore/AgentTracking/AntigravityPermissionDialog.swift` (dialog reader and the three-way match), `Sources/RafuApp/AgentTracking/AntigravityRequestCoordinator.swift`, `Sources/RafuAgentEventHelper/AgentEventHelper.swift` (answer mode), `Sources/RafuCore/AgentTracking/AgentHookAntigravityInput.swift` (the pass-through output). The facts about `agy` itself are in the captures above; this section records how Rafu uses them. Verified against the code on `main`; the end-to-end hand test in Rafu Lightning is still open (see below).

**CLI facts the design stands on (`agy` 1.5.20, CHECKED by hand capture):**

- One digit answers the dialog at once. Return is not needed.
- A `PreToolUse` hook that prints `{}` blocks the tool in every mode. `{"decision":"allow"}` is the pass-through: `agy` asks exactly as with no hook.
- The default OSC 7501 message for a command question includes the command: `Approve Bash: <command>`. `AGY_CLI_OSC7501_MESSAGES=brief` removes it, so the message is only `Approve Bash`.

**Rules as built:**

- Run types the digit "1". Deny types the digit "4". Rafu does not press Return. Option 2 (allow in this conversation) is hidden. Option 3 (persist to `settings.json`) is never offered.
- Rafu types a key only when all three agree, checked again in one main-actor turn (no suspension) at the moment of the click:
  (Changed on 2027-01-01: with no answer hook, 1 and 3 are enough. See "Antigravity 1.6.7 dialog".)
  1. The OSC 7501 status is `blocked:kind=permission` and the message is exactly `Approve Bash` or `Approve Bash: <command>`.
  2. The newest answer-mode `PreToolUse` event of the session in that terminal. The session is found by the process chain, never by the folder. The event must not be older than the end of the last question in that terminal.
  3. A fresh read of the screen shows the one four-row command dialog.
- The command from the hook must match the command on the screen exactly, spaces included. Only a row join may hide white space. A command cut with `...`, or a second request row, title row or rule row in the block, gives a notice only (the row says "Open terminal").
- The `agy` process named in the event must still be alive, so a digit is never typed at a shell prompt.
- Only `run_command` is answerable. Its label in the status message is "Bash". Every other tool is a notice.
- After the key: if the question has not changed after 2 s, the row says "Could not answer. Open the terminal." No second key is sent.
- The answer hook prints `{"decision":"allow"}` first, before it reads anything (never `{}`, which blocks in every mode). It drains standard input on every path, so `agy` never writes into a closed pipe. It writes the event only while Rafu holds a separate watch lock (folder `answers-antigravity/`, folder mode 0700, file mode 0600, atomic write, nothing logged). It never waits and never reads an answer.
- Settings: the "Answers from Up next" switch is off by default. The Antigravity answer hook has its own reviewed Connect and Disconnect. It writes only the `rafu-answers` group (`rafu-lightning-answers` for Rafu Lightning) in `~/.gemini/config/hooks.json`.
- Inherent race: bytes that Rafu has not yet read from the terminal are not on Rafu's screen. If the user answers in the terminal in the same few milliseconds as the click, the digit can reach the next input. The checks make this window small. They do not make it zero.

**Open hand tests (do each after every `agy` update):**

- What `agy` does when a hook prints nothing or times out. Probably it blocks (fails closed). The review text in Settings tells the user to Disconnect before removing Rafu.
- Whether `allow` behaves the same in the Antigravity desktop app and editor. They read the same `hooks.json`.
- End-to-end Run and Deny in Rafu Lightning.

The earlier hand tests for this feature (one digit or Return, the dialog rows, the neutral hook output, the OSC order between two asks, the 500-character message, the tool name to label table) are done. Their results are in the captures section above.

### Antigravity 1.6.7 dialog

Source: recordings of a terminal with `AGY_CLI_OSC7501=on` and `BypassSandbox`, 2027-01-01, one recording for each
case. The screens are fixtures in `Tests/RafuCoreTests/AntigravityScreens.swift`. Code: `AntigravityPermissionDialog`
and `AntigravityPermissionMatch`. Since this date the answer hook is optional (the decision record about answering
agent requests from the Up next row, [`0042`](../decisions/0042-answer-agent-requests-from-up-next.md), last
amendment); `AntigravityAnswerPolicy.allowsTwoSignals` is the one switch for that.

**Proved:**

- The four options and their texts are the same as in 1.5.20. The digit 1 with no Return runs the command (status
  `blocked`, `working`, `done`). The digit 4 with no Return refuses it (`blocked`, `idle`, and "User declined the tool
  call" on the screen).
- New rows between the rule and "Requesting permission for:": `Reason: …`, two to four rows in the recordings. The
  model writes this text, so it is not a check.
- The footer has small letters. At 48 columns it is two rows ("↑/↓ navigate · tab amend", then "ctrl+g edit/expand
  command"). The last row is "esc to cancel", then the mode, model and effort when there is space, then
  "⚑ 1 needs you · alt+[ agents".
- The Reason and the command wrap at the width of the terminal less 6 columns (42 of 48, 94 of 100, 114 of 120). The
  first command row has an indent of 3, the next rows have none. Text also breaks after a hyphen.
- Options 2 and 3 can quote a later command: for `rafu-wait-messages; rafu-capture-check one` they quote
  'rafu-capture-check'. So the quoted prefix is a part of the command, not always its start.
- The status message holds a command of 67 characters whole. It cuts a command of about 690 characters to 80: 79
  characters and "…" (U+2026). The screen showed that command whole, on 7 rows at 100 columns.
- With two parallel tool calls the count stayed at "1 needs you" when only one of them asked.

**Not proved:**

- What the status shows for a command with a line break. Rafu refuses a row break that is not a wrap.
- Where the screen cuts a command, and the exact length between 67 and 80 at which the status starts to cut.
- The screens of an MCP tool question, a file edit, folder trust and sign-in, and a count of 2 or more.
- How a word longer than one row wraps. The card then keeps the row break.
- Whether a sandboxed command can write to the terminal.
- Allow and Deny end to end in Rafu Lightning.

**No permission rule for `rafu-wait-messages`.** Rafu does not add an allow rule for its message waiter to the
Antigravity settings. With such a rule on, `rafu-wait-messages x` and `RAFU_CANVAS_BRIDGE_CLI=/tmp/other
rafu-wait-messages` both ran with no question. The second form starts another program than the one of Rafu, so the
rule gives more than the waiter. (One run of each form; there was no run without the rule to compare, and only the
bare command is known to ask without it.) The person answers the question with Allow and Deny.

### `Stop` hook continue, hook timeout and the idle prompt (CHECKED 2026-11-30)

Full table and the built design: [`antigravity-message-delivery.md`](antigravity-message-delivery.md). In short:

- A `Stop` hook that prints `{"decision":"continue","reason":"…"}` makes `agy` continue the turn and obey the reason
  (the reason is not printed). `continuationActive` stays `false` in a forced loop: there is no built-in loop guard.
  Escape fires no `Stop`. `Stop` input keys include `terminationReason` (`NO_TOOL_CALL` at a normal end),
  `continuationActive`, `executionNum`, `fullyIdle`, `conversationId`, `cwd`, `transcriptPath`.
- **A hook killed by its `timeout` is ignored**: the turn ends normally. This answers one open question of the captures
  section above for `Stop` (a hook that prints nothing is still not captured).
- The hook's parent is `agy` and it inherits `agy`'s environment.
- `PostInvocation` `injectSteps` and `systemMessage` are ignored.
- `--settings '{"permissions":{"allow":["mcp(<entry>/receive_messages)"]}}'` removes the permission dialog for that
  tool (hand check P1). This answers hand test T-A1 for one tool; the wildcard form is still not checked.
- Idle prompt with an empty input row and no picker, menu or dialog ⇔ the last non-blank screen row starts with
  `? for shortcuts` (80 and 120 columns). The input row shows placeholder text in some modes; do not test it. Typed
  text at an open `/model` picker goes into its search field.

### Usage

- `agy -p /usage` exits 0 and prints four tab-separated lines: `<model group>\t<Weekly|Five Hour> Limit Remaining\t<N>%\t<ISO-8601 reset time>`. Model groups: "Gemini Models" and "Claude and GPT models" (CHECKED by the coordinator). Running it on a timer is a hidden process; its decision record is accepted ([`0051`](../decisions/0051-hidden-antigravity-usage-run.md)). In `agy` 1.5.32 (CHECKED by the coordinator, 2026-12-16) the "Claude and GPT models" lines have an EMPTY reset field (the line ends in a tab). The parser refused the whole report (log `Antigravity usage run: state=bad-output`), so Antigravity was missing from the usage snapshot, the widgets and the Dynamic Island while Settings still said "Connected" ("Connected" only means that `agy` is found). An empty field now means "no reset time"; any other text that is not a valid date still refuses the report.

### Files on disk (Agent History)

- Folder `~/.gemini/antigravity-cli/`; no environment variable moves it. `agy --gemini-dir` is refused. Files used: `conversation_summaries.db` (SQLite index), `brain/<id>/.system_generated/logs/transcript_full.jsonl`. Rafu never opens `conversations/<id>.db`.
- The sign-in token is in the macOS Keychain (DOC). Rafu does not read it.

## Why it matters

- The vendor formats are private and change. A fact that looks like a copy of Claude Code (flags, hooks, `--add-dir`) often is not: the MCP and hook results above each failed a natural assumption.
- A hook that cannot approve means "same buttons as Claude Code" needs a terminal key press. That is a separate decision.

## Reproduction or evidence

- The live results above are from the user's Rafu Lightning terminals on 2026-11-29 and the advisor spike. The scratch test kit was in the session scratchpad (`agy-kit`), not in the repository.
- Spike side effects on the user's Mac: two small conversations in `~/.gemini/antigravity-cli/`; `agy conversations clean` removes them. The test residue (`mcp(pongsrv/pong)` rule and the `pongsrv` entry) was removed.

## Verification

```bash
agy --version          # 1.5.20
agy --help             # -i, --model, --conversation present
agy models             # slug<TAB>label rows
swift test --filter AntigravityAdapterTests
swift test --filter AntigravityRecordedDialogTests
```

## Related code, ADRs, and phases

- Code: `Sources/RafuApp/Conductor/Adapters/AntigravityAdapter.swift`, `Sources/RafuApp/Terminal/AgentTerminalLaunchService.swift`, `Sources/RafuCore/CanvasBridge/CanvasAgentTools.swift` (`CanvasAgentLaunch`), `Sources/RafuApp/Support/AgentIdentity.swift`.
- Notes: [`antigravity-folder-trust-answer.md`](antigravity-folder-trust-answer.md), [`agent-history.md`](agent-history.md) (Antigravity section), [`conductor-cli-capability-matrix.md`](conductor-cli-capability-matrix.md), [`agent-cli-commands.md`](agent-cli-commands.md).
- Decision records (accepted 2026-11-29): Antigravity as a supported agent ([`0050`](../decisions/0050-antigravity-as-a-supported-agent.md), which also adds an eighth CLI to the roster of ADR 0018), the hidden usage run ([`0051`](../decisions/0051-hidden-antigravity-usage-run.md)), and the Up next key press (amendments to [`0042`](../decisions/0042-answer-agent-requests-from-up-next.md), built 2026-11-30 and 2027-01-01). The record about Antigravity in Meetings is still a draft.
- Phase: [`../plans/phases/ensemble-canvas.md`](../plans/phases/ensemble-canvas.md), status 2026-11-29.
